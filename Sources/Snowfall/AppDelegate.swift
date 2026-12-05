import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var overlays: [CGDirectDisplayID: OverlayWindow] = [:]
    private var hotKeys: [EventHotKeyRef?] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = MetalContext.shared

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Snowfall")
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        rebuildOverlays()

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged),
            name: Settings.didChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensSlept),
            name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensWoke),
            name: NSWorkspace.screensDidWakeNotification, object: nil)

        registerHotKeys()
        updateTiltSensor()
    }

    private func updateTiltSensor() {
        if Settings.shared.tiltEnabled && !Settings.shared.paused && !screensAsleep {
            TiltSensor.shared.start()
        } else {
            TiltSensor.shared.stop()
        }
    }

    // MARK: - Overlays (one per display)

    @objc private func screensChanged() { rebuildOverlays() }

    private func rebuildOverlays() {
        var keep: [CGDirectDisplayID: OverlayWindow] = [:]
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            if let existing = overlays[id],
               Float(screen.frame.width) == existing.renderer.simulation.width,
               Float(screen.frame.height) == existing.renderer.simulation.height {
                existing.setFrame(screen.frame, display: true)
                existing.renderer.updateScreen(screen)
                keep[id] = existing
            } else {
                // Carry accumulated snow across a rebuild when the width is unchanged.
                let previous = overlays[id]?.renderer.simulation.ground.heights
                overlays[id]?.close()
                let sim = SnowSimulation(screenFrame: screen.frame, visibleTop: screen.visibleFrame.maxY, restoring: previous)
                let window = OverlayWindow(screen: screen, simulation: sim)
                window.orderFrontRegardless()
                keep[id] = window
            }
        }
        for (id, w) in overlays where keep[id] == nil { w.close() }
        overlays = keep
        applyPause()
    }

    @objc private func settingsChanged() {
        for w in overlays.values { w.applyLayer(); w.orderFrontRegardless() }
        applyPause()
        updateTiltSensor()
    }

    private var screensAsleep = false
    @objc private func screensSlept() { screensAsleep = true; applyPause(); updateTiltSensor() }
    @objc private func screensWoke() { screensAsleep = false; applyPause(); updateTiltSensor() }

    private func applyPause() {
        let paused = Settings.shared.paused || screensAsleep
        for w in overlays.values { w.setPaused(paused) }
        if let button = statusItem?.button {
            button.appearsDisabled = Settings.shared.paused
        }
    }

    // MARK: - Global hot keys (Carbon – no Accessibility permission required)

    private func registerHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            DispatchQueue.main.async {
                guard let app = NSApp.delegate as? AppDelegate else { return }
                switch hk.id {
                case 1: app.toggleInteraction()
                case 2: app.clearSnow()
                case 3: app.togglePause()
                case 4: SantaScheduler.shared.sendNow()
                default: break
                }
            }
            return noErr
        }, 1, &spec, nil, nil)

        let mods = UInt32(controlKey | optionKey | cmdKey)
        let sig = OSType(0x534E4F57) // 'SNOW'
        for (id, key) in [(UInt32(1), kVK_ANSI_S), (2, kVK_ANSI_C), (3, kVK_ANSI_P), (4, kVK_ANSI_X)] {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), mods, EventHotKeyID(signature: sig, id: id),
                                GetApplicationEventTarget(), 0, &ref)
            hotKeys.append(ref)
        }
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        handlers.removeAll()
        nextTag = 1
        let s = Settings.shared

        let header = NSMenuItem(title: "Snowfall", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        menu.addItem(toggle("Snowing", s.snowing) { s.snowing.toggle() })
        menu.addItem(toggle("Pause Animation  ⌃⌥⌘P", s.paused) { s.paused.toggle() })
        menu.addItem(submenu("Intensity", Settings.Intensity.allCases, s.intensity, { $0.title }) { s.intensity = $0 })
        menu.addItem(submenu("Wind", Settings.Wind.allCases, s.wind, { $0.title }) { s.wind = $0 })
        menu.addItem(toggle("Wind Gusts", s.gusts) { s.gusts.toggle() })

        menu.addItem(.separator())
        menu.addItem(toggle("Accumulate Snow", s.accumulate) { s.accumulate.toggle() })
        menu.addItem(toggle("Snow Settles on Windows", s.snowOnWindows) { s.snowOnWindows.toggle() })
        menu.addItem(toggle("Windows Shield Snow", s.windowShield) { s.windowShield.toggle() })
        menu.addItem(submenu("Melting", Settings.Melt.allCases, s.melt, { $0.title }) { s.melt = $0 })
        menu.addItem(submenu("Maximum Depth", Settings.Depth.allCases, s.depth, { $0.title }) { s.depth = $0 })
        menu.addItem(action("Clear All Snow  ⌃⌥⌘C") { [weak self] in self?.clearSnow() })

        menu.addItem(.separator())
        let hint = NSMenuItem(title: "Scrape: hold \(s.trigger.title) and move the mouse", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(toggle("Interaction Mode (always scrape)  ⌃⌥⌘S", s.interactionMode) { s.interactionMode.toggle() })
        menu.addItem(submenu("Scrape Modifier", Settings.Trigger.allCases, s.trigger, { $0.title }) { s.trigger = $0 })
        menu.addItem(submenu("Brush Size", Settings.Brush.allCases, s.brush, { $0.title }) { s.brush = $0 })
        menu.addItem(toggle("Show Shovel", s.showBrush) { s.showBrush.toggle() })

        menu.addItem(.separator())
        let sensor = TiltSensor.shared
        let tiltTitle = s.tiltEnabled && !sensor.available && !s.paused
            ? "Tilt & Shake to Slide Snow (no motion sensor found)"
            : "Tilt & Shake to Slide Snow"
        menu.addItem(toggle(tiltTitle, s.tiltEnabled) { s.tiltEnabled.toggle() })
        if s.tiltEnabled {
            menu.addItem(toggle("Reverse Tilt Direction", s.invertTilt) { s.invertTilt.toggle() })
            menu.addItem(action("Set Current Position as Level") { TiltSensor.shared.recalibrate() })
        }

        menu.addItem(.separator())
        menu.addItem(submenu("Santa's Sleigh", Settings.Santa.allCases, s.santa, { $0.title }) { s.santa = $0 })
        menu.addItem(action("Send Santa Now  ⌃⌥⌘X") { SantaScheduler.shared.sendNow() })

        menu.addItem(.separator())
        menu.addItem(submenu("Snow Layer", Settings.Layer.allCases, s.layer, { $0.title }) { s.layer = $0 })

        menu.addItem(.separator())
        // Opens the page in the browser; the app itself still makes no network connections.
        menu.addItem(action("☕ Buy Me a Coffee…") {
            if let url = URL(string: "https://rjdas.com/coffee?app=snowfall") { NSWorkspace.shared.open(url) }
        })
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Snowfall", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    func toggleInteraction() { Settings.shared.interactionMode.toggle() }
    func togglePause() { Settings.shared.paused.toggle() }
    func clearSnow() { overlays.values.forEach { $0.renderer.simulation.clearSnow() } }

    // MARK: Menu helpers

    private var handlers: [Int: () -> Void] = [:]
    private var nextTag = 1

    private func action(_ title: String, _ handler: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
        item.target = self
        item.tag = nextTag
        handlers[nextTag] = handler
        nextTag += 1
        return item
    }

    private func toggle(_ title: String, _ on: Bool, _ handler: @escaping () -> Void) -> NSMenuItem {
        let item = action(title, handler)
        item.state = on ? .on : .off
        return item
    }

    private func submenu<T: Equatable>(_ title: String, _ values: [T], _ current: T,
                                       _ name: (T) -> String, _ set: @escaping (T) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for v in values {
            sub.addItem(toggle(name(v), v == current) { set(v) })
        }
        item.submenu = sub
        return item
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        handlers[sender.tag]?()
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
