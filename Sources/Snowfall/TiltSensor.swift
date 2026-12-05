import Foundation
import IOKit
import IOKit.hid

/// Reads the built-in accelerometer on Apple Silicon MacBooks (AppleSPUHIDDevice "accel",
/// vendor usage page 0xFF00 / usage 3). No special permissions are required.
/// Reports are 22 bytes; x/y/z are little-endian Int32 at offsets 6/10/14 in units of 1/65536 g.
final class TiltSensor {
    static let shared = TiltSensor()

    /// True once at least one report has been received.
    private(set) var available = false
    /// Decaying "shake energy" in g (0 when still).
    private(set) var shake: Float = 0

    private var manager: IOHIDManager?
    private var reportBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private var gravity = SIMD3<Float>(0, 0, -1)
    private var baseline: Float?
    private var samples = 0
    private var running = false

    /// Calibrated roll in radians, positive = right edge of the screen lower.
    var tilt: Float {
        let debug = UserDefaults.standard.double(forKey: "debugTiltDegrees")
        if debug != 0 { return Float(debug) * .pi / 180 }
        guard available, let baseline else { return 0 }
        let t = rawRoll - baseline
        return Settings.shared.invertTilt ? -t : t
    }

    private var rawRoll: Float {
        atan2(gravity.x, sqrt(gravity.y * gravity.y + gravity.z * gravity.z))
    }

    func start() {
        guard !running else { return }
        running = true
        wakeDriver()

        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [
            kIOHIDVendorIDKey: 0x05AC,
            kIOHIDPrimaryUsagePageKey: 0xFF00,
            kIOHIDPrimaryUsageKey: 3,
        ] as CFDictionary)
        guard IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess,
              let devices = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>,
              let device = devices.first else {
            running = false
            return
        }
        manager = mgr
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceRegisterInputReportCallback(device, reportBuffer, 64, { ctx, _, _, _, _, report, length in
            guard let ctx, length >= 18 else { return }
            Unmanaged<TiltSensor>.fromOpaque(ctx).takeUnretainedValue().handle(report)
        }, ctx)
    }

    func stop() {
        guard running, let manager else { return }
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
        running = false
        available = false
        shake = 0
    }

    /// Treat the current orientation as level.
    func recalibrate() { baseline = nil; samples = 0 }

    private func handle(_ r: UnsafeMutablePointer<UInt8>) {
        func axis(_ o: Int) -> Float {
            let v = UInt32(r[o]) | UInt32(r[o + 1]) << 8 | UInt32(r[o + 2]) << 16 | UInt32(r[o + 3]) << 24
            return Float(Int32(bitPattern: v)) / 65536
        }
        let sample = SIMD3<Float>(axis(6), axis(10), axis(14))
        let mag = (sample * sample).sum().squareRoot()
        guard mag > 0.3 && mag < 4 else { return }

        // Shake = deviation from the slow gravity estimate.
        let d = sample - gravity
        let jolt = (d * d).sum().squareRoot()
        shake = max(shake * 0.94, jolt)

        // Low-pass (~0.15 s at 100 Hz) for a steady gravity vector.
        gravity += (sample - gravity) * 0.07
        available = true
        samples += 1
        // Calibrate after the filter has settled.
        if baseline == nil && samples > 40 { baseline = rawRoll }
    }

    /// Ask the sensor processor to stream reports (harmless if already streaming).
    private func wakeDriver() {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDriver"), &iter) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iter) }
        var service = IOIteratorNext(iter)
        while service != 0 {
            if let accel = IORegistryEntryCreateCFProperty(service, "dispatchAccel" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Bool, accel {
                IORegistryEntrySetCFProperty(service, "SensorPropertyReportingState" as CFString, 1 as CFNumber)
                IORegistryEntrySetCFProperty(service, "SensorPropertyPowerState" as CFString, 1 as CFNumber)
                IORegistryEntrySetCFProperty(service, "ReportInterval" as CFString, 10000 as CFNumber)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iter)
        }
    }
}
