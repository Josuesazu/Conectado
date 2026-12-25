import Foundation
import IOBluetooth
import IOKit

/// Escucha conexiones Bluetooth (AirPods, teclados, ratones, mandos…).
final class BluetoothMonitor: NSObject {
    var onEvent: ((DeviceEvent) -> Void)?
    var onDetails: ((String, Battery?, String?) -> Void)?
    /// Cada lectura de batería (al conectar y en el sondeo periódico), para los avisos de batería baja.
    var onBatteryReading: ((DeviceEvent) -> Void)?

    /// Dispositivos conectados que conocemos (clave → evento base con nombre e icono).
    private var baseEvents: [String: DeviceEvent] = [:]

    private var connectNote: IOBluetoothUserNotification?
    private var disconnectNotes: [String: IOBluetoothUserNotification] = [:]
    private let launchDate = Date()

    func start() {
        connectNote = IOBluetoothDevice.register(forConnectNotifications: self,
                                                 selector: #selector(deviceConnected(_:device:)))
    }

    /// Dispositivos Bluetooth conectados ahora (sin iPhone/iPad/Mac). Pide su batería y nombre en segundo plano.
    func connectedDevices() -> [DeviceEvent] {
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [])
            .filter { $0.isConnected() && !Self.isContinuityDevice($0) }
        return devices.map { device in
            let key = key(for: device)
            let event = baseEvents[key] ?? makeEvent(device, connected: true)
            baseEvents[key] = event
            fetchBattery(address: device.addressString, key: key, attempt: 0)
            return event
        }
    }

    /// Vuelve a leer la batería de lo que está conectado (lo llama un temporizador cada pocos minutos).
    func pollBatteries() {
        for key in baseEvents.keys where key.hasPrefix("bt:") {
            fetchBattery(address: String(key.dropFirst(3)), key: key, attempt: 0, retries: false)
        }
    }

    private func makeEvent(_ device: IOBluetoothDevice, connected: Bool) -> DeviceEvent {
        let name = device.name ?? "Dispositivo Bluetooth"
        let symbol = Symbols.bluetooth(name: name, major: device.deviceClassMajor, minor: device.deviceClassMinor)
        return DeviceEvent(deviceKey: key(for: device), name: name, symbol: symbol, transport: .bluetooth, connected: connected)
    }

    private func key(for device: IOBluetoothDevice) -> String {
        "bt:" + (device.addressString ?? device.name ?? "desconocido")
    }

    // IOBluetooth entrega estos avisos en una cola secundaria: todo lo pasamos al hilo principal.
    @objc private func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.deviceConnected(note, device: device) }
            return
        }
        let key = key(for: device)
        disconnectNotes[key]?.unregister()
        disconnectNotes[key] = device.register(forDisconnectNotification: self,
                                               selector: #selector(deviceDisconnected(_:device:)))

        guard !Self.isContinuityDevice(device) else { return }
        let event = makeEvent(device, connected: true)
        baseEvents[key] = baseEvents[key].map { var e = $0; e.connected = true; return e } ?? event

        // Al arrancar, macOS nos avisa de todo lo que ya estaba conectado: no animamos,
        // pero sí leemos la batería (por si ya está baja).
        let isStartup = Date().timeIntervalSince(launchDate) <= 3
        if !isStartup { onEvent?(event) }
        fetchBattery(address: device.addressString, key: key, attempt: 0)
    }

    @objc private func deviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.deviceDisconnected(note, device: device) }
            return
        }
        let key = key(for: device)
        disconnectNotes.removeValue(forKey: key)?.unregister()
        guard !Self.isContinuityDevice(device) else { return }
        var event = baseEvents.removeValue(forKey: key) ?? makeEvent(device, connected: false)
        event.connected = false
        event.battery = Battery()
        onEvent?(event)
    }

    /// iPhone, iPad y Mac se conectan y desconectan solos por Handoff/Continuidad: no los mostramos.
    static func isContinuityDevice(_ device: IOBluetoothDevice) -> Bool {
        if device.deviceClassMajor == 0x01 || device.deviceClassMajor == 0x02 { return true }
        let n = (device.name ?? "").lowercased()
        return ["iphone", "ipad", "macbook", "imac", "mac mini", "mac studio"].contains { n.contains($0) }
    }

    /// La batería tarda un poco en publicarse tras conectar, así que reintentamos.
    func fetchBattery(address: String?, key: String, attempt: Int, retries: Bool = true) {
        guard let address else { return }
        let delays: [Double] = [0.8, 2.0, 4.0]
        guard attempt < (retries ? delays.count : 1) else { return }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delays[attempt]) { [weak self] in
            let details = BatteryReader.readDetails(address: address)
            DispatchQueue.main.async {
                guard let self else { return }
                if details.battery != nil || details.name != nil {
                    self.onDetails?(key, details.battery, details.name)
                }
                if var base = self.baseEvents[key] {
                    if let name = details.name, !name.isEmpty { base.name = name }
                    if let battery = details.battery { base.battery = battery }
                    self.baseEvents[key] = base
                    if details.battery != nil { self.onBatteryReading?(base) }
                }
                if details.battery == nil {
                    self.fetchBattery(address: address, key: key, attempt: attempt + 1, retries: retries)
                }
            }
        }
    }
}

