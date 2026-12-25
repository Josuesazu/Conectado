import Foundation
import IOKit.hid

/// Habla HID++ con los receptores Logitech (Lightspeed / Unifying / Bolt).
/// El receptor USB solo se anuncia como "USB Receiver"; preguntándole por HID++ obtenemos
/// el nombre real del ratón o teclado, su tipo y su batería. Además el receptor avisa
/// cuando el dispositivo se enciende o se apaga, aunque el receptor siga enchufado.
final class LogitechMonitor {
    var onEvent: ((DeviceEvent) -> Void)?
    /// Cada lectura de batería (al conectar y cada pocos minutos), para los avisos de batería baja.
    var onBatteryReading: ((DeviceEvent) -> Void)?
    static let pollInterval: TimeInterval = 180

    private var thread: Thread?
    private var manager: IOHIDManager?
    private var receivers: [Int: Receiver] = [:]
    private let launchDate = Date()
    /// Copia (en el hilo principal) de los dispositivos encendidos, para "Mostrar mis dispositivos".
    private(set) var connectedDevices: [String: DeviceEvent] = [:]

    private func publish(_ r: Receiver, _ idx: UInt8, _ info: DeviceInfo?, online: Bool) {
        let key = key(r, idx)
        var event: DeviceEvent?
        if online, let info {
            event = DeviceEvent(deviceKey: key, name: info.name, symbol: info.symbol, transport: .wireless,
                                connected: true, battery: Battery(main: info.battery))
        }
        DispatchQueue.main.async { [weak self] in self?.connectedDevices[key] = event }
    }

    final class Receiver {
        let device: IOHIDDevice
        let id: Int
        weak var monitor: LogitechMonitor?
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        var online: [UInt8: Bool] = [:]
        var info: [UInt8: DeviceInfo] = [:]
        // Petición en curso: (índice de dispositivo, índice de función HID++, función|swId)
        var waiting: (UInt8, UInt8, UInt8)?
        var response: [UInt8]?
        var opened = false
        /// Mientras hacemos consultas, los avisos de conexión se encolan para no pisarlas.
        var busy = false
        var pendingLinks: [(UInt8, Bool)] = []

        init(device: IOHIDDevice, id: Int) {
            self.device = device
            self.id = id
        }
        deinit { buffer.deallocate() }
    }

    struct DeviceInfo {
        var name: String
        var symbol: String
        var battery: Int?
    }

    // MARK: - Arranque (hilo propio con su run loop: las consultas HID++ esperan respuesta)

    func start() {
        let thread = Thread { [weak self] in self?.runThread() }
        thread.name = "Conectado.Logitech"
        thread.start()
        self.thread = thread
    }

