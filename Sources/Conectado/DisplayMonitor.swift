import AppKit

/// Detecta pantallas externas que se conectan o desconectan.
final class DisplayMonitor {
    var onEvent: ((DeviceEvent) -> Void)?
    /// Se llama en cuanto cambia el número de pantallas, antes de que macOS termine de reorganizarlas.
    var onReconfigureStart: ((TimeInterval) -> Void)?

    /// Tiempo que esperamos tras el último cambio para avisar de un monitor nuevo
    /// (macOS tarda unos segundos en reorganizar escritorios y ventanas).
    static let connectDelay: TimeInterval = 5

    private var known: [CGDirectDisplayID: String] = [:]
    private var onlineIDs: Set<CGDirectDisplayID> = []
    /// Marca de cada monitor (al desconectarse ya no se puede leer).
    private var brands: [CGDirectDisplayID: String] = [:]
    private var pendingRemove: DispatchWorkItem?
    private var pendingAdd: DispatchWorkItem?
    /// Hay un monitor nuevo esperando su tarjeta: cada cambio de pantalla alarga la pausa.
    private var awaitingAdd = false

    func start() {
        known = Self.externalScreens()
        onlineIDs = Self.onlineDisplays()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        }
    }

    /// Re-sincroniza sin avisar (por ejemplo, tras despertar el Mac).
    func resync() {
        awaitingAdd = false
        pendingAdd?.cancel()
        pendingRemove?.cancel()
        known = Self.externalScreens()
        onlineIDs = Self.onlineDisplays()
    }

    private func screensChanged() {
        // Este aviso también llega al mover el Dock o cambiar la resolución:
        // solo pausamos las tarjetas si de verdad ha cambiado el número de pantallas.
        let online = Self.onlineDisplays()
        if online != onlineIDs {
            if !online.subtracting(onlineIDs).isEmpty { awaitingAdd = true }
            onlineIDs = online
        }
        // Mientras llega un monitor, macOS manda varios avisos seguidos: la pausa dura hasta 5 s después del último.
        if awaitingAdd { onReconfigureStart?(Self.connectDelay + 0.3) }

        // Desconexiones: rápido (1 s, para agrupar avisos repetidos).
        pendingRemove?.cancel()
        let remove = DispatchWorkItem { [weak self] in self?.diffRemoved() }
        pendingRemove = remove
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: remove)

        // Conexiones: 5 s después del ÚLTIMO cambio, cuando el sistema ya ha terminado.
        pendingAdd?.cancel()
        let add = DispatchWorkItem { [weak self] in self?.diffAdded() }
        pendingAdd = add
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.connectDelay, execute: add)
    }

    private func diffRemoved() {
        let now = Self.externalScreens()
        for (id, name) in known where now[id] == nil {
            var event = DeviceEvent(deviceKey: "display:\(id)", name: name, symbol: Self.symbol(for: name),
                                    transport: .display, connected: false)
            event.brandHint = brands[id]
            onEvent?(event)
            known[id] = nil
        }
    }

    private func diffAdded() {
        awaitingAdd = false
        let now = Self.externalScreens()
        for (id, name) in now where known[id] == nil {
            var event = DeviceEvent(deviceKey: "display:\(id)", name: name, symbol: Self.symbol(for: name),
                                    transport: .display, connected: true)
            event.brandHint = Brand.fromDisplayVendor(CGDisplayVendorNumber(id)) ?? Self.nameBrands[id]
            brands[id] = event.brandHint
            onEvent?(event)
        }
        known = now
    }

    private static func symbol(for name: String) -> String {
        let n = name.lowercased()
        if n.contains("ipad") || n.contains("sidecar") { return Symbols.first(["ipad.landscape", "ipad"]) }
        if n.contains("tv") { return Symbols.first(["tv", "display"]) }
        return "display"
    }

    private static func onlineDisplays() -> Set<CGDirectDisplayID> {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Set(ids.prefix(Int(count)))
    }

    private static func externalScreens() -> [CGDirectDisplayID: String] {
        var result: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let id = CGDirectDisplayID(number.uint32Value)
            if CGDisplayIsBuiltin(id) != 0 { continue }
            result[id] = friendlyName(id: id, raw: screen.localizedName)
        }
        return result
    }

    /// Marca que venía en el nombre original (p. ej. "DELL U2720Q"), por si el fabricante no la indica.
    private static var nameBrands: [CGDirectDisplayID: String] = [:]

    /// "VG27AQL3A" → "Monitor 27″". Solo en la app: el nombre en macOS no cambia.
    /// Los nombres que ya se entienden ("Studio Display", "LG UltraFine") se dejan tal cual.
    static func friendlyName(id: CGDirectDisplayID, raw: String) -> String {
        nameBrands[id] = Brand.detect(name: raw, hint: nil)?.brand.name
        // Todo en mayúsculas y con un código de modelo (letras y números juntos, 5 o más: "VG27AQL3A", "U2720Q").
        let looksLikeModelCode = raw.range(of: #"^[A-Z0-9 \-]+$"#, options: .regularExpression) != nil
            && raw.range(of: #"\b(?=[A-Z0-9-]*\d)(?=[A-Z0-9-]*[A-Z])[A-Z0-9-]{5,}\b"#, options: .regularExpression) != nil
        guard looksLikeModelCode else { return raw }
        guard let inches = diagonalInches(id: id, model: raw) else { return "Monitor" }
        return "Monitor \(inches)\u{2033}"
    }

    /// Pulgadas a partir del tamaño físico que indica la pantalla; si no lo indica, del modelo ("VG27…" → 27).
    private static func diagonalInches(id: CGDirectDisplayID, model: String) -> Int? {
        let mm = CGDisplayScreenSize(id)
        if mm.width > 0, mm.height > 0 {
            let inches = Int((sqrt(mm.width * mm.width + mm.height * mm.height) / 25.4).rounded())
            if (13...65).contains(inches) { return inches }
        }
        if let r = model.range(of: #"(1[5-9]|[2-4]\d)"#, options: .regularExpression) { return Int(model[r]) }
        return nil
    }
}