enum BatteryReader {
    static func normalize(_ address: String) -> String {
        address.lowercased().filter { $0.isHexDigit }
    }

    static func read(address: String) -> Battery? {
        readDetails(address: address).battery
    }

    /// Batería y nombre personalizado ("AirPods Pro de Josu") del dispositivo.
    static func readDetails(address: String) -> (battery: Battery?, name: String?) {
        let target = normalize(address)
        let profile = readSystemProfiler(target)
        if let hid = readHID(target) { return (hid, profile.name) }
        return profile
    }

    /// Accesorios Apple (Magic Keyboard / Mouse / Trackpad) publican la batería en IORegistry.
    private static func readHID(_ target: String) -> Battery? {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iter) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iter) }
        var service = IOIteratorNext(iter)
        while service != 0 {
            defer { IOObjectRelease(service) }
            if let addr: String = USBMonitor.prop(service, "DeviceAddress"), normalize(addr) == target,
               let pct: Int = USBMonitor.prop(service, "BatteryPercent") {
                return Battery(main: pct)
            }
            service = IOIteratorNext(iter)
        }
        return nil
    }

    /// AirPods y demás: system_profiler expone la batería izquierda/derecha/estuche.
    private static func readSystemProfiler(_ target: String) -> (battery: Battery?, name: String?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return (nil, nil) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let json = try? JSONSerialization.jsonObject(with: data),
              let (name, device) = findDevice(in: json, target: target, name: nil) else { return (nil, nil) }

        func pct(_ key: String) -> Int? {
            guard let s = device[key] as? String else { return nil }
            return Int(s.filter { $0.isNumber })
        }
        let battery = Battery(main: pct("device_batteryLevelMain") ?? pct("device_batteryLevel"),
                              left: pct("device_batteryLevelLeft"),
                              right: pct("device_batteryLevelRight"),
                              caseLevel: pct("device_batteryLevelCase"))
        return (battery.isEmpty ? nil : battery, name)
    }

    /// Busca el diccionario del dispositivo; su clave en el JSON es el nombre que ve el usuario.
    private static func findDevice(in node: Any, target: String, name: String?) -> (String?, [String: Any])? {
        if let dict = node as? [String: Any] {
            if let addr = dict["device_address"] as? String, normalize(addr) == target { return (name, dict) }
            for (key, value) in dict {
                if let found = findDevice(in: value, target: target, name: key) { return found }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let found = findDevice(in: value, target: target, name: name) { return found }
            }
        }
        return nil
    }
}
