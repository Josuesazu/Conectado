import AppKit
import AVFoundation
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let overlay = OverlayController()
    private let usb = USBMonitor()
    private let bluetooth = BluetoothMonitor()
    private let displays = DisplayMonitor()
    private let logitech = LogitechMonitor()
    private let batteryWatcher = BatteryWatcher()
    private let focus = FocusMonitor()
    private let status = SystemStatus()
    private let iphoneCamera = iPhoneCameraMonitor()
    private let cameraPreview = CameraPreviewController()
    private var cameraPreviewItem: NSMenuItem!
    private var cameraUsage: [String: Bool] = [:]
    private var cameraUsageTimer: Timer?
    private var unlockItem: NSMenuItem!
    private var batteryTimer: Timer?
    /// Tras despertar el Mac los dispositivos se reconectan solos: no queremos una lluvia de tarjetas.
    private var quietUntil = Date()

    private var cardItem: NSMenuItem!
    private var islandItem: NSMenuItem!
    private var bannerItem: NSMenuItem!
    private var dockItem: NSMenuItem!
    private var disconnectsItem: NSMenuItem!
    private var soundItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var lowBatteryItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.registerDefaults()
        setupStatusItem()

        let handler: (DeviceEvent) -> Void = { [weak self] event in self?.handle(event) }
        usb.onEvent = handler
        bluetooth.onEvent = handler
        displays.onEvent = handler
        displays.onReconfigureStart = { [weak self] seconds in self?.overlay.hold(for: seconds) }
        logitech.onEvent = handler
        bluetooth.onDetails = { [weak self] key, battery, name in
            self?.overlay.updateDetails(deviceKey: key, battery: battery, name: name)
        }

        // Batería baja: cada lectura pasa por el vigilante, que decide si toca avisar (10 % y 5 %).
        let reading: (DeviceEvent) -> Void = { [weak self] event in self?.batteryWatcher.report(event) }
        bluetooth.onBatteryReading = reading
        iphoneCamera.onBatteryReading = { [weak self] event in
            self?.batteryWatcher.report(event)
            if let level = event.battery.main {
                self?.cameraPreview.updateBattery(deviceID: String(event.deviceKey.dropFirst("iphone-cam:".count)), level: level,
                                                  charging: event.customStatus?.contains("cargando") == true)
            }
        }
        cameraPreview.batteryProvider = { iPhoneCameraMonitor.battery(forCamera: $0) }
        watchCameras()
        iphoneCamera.start()
        logitech.onBatteryReading = reading
        batteryWatcher.onLowBattery = { [weak self] warning in
            var warning = warning
            warning = DeviceEvent(deviceKey: warning.deviceKey + "|low", name: warning.name, symbol: warning.symbol,
                                  transport: warning.transport, connected: true, battery: warning.battery,
                                  lowBattery: warning.lowBattery, lowBatteryPart: warning.lowBatteryPart)
            self?.overlay.enqueue(warning)
        }
        // Los Bluetooth se vuelven a leer cada 3 minutos (los Logitech tienen su propio temporizador).
        batteryTimer = Timer.scheduledTimer(withTimeInterval: LogitechMonitor.pollInterval, repeats: true) { [weak self] _ in
            self?.bluetooth.pollBatteries()
        }

        focus.start()
        status.onUnlock = { [weak self] in
            guard Settings.unlockSummary else { return }
            // Un segundo para que se vea el escritorio antes de la tarjeta.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self?.overlay.enqueue(SystemStatus.event()) }
        }
        status.start()
        overlay.isQuiet = { [weak self] in self?.focus.isFocused ?? false }

        usb.start()
        bluetooth.start()
        displays.start()
        logitech.start()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.quietUntil = Date().addingTimeInterval(8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self?.displays.resync() }
        }

        if CommandLine.arguments.contains("--show") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.showConnected() }
        }
        if CommandLine.arguments.contains("--demo-low") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.demoLowBattery()
                self.demoCriticalBattery()
            }
        }
        if CommandLine.arguments.contains("--demo-unlock") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let e = SystemStatus.event()
                Trace.log("resumen: \(e.name) · \(e.statusText) · batería \(e.battery.main.map(String.init) ?? "?")")
                self.overlay.enqueue(e)
            }
        }
        if CommandLine.arguments.contains("--demo-dock") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.demoDock() }
        }
        if CommandLine.arguments.contains("--demo-hub") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.demoHub() }
        }
        if CommandLine.arguments.contains("--demo-monitor") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.demoMonitorWithHub() }
        }
        if CommandLine.arguments.contains("--demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.runDemo() }
        }
    }

    private func handle(_ event: DeviceEvent) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.handle(event) }
            return
        }
        if !event.connected { batteryWatcher.forget(deviceKey: event.deviceKey) }
        guard Date() >= quietUntil else { return }
        if !event.connected && !Settings.showDisconnects { return }
        overlay.enqueue(event)
    }

    // MARK: - Menú de la barra

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: Symbols.first(["cable.connector", "dot.radiowaves.left.and.right"]),
                            accessibilityDescription: "Conectado")
        image?.isTemplate = true
        statusItem.button?.image = image

        let menu = NSMenu()
        menu.delegate = self

        let title = NSMenuItem(title: "Conectado", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        menu.addItem(item("Mostrar mis dispositivos", #selector(showConnected)))
        let demo = NSMenuItem(title: "Probar animación", action: nil, keyEquivalent: "")
        let demoMenu = NSMenu()
        demoMenu.addItem(item("AirPods Pro (con batería)", #selector(demoAirPods)))
        demoMenu.addItem(item("Magic Keyboard", #selector(demoKeyboard)))
        demoMenu.addItem(item("Memoria USB", #selector(demoUSB)))
        demoMenu.addItem(item("Pantalla externa", #selector(demoDisplay)))
        demoMenu.addItem(item("Monitor con hub USB (espera 5 s)", #selector(demoMonitorWithHub)))
        demoMenu.addItem(item("Varios a la vez (hub USB)", #selector(demoHub)))
        demoMenu.addItem(item("Desconexión", #selector(demoDisconnect)))
        demoMenu.addItem(.separator())
        demoMenu.addItem(item("Batería baja (10 %)", #selector(demoLowBattery)))
        demoMenu.addItem(item("Batería crítica (5 %)", #selector(demoCriticalBattery)))
        demoMenu.addItem(item("AirPods con batería baja", #selector(demoLowAirPods)))
        demoMenu.addItem(.separator())
        demoMenu.addItem(item("Discreta (como con No molestar)", #selector(demoFocusNotification)))
        demoMenu.addItem(item("Al desbloquear (batería y Wi‑Fi)", #selector(demoUnlock)))
        demoMenu.addItem(item("Desde el Dock", #selector(demoDock)))
        demoMenu.addItem(item("Vista previa de cámara", #selector(demoCameraPreview)))
        demoMenu.addItem(.separator())
        demoMenu.addItem(item("Todas seguidas", #selector(runDemo)))
        demo.submenu = demoMenu
        menu.addItem(demo)
        menu.addItem(.separator())

        let styleHeader = NSMenuItem(title: "Estilo", action: nil, keyEquivalent: "")
        styleHeader.isEnabled = false
        menu.addItem(styleHeader)
        cardItem = item("Tarjeta (abajo)", #selector(setCard))
        islandItem = item("Isla (desde el notch)", #selector(setIsland))
        menu.addItem(cardItem)
        menu.addItem(islandItem)
        bannerItem = item("Notificación (arriba a la derecha)", #selector(setBanner))
        menu.addItem(bannerItem)
        dockItem = item("Dock (junto a la papelera)", #selector(setDock))
        menu.addItem(dockItem)
        menu.addItem(.separator())

        disconnectsItem = item("Mostrar desconexiones", #selector(toggleDisconnects))
        soundItem = item("Sonido", #selector(toggleSound))
        loginItem = item("Abrir al iniciar sesión", #selector(toggleLogin))
        lowBatteryItem = item("Avisos de batería baja (10 % y 5 %)", #selector(toggleLowBattery))
        menu.addItem(lowBatteryItem)
        unlockItem = item("Batería y Wi‑Fi al desbloquear", #selector(toggleUnlock))
        menu.addItem(unlockItem)
        cameraPreviewItem = item("Vista previa al usar una cámara", #selector(toggleCameraPreview))
        menu.addItem(cameraPreviewItem)
        menu.addItem(disconnectsItem)
        menu.addItem(soundItem)
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Salir", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        cardItem?.state = Settings.style == .card ? .on : .off
        islandItem?.state = Settings.style == .island ? .on : .off
        dockItem?.state = Settings.style == .dock ? .on : .off
        bannerItem?.state = Settings.style == .banner ? .on : .off
        disconnectsItem?.state = Settings.showDisconnects ? .on : .off
        soundItem?.state = Settings.sound ? .on : .off
        lowBatteryItem?.state = Settings.lowBatteryAlerts ? .on : .off
        unlockItem?.state = Settings.unlockSummary ? .on : .off
        cameraPreviewItem?.state = Settings.cameraPreview ? .on : .off
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func setCard() { Settings.style = .card }
    @objc private func setIsland() { Settings.style = .island }
    @objc private func setDock() { Settings.style = .dock }
    @objc private func setBanner() { Settings.style = .banner }
    @objc private func toggleDisconnects() { Settings.showDisconnects.toggle() }
    @objc private func toggleSound() { Settings.sound.toggle() }
    @objc private func toggleLowBattery() { Settings.lowBatteryAlerts.toggle() }
    @objc private func toggleUnlock() { Settings.unlockSummary.toggle() }
    @objc private func toggleCameraPreview() {
        Settings.cameraPreview.toggle()
        if !Settings.cameraPreview { cameraPreview.close() }
    }

    // MARK: - Cámaras

    /// Cuando una app empieza a usar una cámara externa (el iPhone por Continuidad, una webcam USB…)
    /// se abre su vista previa; se cierra sola cuando esa app deja de usarla.
    private func watchCameras() {
        cameraUsage = CameraUsage.states()
        Trace.log("cámaras: " + cameraUsage.map { "\(AVCaptureDevice(uniqueID: $0.key)?.localizedName ?? $0.key)=\($0.value ? "en uso" : "libre")" }.joined(separator: ", "))
        cameraUsageTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkCameraUsage() }
        NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] note in
            guard let device = note.object as? AVCaptureDevice else { return }
            self?.cameraPreview.deviceDisconnected(device.uniqueID)
        }
    }

    private func checkCameraUsage() {
        let now = CameraUsage.states()
        defer { cameraUsage = now }
        guard Settings.cameraPreview, !cameraPreview.isShowing else { return }
        for (uid, inUse) in now where inUse && cameraUsage[uid] != true {
            guard let device = AVCaptureDevice(uniqueID: uid), device.deviceType != .builtInWideAngleCamera else { continue }
            Trace.log("cámara en uso: \(device.localizedName)")
            guard !focus.isFocused else { return } // con No molestar no se abre sola
            // La app que la está usando (normalmente la que está delante: FaceTime, Zoom…).
            let front = NSWorkspace.shared.frontmostApplication
            let owner = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
            cameraPreview.show(device, autoClose: true, owner: owner)
            return
        }
    }

    @objc private func demoDock() {
        overlay.styleNext = .dock
        overlay.enqueue(DeviceEvent(deviceKey: "demo:dock:\(UUID())", name: "Logitech G502 Lightspeed Mouse", symbol: "computermouse",
                                    transport: .wireless, connected: true, battery: Battery(main: 55)))
    }

    @objc private func demoCameraPreview() {
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.continuityCamera, .external, .builtInWideAngleCamera],
                                                       mediaType: .video, position: .unspecified).devices
        if let device = devices.first(where: { $0.deviceType != .builtInWideAngleCamera }) ?? devices.first {
            cameraPreview.show(device)
        }
    }
    @objc private func demoUnlock() { overlay.enqueue(SystemStatus.event()) }


    @objc private func demoLowBattery() {
        overlay.enqueue(DeviceEvent(deviceKey: "demo:low:\(UUID())", name: "Logitech G502 Lightspeed Mouse",
                                    symbol: "computermouse", transport: .wireless, connected: true,
                                    battery: Battery(main: 10), lowBattery: 10))
    }

    @objc private func demoCriticalBattery() {
        overlay.enqueue(DeviceEvent(deviceKey: "demo:crit:\(UUID())", name: "Logitech G502 Lightspeed Mouse",
                                    symbol: "computermouse", transport: .wireless, connected: true,
                                    battery: Battery(main: 5), lowBattery: 5))
    }

    @objc private func demoLowAirPods() {
        overlay.enqueue(DeviceEvent(deviceKey: "demo:lowpods:\(UUID())", name: "AirPods Pro de Josu",
                                    symbol: Symbols.first(["airpods.pro", "airpodspro", "airpods"]),
                                    transport: .bluetooth, connected: true,
                                    battery: Battery(left: 8, right: 34, caseLevel: 60),
                                    lowBattery: 8, lowBatteryPart: "Auricular izquierdo"))
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "No se pudo cambiar el inicio automático"
            alert.informativeText = "Mueve Conectado.app a la carpeta Aplicaciones e inténtalo de nuevo.\n\n\(error.localizedDescription)"
            alert.runModal()
        }
    }

    // MARK: - Demos

    /// Enseña una tarjeta por cada dispositivo conectado ahora mismo, con su nombre real.
    @objc private func showConnected() {
        let all = bluetooth.connectedDevices()
            + logitech.connectedDevices.values.sorted { $0.name < $1.name }
            + usb.connectedDevices
        all.forEach(overlay.enqueue)
    }

    @objc private func demoAirPods() {
        let key = "demo:airpods:\(UUID())"
        overlay.enqueue(DeviceEvent(deviceKey: key, name: "AirPods Pro", symbol: Symbols.first(["airpods.pro", "airpodspro", "airpods"]),
                                    transport: .bluetooth, connected: true))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
            self.overlay.updateBattery(deviceKey: key, battery: Battery(left: 92, right: 88, caseLevel: 64))
        }
    }

    /// Lo que se ve con No molestar activo: la notificación discreta, sin sonido.
    @objc private func demoFocusNotification() {
        overlay.quietNext = true
        overlay.enqueue(DeviceEvent(deviceKey: "demo:focus:\(UUID())", name: "Logitech G502 Lightspeed Mouse", symbol: "computermouse",
                                 transport: .wireless, connected: true, battery: Battery(main: 55)))
    }

    @objc private func demoKeyboard() {
        overlay.enqueue(DeviceEvent(deviceKey: "demo:kb:\(UUID())", name: "Magic Keyboard", symbol: "keyboard",
                                    transport: .bluetooth, connected: true, battery: Battery(main: 76)))
    }

    @objc private func demoUSB() {
        overlay.enqueue(DeviceEvent(deviceKey: "demo:usb:\(UUID())", name: "SanDisk Extreme",
                                    symbol: Symbols.first(["externaldrive.fill", "externaldrive"]),
                                    transport: .usb, connected: true))
    }

    @objc private func demoDisplay() {
        overlay.enqueue(DeviceEvent(deviceKey: "demo:display:\(UUID())", name: "Studio Display", symbol: "display",
                                    transport: .display, connected: true))
    }

    /// Simula enchufar un hub USB: llegan varios casi a la vez y el ratón (por su receptor) un poco después.
    @objc private func demoHub() {
        Trace.log("hub enchufado (simulado)")
        let arrivals: [(Double, DeviceEvent)] = [
            (0.0, DeviceEvent(deviceKey: "demo:hub-kb:\(UUID())", name: "Logitech G513 Keyboard", symbol: "keyboard",
                              transport: .usb, connected: true)),
            (0.3, DeviceEvent(deviceKey: "demo:hub-sd:\(UUID())", name: "Lector de tarjetas",
                              symbol: Symbols.first(["sdcard.fill", "sdcard"]), transport: .usb, connected: true)),
            (0.6, DeviceEvent(deviceKey: "demo:hub-hs:\(UUID())", name: "Logitech G435 Gaming Headset", symbol: "headphones",
                              transport: .usb, connected: true)),
            (2.6, DeviceEvent(deviceKey: "demo:hub-ms:\(UUID())", name: "Logitech G502 Lightspeed Mouse", symbol: "computermouse",
                              transport: .wireless, connected: true, battery: Battery(main: 55))),
        ]
        for (delay, event) in arrivals {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                Trace.log("llega: \(event.name)")
                self.overlay.enqueue(event)
            }
        }
    }

    /// Simula enchufar el monitor: llegan primero los USB de su hub y el monitor tarda 5 s.
    @objc private func demoMonitorWithHub() {
        Trace.log("monitor enchufado (simulado); llegan teclado y audífonos")
        overlay.hold(for: DisplayMonitor.connectDelay + 0.3)
        overlay.enqueue(DeviceEvent(deviceKey: "demo:kb2:\(UUID())", name: "Logitech G513 Keyboard", symbol: "keyboard",
                                    transport: .usb, connected: true))
        overlay.enqueue(DeviceEvent(deviceKey: "demo:hs:\(UUID())", name: "Logitech G435 Gaming Headset", symbol: "headphones",
                                    transport: .usb, connected: true))
        DispatchQueue.main.asyncAfter(deadline: .now() + DisplayMonitor.connectDelay) {
            self.overlay.enqueue(DeviceEvent(deviceKey: "demo:mon:\(UUID())", name: "VG27AQL3A", symbol: "display",
                                             transport: .display, connected: true))
        }
    }

    @objc private func demoDisconnect() {
        overlay.enqueue(DeviceEvent(deviceKey: "demo:mouse:\(UUID())", name: "MX Master 3S", symbol: "computermouse",
                                    transport: .bluetooth, connected: false))
    }

    @objc private func runDemo() {
        demoAirPods()
        demoKeyboard()
        demoUSB()
        demoDisplay()
        demoDisconnect()
    }
}
