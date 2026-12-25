import AVFoundation

/// Batería del iPhone cuando se usa como Cámara de Continuidad.
///
/// macOS guarda el nivel en el propio dispositivo de cámara (propiedades internas `batteryLevel` y
/// `batteryState` de AVFoundation). Solo llega mientras el iPhone se usa como cámara.
final class iPhoneCameraMonitor {
    /// Cada lectura, para los avisos de batería baja.
    var onBatteryReading: ((DeviceEvent) -> Void)?

    static let pollInterval: TimeInterval = 5

    private struct Reading: Equatable { var level: Int; var state: Int }
    private var last: [String: Reading] = [:]
    private var timer: Timer?

    func start() {
        // Se lee lo que haya ahora sin enseñar tarjeta (puede ser un valor viejo).
        for d in Self.cameras() {
            let r = Self.reading(d)
            if let r { last[d.uniqueID] = r }
            Trace.log("iPhone (cámara) al arrancar: \(d.localizedName) · \(r.map { "\($0.level) % · estado \($0.state)" } ?? "sin dato")")
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in self?.poll() }
    }

    private func poll() {
        for d in Self.cameras() {
            guard let r = Self.reading(d) else { continue }
            let previous = last[d.uniqueID]
            guard r != previous else { continue }
            last[d.uniqueID] = r
            let event = Self.event(for: d, reading: r)
            Trace.log("iPhone (cámara): \(r.level) % · estado \(r.state)")
            onBatteryReading?(event)
        }
    }

    /// Batería actual del iPhone de esa cámara (para la vista previa): nivel y si está cargando.
    static func battery(forCamera uid: String) -> (level: Int, charging: Bool)? {
        guard let d = cameras().first(where: { $0.uniqueID == uid }), let r = reading(d) else { return nil }
        return (r.level, r.state == 2)
    }

    private static func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.continuityCamera, .external], mediaType: .video, position: .unspecified)
            .devices.filter { $0.modelID.lowercased().hasPrefix("iphone") || $0.deviceType == .continuityCamera }
    }

    /// nil si macOS aún no sabe la batería (estado 0 = desconocido).
    private static func reading(_ d: AVCaptureDevice) -> Reading? {
        guard d.responds(to: NSSelectorFromString("batteryLevel")), d.responds(to: NSSelectorFromString("batteryState")),
              let level = (d.value(forKey: "batteryLevel") as? NSNumber)?.doubleValue,
              let state = (d.value(forKey: "batteryState") as? NSNumber)?.intValue,
              state != 0, level >= 0 else { return nil }
        return Reading(level: Int((level * 100).rounded()), state: state)
    }

    private static func event(for d: AVCaptureDevice, reading r: Reading) -> DeviceEvent {
        var name = d.localizedName
        for prefix in ["Cámara de ", "Camera of ", "Cámara del "] where name.hasPrefix(prefix) {
            name = String(name.dropFirst(prefix.count))
        }
        var e = DeviceEvent(deviceKey: "iphone-cam:\(d.uniqueID)", name: name, symbol: "iphone",
                            transport: .continuity, connected: true, battery: Battery(main: r.level))
        // Estados de batería de iOS: 1 sin cargar, 2 cargando, 3 llena.
        switch r.state {
        case 2: e.customStatus = "Cámara de Continuidad · cargando"
        case 3: e.customStatus = "Cámara de Continuidad · carga completa"
        default: e.customStatus = "Cámara de Continuidad"
        }
        return e
    }
}
