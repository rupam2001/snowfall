import AppKit
import MetalKit

/// Borderless, transparent, click-through window covering one display.
final class OverlayWindow: NSWindow {
    let renderer: SnowRenderer
    let metalView: MTKView

    init(screen: NSScreen, simulation: SnowSimulation) {
        renderer = SnowRenderer(screen: screen, simulation: simulation)
        metalView = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: MetalContext.shared.device)

        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true          // never steal clicks, scrolls or drags
        isReleasedWhenClosed = false
        canHide = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        applyLayer()

        metalView.colorPixelFormat = .bgra8Unorm
        metalView.framebufferOnly = true
        metalView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        metalView.layer?.isOpaque = false
        metalView.autoResizeDrawable = true      // drawable tracks the Retina backing scale
        metalView.preferredFramesPerSecond = 60
        metalView.delegate = renderer
        metalView.autoresizingMask = [.width, .height]
        contentView = metalView

        setFrame(screen.frame, display: true)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func applyLayer() {
        switch Settings.shared.layer {
        case .aboveWindows:
            level = .statusBar
        case .desktop:
            level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        }
    }

    func setPaused(_ paused: Bool) {
        metalView.isPaused = paused
    }
}
