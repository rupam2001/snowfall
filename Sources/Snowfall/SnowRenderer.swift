import AppKit
import Metal
import MetalKit

private struct Uniforms {
    var viewW: Float, viewH: Float
    var time: Float, scale: Float
    var colWidth: Float = 2, columnCount: Float = 0
    var snowTop: Float = 0
    var originX: Float = 0, baseY: Float = 0, pileWidth: Float = 0
    var pad0: Float = 0, pad1: Float = 0
}

/// Shared Metal objects (one device / pipeline set for all displays).
final class MetalContext {
    static let shared = MetalContext()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let flakePipeline: MTLRenderPipelineState
    let groundPipeline: MTLRenderPipelineState
    let spritePipeline: MTLRenderPipelineState
    let santaAtlas: MTLTexture?
    let sampler: MTLSamplerState

    private init() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            fatalError("Metal is not available on this Mac")
        }
        self.device = device
        self.queue = queue
        do {
            let library = try device.makeLibrary(source: snowShaderSource, options: nil)
            func pipeline(_ v: String, _ f: String) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = library.makeFunction(name: v)
                d.fragmentFunction = library.makeFunction(name: f)
                let att = d.colorAttachments[0]!
                att.pixelFormat = .bgra8Unorm
                att.isBlendingEnabled = true
                // Premultiplied alpha.
                att.sourceRGBBlendFactor = .one
                att.sourceAlphaBlendFactor = .one
                att.destinationRGBBlendFactor = .oneMinusSourceAlpha
                att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                return try device.makeRenderPipelineState(descriptor: d)
            }
            flakePipeline = try pipeline("flakeVertex", "flakeFragment")
            groundPipeline = try pipeline("groundVertex", "groundFragment")
            spritePipeline = try pipeline("spriteVertex", "spriteFragment")
        } catch {
            fatalError("Shader compilation failed: \(error)")
        }
        santaAtlas = SantaArt.makeTexture(device: device, queue: queue)
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear; sd.magFilter = .linear; sd.mipFilter = .linear
        sd.sAddressMode = .clampToEdge; sd.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: sd)!
    }
}

/// Drives one display: steps its simulation each frame and draws it.
final class SnowRenderer: NSObject, MTKViewDelegate {
    let simulation: SnowSimulation
    private let ctx = MetalContext.shared
    private weak var screen: NSScreen?
    private var screenOrigin: CGPoint
    /// Only the built-in display physically tilts with the MacBook.
    private var isBuiltIn = false

    private static let inflight = 3
    private let semaphore = DispatchSemaphore(value: SnowRenderer.inflight)
    private var instanceBuffers: [MTLBuffer?] = Array(repeating: nil, count: SnowRenderer.inflight)
    private var spriteBuffers: [MTLBuffer?] = Array(repeating: nil, count: SnowRenderer.inflight)
    private var sprites: [SpriteInstance] = []
    private var santa: SantaFlight?
    private var displayID: CGDirectDisplayID = 0
    private var heightBuffers: [MTLBuffer?] = Array(repeating: nil, count: SnowRenderer.inflight)
    private var frameIndex = 0
    private var instances: [FlakeInstance] = []
    private var lastTime: CFTimeInterval = 0
    private var clock: Float = 0

    init(screen: NSScreen, simulation: SnowSimulation) {
        self.screen = screen
        self.screenOrigin = screen.frame.origin
        self.simulation = simulation
        super.init()
        updateScreen(screen)
    }

