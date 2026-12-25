import Foundation

/// Decide cuándo avisar de batería baja: una vez al bajar del 10 % y otra al bajar del 5 %.
/// No repite el aviso hasta que el dispositivo se carga por encima del 15 %.
final class BatteryWatcher {
    var onLowBattery: ((DeviceEvent) -> Void)?

    static let thresholds = [10, 5]
    static let resetAbove = 15

    /// Último umbral avisado por componente (p. ej. "bt:aa-bb…|left" → 10).
    private var alerted: [String: Int] = [:]

    /// Recibe una lectura de batería. Devuelve el aviso emitido (si lo hay), útil para pruebas.
    @discardableResult
    func report(_ device: DeviceEvent) -> DeviceEvent? {
        let b = device.battery
        // El estuche de los AirPods no avisa: suele estar bajo sin que importe.
        let parts: [(id: String, level: Int?, label: String?)] = [
            ("main", b.main, nil),
            ("left", b.left, "Auricular izquierdo"),
            ("right", b.right, "Auricular derecho"),
        ]

        var worst: (level: Int, label: String?)?
        for part in parts {
            guard let level = part.level else { continue }
            let id = device.deviceKey + "|" + part.id

            if level >= Self.resetAbove {
                alerted[id] = nil // se ha cargado: vuelve a avisar la próxima vez
                continue
            }
            guard let crossed = Self.thresholds.filter({ level <= $0 }).min() else { continue }
            if let previous = alerted[id], previous <= crossed { continue } // ya avisado
            alerted[id] = crossed
            if worst == nil || level < worst!.level { worst = (level, part.label) }
        }

        guard let worst, Settings.lowBatteryAlerts else { return nil }
        // Si los dos auriculares están bajos, lo decimos así.
        let bothBuds = [b.left, b.right].compactMap { $0 }.filter { $0 <= Self.thresholds[0] }.count == 2
        var warning = device
        warning.lowBattery = bothBuds ? min(b.left!, b.right!) : worst.level
        warning.lowBatteryPart = bothBuds ? "Auriculares" : worst.label
        warning.connected = true
        onLowBattery?(warning)
        return warning
    }

    /// Olvida un dispositivo desconectado (al volver se comprobará de nuevo).
    func forget(deviceKey: String) {
        alerted = alerted.filter { !$0.key.hasPrefix(deviceKey + "|") }
    }
}
