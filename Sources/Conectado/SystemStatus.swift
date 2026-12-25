import AppKit
import CoreLocation
import CoreWLAN
import IOKit.ps

/// Resumen al desbloquear el Mac: batería y red Wi‑Fi.
final class SystemStatus: NSObject, CLLocationManagerDelegate {
    var onUnlock: (() -> Void)?
    private let location = CLLocationManager()

    func start() {
        // macOS solo da el nombre de la red Wi‑Fi a las apps con permiso de Ubicación.
        location.delegate = self
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"),
                                                            object: nil, queue: .main) { [weak self] _ in
            Trace.log("Mac desbloqueado")
            self?.onUnlock?()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Trace.log("Ubicación (para el nombre del Wi‑Fi): \(manager.authorizationStatus.rawValue)")
    }

    // MARK: Datos

    struct PowerInfo { var level: Int; var charging: Bool; var onAC: Bool; var minutesLeft: Int? }

    static func power() -> PowerInfo? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let list = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let minutes = d[kIOPSTimeToEmptyKey] as? Int
            return PowerInfo(level: Int((Double(cur) / Double(max) * 100).rounded()),
                             charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                             onAC: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                             minutesLeft: (minutes ?? -1) > 0 ? minutes : nil)
        }
        return nil
    }

    /// Nombre de la red Wi‑Fi: nil si no hay Wi‑Fi; "" si estamos conectados pero macOS no nos dice el nombre.
    static func wifiName() -> String? {
        guard let iface = CWWiFiClient.shared().interface(), iface.powerOn() else { return nil }
        if let ssid = iface.ssid(), !ssid.isEmpty { return ssid }
        return iface.wlanChannel() != nil ? "" : nil
    }

    static var macName: String {
        let model = (sysctlString("hw.model") ?? "").lowercased()
        if model.contains("macbookair") { return "MacBook Air" }
        if model.contains("macbookpro") { return "MacBook Pro" }
        if model.contains("macbook") { return "MacBook" }
        return Host.current().localizedName ?? "Mac"
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    /// La tarjeta del resumen.
    static func event() -> DeviceEvent {
        let model = (sysctlString("hw.model") ?? "").lowercased()
        let symbol = model.contains("book") ? "laptopcomputer" : Symbols.first(["desktopcomputer", "macmini"])
        var e = DeviceEvent(deviceKey: "mac:unlock", name: macName, symbol: symbol, transport: .system, connected: true)
        var parts: [String] = []
        switch wifiName() {
        case nil: parts.append("Sin Wi‑Fi")
        case ""?: parts.append("Wi‑Fi conectado")
        case let name?: parts.append(name)
        }
        if let p = power() {
            e.battery = Battery(main: p.level)
            if p.charging { parts.append("Cargando") }
            else if p.onAC { parts.append("Conectado a corriente") }
            else if let m = p.minutesLeft {
                let h = m / 60, rest = m % 60
                parts.append("quedan " + (h > 0 ? "\(h) h" + (rest > 0 ? " \(rest) min" : "") : "\(rest) min"))
            }
        }
        e.customStatus = parts.joined(separator: " · ")
        e.customStatusSymbol = wifiName() == nil ? "wifi.slash" : "wifi"
        return e
    }
}