    func updateScreen(_ screen: NSScreen) {
        self.screen = screen
        self.screenOrigin = screen.frame.origin
        isBuiltIn = screen.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false
        displayID = screen.displayID ?? 0
        simulation.screenFrame = screen.frame
        simulation.visibleTop = screen.visibleFrame.maxY
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = lastTime == 0 ? Float(1.0 / 60.0) : Float(now - lastTime)
        lastTime = now
        clock += min(dt, 0.1)

        WindField.shared.advance(to: now)
        WindowTracker.shared.poll(now: now)

        let settings = Settings.shared
        let global = NSEvent.mouseLocation
        let local = CGPoint(x: global.x - screenOrigin.x, y: global.y - screenOrigin.y)
        let sensor = TiltSensor.shared
        let tiltOn = settings.tiltEnabled && (isBuiltIn || UserDefaults.standard.double(forKey: "debugTiltDegrees") != 0)
        simulation.step(dt: dt, mouse: local, scraping: settings.scrapingActive,
                        tilt: tiltOn ? sensor.tilt : 0, shake: tiltOn ? sensor.shake : 0)

        simulation.buildInstances(into: &instances)

        // Santa's sleigh.
        if santa == nil, SantaScheduler.shared.shouldStart(display: displayID, now: now) {
            santa = SantaFlight(width: simulation.width, height: simulation.height)
        }
        sprites.removeAll(keepingCapacity: true)
        if let flight = santa {
            flight.update(dt: min(dt, 0.1))
            flight.appendSprites(into: &sprites)
            flight.appendSparkles(into: &instances)
            if flight.finished {
                santa = nil
                SantaScheduler.shared.flightEnded(now: now)
            }
        }

        semaphore.wait()
        frameIndex = (frameIndex + 1) % SnowRenderer.inflight

        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = ctx.queue.makeCommandBuffer() else {
            semaphore.signal()
            return
        }
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].loadAction = .clear

        let scale = Float(view.window?.backingScaleFactor ?? screen?.backingScaleFactor ?? 2)
        var uniforms = Uniforms(viewW: simulation.width, viewH: simulation.height, time: clock, scale: scale)

        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else {
            semaphore.signal()
            return
        }

        // Accumulated snow: the ground drift plus a ledge on each window.
        let piles = simulation.visiblePiles
        if !piles.isEmpty {
            // Each pile's heights (masked where covered) packed at 256-byte aligned offsets.
            var offsets: [Int] = []
            var total = 0
            for p in piles {
                offsets.append(total)
                total += (p.count * 4 + 255) & ~255
            }
            let hb = buffer(&heightBuffers, minLength: total)
            let base = hb.contents()
            for (k, p) in piles.enumerated() {
                let dst = (base + offsets[k]).assumingMemoryBound(to: Float.self)
                for i in 0..<p.count { dst[i] = p.heights[i] * p.exposed[i] }
            }
            enc.setRenderPipelineState(ctx.groundPipeline)
            for (k, p) in piles.enumerated() {
                uniforms.columnCount = Float(p.count)
                uniforms.colWidth = p.colWidth
                uniforms.originX = p.originX
                uniforms.baseY = p.baseY
                uniforms.pileWidth = Float(p.count - 1) * p.colWidth
                uniforms.snowTop = min(p.maxHeight + 10, simulation.height - p.baseY)
                enc.setFragmentBuffer(hb, offset: offsets[k], index: 0)
                enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
                enc.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }

        // Santa flies behind the falling snow.
        if !sprites.isEmpty, let atlas = ctx.santaAtlas {
            let length = sprites.count * MemoryLayout<SpriteInstance>.stride
            let sb = buffer(&spriteBuffers, minLength: length)
            sprites.withUnsafeBytes { raw in
                sb.contents().copyMemory(from: raw.baseAddress!, byteCount: raw.count)
            }
            enc.setRenderPipelineState(ctx.spritePipeline)
            enc.setVertexBuffer(sb, offset: 0, index: 0)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            enc.setFragmentTexture(atlas, index: 0)
            enc.setFragmentSamplerState(ctx.sampler, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: sprites.count)
        }

        // Falling flakes, debris and brush ring.
        if !instances.isEmpty {
            let length = instances.count * MemoryLayout<FlakeInstance>.stride
            let ib = buffer(&instanceBuffers, minLength: length)
            instances.withUnsafeBytes { raw in
                ib.contents().copyMemory(from: raw.baseAddress!, byteCount: raw.count)
            }
            enc.setRenderPipelineState(ctx.flakePipeline)
            enc.setVertexBuffer(ib, offset: 0, index: 0)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: instances.count)
        }

        enc.endEncoding()
        cmd.present(drawable)
        let sem = semaphore
        cmd.addCompletedHandler { _ in sem.signal() }
        cmd.commit()
    }

    private func buffer(_ ring: inout [MTLBuffer?], minLength: Int) -> MTLBuffer {
        if let b = ring[frameIndex], b.length >= minLength { return b }
        let len = max(minLength * 2, 4096)
        let b = ctx.device.makeBuffer(length: len, options: .storageModeShared)!
        ring[frameIndex] = b
        return b
    }
}