    private func runThread() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: 0x046D,
            kIOHIDPrimaryUsagePageKey: 0xFF00,
            kIOHIDPrimaryUsageKey: 0x01,
        ] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            Unmanaged<LogitechMonitor>.fromOpaque(ctx!).takeUnretainedValue().deviceAdded(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, device in
            Unmanaged<LogitechMonitor>.fromOpaque(ctx!).takeUnretainedValue().deviceRemoved(device)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager

        // Sondeo periódico de batería en este mismo hilo.
        let timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + Self.pollInterval,
                                                    Self.pollInterval, 0, 0) { [weak self] _ in self?.pollBatteries() }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .defaultMode)
        CFRunLoopRun()
    }

    private var isStartup: Bool { Date().timeIntervalSince(launchDate) < 3 }

    private func emit(_ event: DeviceEvent) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(event) }
    }

    private func key(_ r: Receiver, _ idx: UInt8) -> String { "logi:\(r.id):\(idx)" }

    // MARK: - Receptor enchufado / desenchufado

    private func deviceAdded(_ device: IOHIDDevice) {
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? ""
        guard product.lowercased().contains("receiver") else { return }
        let id = (IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? Int) ?? Int(bitPattern: Unmanaged.passUnretained(device).toOpaque())
        let receiver = Receiver(device: device, id: id)
        receiver.monitor = self
        receivers[id] = receiver
        let silent = isStartup

        // Dejamos que el callback termine antes de hacer consultas que esperan respuesta.
        CFRunLoopPerformBlock(CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue) { [weak self] in
            self?.setUp(receiver, silent: silent)
        }
        CFRunLoopWakeUp(CFRunLoopGetCurrent())
    }

    private func setUp(_ r: Receiver, silent: Bool) {
        guard IOHIDDeviceOpen(r.device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            // Sin acceso al receptor: al menos avisamos de que se enchufó.
            if !silent { emitGenericReceiver(r, connected: true) }
            return
        }
        r.opened = true
        r.busy = true
        defer { r.busy = false; drainLinks(r) }
        let ctx = Unmanaged.passUnretained(r).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(r.device, r.buffer, 64, { ctx, _, _, _, _, report, length in
            let receiver = Unmanaged<Receiver>.fromOpaque(ctx!).takeUnretainedValue()
            receiver.monitor?.handleReport(receiver, Array(UnsafeBufferPointer(start: report, count: length)))
        }, ctx)
        IOHIDDeviceScheduleWithRunLoop(r.device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)

        // Si acabamos de enchufar el receptor, el ratón tarda un instante en enlazar.
        if !silent { pump(0.8) }

        var found = false
        for idx: UInt8 in 1...6 {
            guard let info = query(r, idx) else { continue }
            r.online[idx] = true
            r.info[idx] = info
            found = true
            publish(r, idx, info, online: true)
            if DebugList.enabled { DebugList.print("2,4 GHz", info.name, info.symbol, info.battery.map { Battery(main: $0) }) }
            reportBattery(r, idx, info)
            if !silent { emitDevice(r, idx, info, connected: true) }
        }
        if !found && !silent { emitGenericReceiver(r, connected: true) }
    }

    private func deviceRemoved(_ device: IOHIDDevice) {
        guard let (id, r) = receivers.first(where: { $0.value.device == device }) else { return }
        receivers.removeValue(forKey: id)
        let online = r.online.filter { $0.value }.keys.sorted()
        for idx in online { publish(r, idx, nil, online: false) }
        if online.isEmpty {
            emitGenericReceiver(r, connected: false)
        } else {
            for idx in online {
                if let info = r.info[idx] { emitDevice(r, idx, info, connected: false) }
            }
        }
    }

    // MARK: - Informes HID++

    private func handleReport(_ r: Receiver, _ bytes: [UInt8]) {
        guard bytes.count >= 7 else { return }
        let idx = bytes[1], sub = bytes[2]

        if let (wIdx, wFeature, wFunc) = r.waiting, idx == wIdx {
            if sub == wFeature && bytes[3] == wFunc {
                r.response = bytes
                return
            }
            // Error HID++ 1.0 (0x8F) o 2.0 (0xFF) para nuestra petición.
            if (sub == 0x8F || sub == 0xFF) && bytes[3] == wFeature && bytes[4] == wFunc {
                r.response = []
                return
            }
        }

        // 0x41: el dispositivo se ha conectado o desconectado del receptor.
        if sub == 0x41 {
            r.pendingLinks.append((idx, bytes[4] & 0x40 == 0))
            CFRunLoopPerformBlock(CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue) { [weak self] in
                self?.drainLinks(r)
            }
            CFRunLoopWakeUp(CFRunLoopGetCurrent())
        }
    }

    private func drainLinks(_ r: Receiver) {
        guard !r.busy, receivers[r.id] === r else { return }
        r.busy = true
        defer { r.busy = false }
        while !r.pendingLinks.isEmpty {
            let (idx, connected) = r.pendingLinks.removeFirst()
            linkChanged(r, idx, connected: connected)
        }
    }

    private func linkChanged(_ r: Receiver, _ idx: UInt8, connected: Bool) {
        guard r.online[idx] != connected else { return }
        r.online[idx] = connected
        if connected {
            pump(0.4) // el dispositivo necesita un momento antes de responder
            var info = query(r, idx) ?? r.info[idx]
            if info == nil { pump(0.8); info = query(r, idx) }
            guard let info else { return }
            r.info[idx] = info
            publish(r, idx, info, online: true)
            emitDevice(r, idx, info, connected: true)
            reportBattery(r, idx, info)
        } else if let info = r.info[idx] {
            publish(r, idx, nil, online: false)
            emitDevice(r, idx, info, connected: false)
        }
    }

    private func pollBatteries() {
        for r in receivers.values where !r.busy {
            r.busy = true
            for (idx, online) in r.online where online {
                guard var info = r.info[idx], let level = battery(r, idx) else { continue }
                info.battery = level
                r.info[idx] = info
                publish(r, idx, info, online: true)
                reportBattery(r, idx, info)
            }
            r.busy = false
            drainLinks(r)
        }
    }

    private func reportBattery(_ r: Receiver, _ idx: UInt8, _ info: DeviceInfo) {
        guard let level = info.battery else { return }
        let event = DeviceEvent(deviceKey: key(r, idx), name: info.name, symbol: info.symbol,
                                transport: .wireless, connected: true, battery: Battery(main: level))
        DispatchQueue.main.async { [weak self] in self?.onBatteryReading?(event) }
    }

    private func emitDevice(_ r: Receiver, _ idx: UInt8, _ info: DeviceInfo, connected: Bool) {
        var event = DeviceEvent(deviceKey: key(r, idx), name: info.name, symbol: info.symbol,
                                transport: .wireless, connected: connected)
        if connected, let b = info.battery { event.battery = Battery(main: b) }
        emit(event)
    }

    private func emitGenericReceiver(_ r: Receiver, connected: Bool) {
        emit(DeviceEvent(deviceKey: "logi:\(r.id):receiver", name: "Receptor Logitech",
                         symbol: Symbols.first(["antenna.radiowaves.left.and.right"]),
                         transport: .usb, connected: connected))
    }

    // MARK: - Consultas

    private func pump(_ seconds: Double) {
        CFRunLoopRunInMode(.defaultMode, seconds, false)
    }

    /// Envía un informe corto HID++ y espera la respuesta (o error / tiempo agotado).
    private func request(_ r: Receiver, _ idx: UInt8, _ feature: UInt8, _ function: UInt8,
                         _ p0: UInt8 = 0, _ p1: UInt8 = 0, _ p2: UInt8 = 0) -> [UInt8]? {
        guard r.opened else { return nil }
        let funcSw = (function << 4) | 0x0A
        var report: [UInt8] = [0x10, idx, feature, funcSw, p0, p1, p2]
        r.waiting = (idx, feature, funcSw)
        r.response = nil
        defer { r.waiting = nil }
        guard IOHIDDeviceSetReport(r.device, kIOHIDReportTypeOutput, 0x10, &report, report.count) == kIOReturnSuccess else {
            return nil
        }
        let deadline = Date().addingTimeInterval(0.5)
        while r.response == nil && Date() < deadline {
            CFRunLoopRunInMode(.defaultMode, 0.02, true)
        }
        guard let response = r.response, response.count >= 7 else { return nil }
        return response
    }

    /// Índice de una característica HID++ 2.0 (0 = no disponible).
    private func featureIndex(_ r: Receiver, _ idx: UInt8, _ feature: UInt16) -> UInt8? {
        guard let resp = request(r, idx, 0x00, 0, UInt8(feature >> 8), UInt8(feature & 0xFF)), resp[4] != 0 else { return nil }
        return resp[4]
    }

    private func query(_ r: Receiver, _ idx: UInt8) -> DeviceInfo? {
        guard let nameFeature = featureIndex(r, idx, 0x0005),
              let count = request(r, idx, nameFeature, 0) else { return nil }

        let length = Int(count[4])
        var bytes: [UInt8] = []
        while bytes.count < length {
            guard let part = request(r, idx, nameFeature, 1, UInt8(bytes.count)) else { break }
            let chunk = part[4...].prefix(length - bytes.count)
            if chunk.isEmpty { break }
            bytes += chunk
        }
        let raw = String(decoding: bytes.filter { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }

        let type = request(r, idx, nameFeature, 2).map { Int($0[4]) }
        let name = Naming.friendly(raw, vendor: "Logitech")
        let symbol = Symbols.fromName(name).map(Symbols.first) ?? Self.symbol(forType: type)
        return DeviceInfo(name: name, symbol: symbol, battery: battery(r, idx))
    }

    private func battery(_ r: Receiver, _ idx: UInt8) -> Int? {
        if let f = featureIndex(r, idx, 0x1004), let s = request(r, idx, f, 1), s[4] > 0 {
            return Int(s[4]) // Unified Battery: % de carga
        }
        if let f = featureIndex(r, idx, 0x1000), let s = request(r, idx, f, 0), s[4] > 0 {
            return Int(s[4]) // Battery Status: % de carga
        }
        if let f = featureIndex(r, idx, 0x1001), let s = request(r, idx, f, 0) {
            let millivolts = Int(s[4]) << 8 | Int(s[5]) // Battery Voltage
            return millivolts > 0 ? Self.percent(fromMillivolts: millivolts) : nil
        }
        return nil
    }

    /// Curva aproximada de una batería Li-ion (la misma idea que usa Solaar).
    private static func percent(fromMillivolts mv: Int) -> Int {
        let table: [(Int, Int)] = [(4186, 100), (4067, 90), (3989, 80), (3922, 70), (3859, 60), (3811, 50),
                                   (3778, 40), (3751, 30), (3717, 20), (3671, 10), (3646, 5), (3579, 2), (3500, 0)]
        if mv >= table[0].0 { return 100 }
        for i in 1..<table.count where mv >= table[i].0 {
            let (hiV, hiP) = table[i - 1], (loV, loP) = table[i]
            return loP + (mv - loV) * (hiP - loP) / (hiV - loV)
        }
        return 0
    }

    private static func symbol(forType type: Int?) -> String {
        switch type {
        case 0: return Symbols.first(["keyboard"])
        case 2: return Symbols.first(["numbers.rectangle", "keyboard"])
        case 3, 5: return Symbols.first(["computermouse"])
        case 4: return Symbols.first(["rectangle.and.hand.point.up.left.filled", "hand.point.up.left"])
        case 6: return Symbols.first(["av.remote", "appletvremote.gen4"])
        case 8: return Symbols.first(["headphones"])
        case 9: return Symbols.first(["web.camera", "camera"])
        case 10, 11, 12: return Symbols.first(["gamecontroller"])
        case 14: return Symbols.first(["hifispeaker"])
        case 15: return Symbols.first(["mic"])
        default: return Symbols.first(["dot.radiowaves.left.and.right"])
        }
    }
}
