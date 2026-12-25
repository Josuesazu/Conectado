import AppKit
import SwiftUI

// MARK: - Modelo

enum Transport: String {
    case usb = "USB"
    case bluetooth = "Bluetooth"
    case display = "Pantalla"
    case wireless = "2,4 GHz"
    case system = "Mac"
    case continuity = "Continuidad"

    var accent: Color {
        switch self {
        case .bluetooth: return Color(red: 0.04, green: 0.52, blue: 1.0)
        case .usb: return Color(red: 0.19, green: 0.82, blue: 0.55)
        case .display: return Color(red: 0.69, green: 0.42, blue: 1.0)
        case .wireless: return Color(red: 0.0, green: 0.8, blue: 0.9)
        case .system: return Color(red: 0.2, green: 0.85, blue: 0.45)
        case .continuity: return Color(red: 0.55, green: 0.78, blue: 1.0)
        }
    }

    var symbol: String {
        switch self {
        case .bluetooth: return Symbols.first(["wave.3.right", "antenna.radiowaves.left.and.right"])
        case .usb: return Symbols.first(["cable.connector", "cable.connector.horizontal"])
        case .display: return "display"
        case .wireless: return Symbols.first(["dot.radiowaves.right", "antenna.radiowaves.left.and.right"])
        case .system: return "wifi"
        case .continuity: return Symbols.first(["video.fill", "camera.fill"])
        }
    }
}

struct Battery: Equatable {
    var main: Int?
    var left: Int?
    var right: Int?
    var caseLevel: Int?

    var isEmpty: Bool { main == nil && left == nil && right == nil && caseLevel == nil }
}

struct DeviceEvent: Identifiable, Equatable {
    private(set) var id = UUID()
    /// Identificador estable del dispositivo (para agrupar eventos y actualizar batería).
    let deviceKey: String
    var name: String
    var symbol: String
    var transport: Transport
    var connected: Bool
    var battery = Battery()
    /// Si no es nil, la tarjeta es un aviso de batería baja con este porcentaje.
    var lowBattery: Int? = nil
    /// Detalle del aviso, p. ej. "Auricular izquierdo".
    var lowBatteryPart: String? = nil
    /// Texto de estado propio (p. ej. el resumen al desbloquear: "MiRed · Cargando").
    var customStatus: String? = nil
    var customStatusSymbol: String? = nil
    /// Pista de marca cuando el nombre no la lleva (p. ej. el fabricante de un monitor).
    var brandHint: String? = nil
    /// Icono de la línea de estado.
    var statusSymbol: String { customStatusSymbol ?? transport.symbol }

    /// Si no está vacío, es una tarjeta de lista con varios dispositivos.
    var members: [DeviceEvent] = []

    var isWarning: Bool { lowBattery != nil }
    var isGroup: Bool { !members.isEmpty }

    static func group(_ members: [DeviceEvent]) -> DeviceEvent {
        let first = members[0]
        var e = DeviceEvent(deviceKey: "group:\(UUID().uuidString)", name: "", symbol: first.symbol,
                            transport: first.transport, connected: first.connected)
        e.members = members
        e.refreshGroupTitle()
        return e
    }

    mutating func refreshGroupTitle() {
        name = "\(members.count) dispositivos \(connected ? "conectados" : "desconectados")"
    }

    /// Conserva la identidad de otra tarjeta (para convertirla en lista sin repetir su animación de entrada).
    mutating func reuseID(of other: DeviceEvent) { id = other.id }

    func contains(_ key: String, connected: Bool) -> Bool {
        if deviceKey == key { return self.connected == connected }
        return members.contains { $0.deviceKey == key && $0.connected == connected }
    }

    /// "USB · 2,4 GHz · Pantalla" (las conexiones distintas que hay en la lista).
    var groupTransports: String {
        var seen: [String] = []
        for m in members where !seen.contains(m.transport.rawValue) { seen.append(m.transport.rawValue) }
        return seen.joined(separator: " · ")
    }

    var statusText: String {
        if let level = lowBattery {
            let part = lowBatteryPart.map { "\($0) al " } ?? "Queda un "
            return "\(part)\(level) %"
        }
        if let customStatus { return customStatus }
        let state = connected ? "Conectado" : "Desconectado"
        return "\(state) · \(transport.rawValue)"
    }
}

// MARK: - Nombres legibles

enum Naming {
    /// Fabricantes de chips o nombres genéricos que no aportan nada al usuario.
    private static let genericVendors = ["generic", "usb device", "jieli", "via labs", "realtek", "genesys",
                                         "terminus", "silicon motion", "alcor", "fresco", "asmedia", "jmicron"]
    private static let genericProducts = ["usb composite device", "mass storage device", "usb device",
                                          "usb receiver", "composite device", "usb audio device", "usb2.0 device"]
    /// Palabras de marketing que quitamos si el nombre es demasiado largo.
    private static let filler: Set<String> = ["rgb", "mechanical", "gaming", "wireless", "optical", "usb", "edition"]

    static func isGeneric(_ product: String) -> Bool {
        genericProducts.contains(product.lowercased().trimmingCharacters(in: .whitespaces))
    }

    static func isGenericVendor(_ vendor: String) -> Bool {
        let v = vendor.lowercased()
        return v.isEmpty || genericVendors.contains { v.contains($0) }
    }

    /// "G513 RGB MECHANICAL GAMING KEYBOARD" + "Logitech" → "Logitech G513 Keyboard"
    static func friendly(_ product: String, vendor: String?) -> String {
        var words = product.split(separator: " ").map(String.init)

        // Palabras gritadas → Capitalizadas (respetando modelos como G513, RGB, MX…)
        words = words.map { w in
            let letters = w.filter(\.isLetter)
            let hasDigits = w.contains(where: \.isNumber)
            if letters.count > 3, !hasDigits, w == w.uppercased() { return w.capitalized }
            return w
        }

        if words.joined(separator: " ").count > 24 {
            let trimmed = words.filter { !filler.contains($0.lowercased()) }
            if !trimmed.isEmpty { words = trimmed }
        }

        var name = words.joined(separator: " ")
        var vendor = vendor
        if vendor == nil || isGenericVendor(vendor!), let brand = inferredBrand(for: name) { vendor = brand }
        if let vendor, !isGenericVendor(vendor) {
            let brand = vendor.replacingOccurrences(of: ", Inc.", with: "")
                .replacingOccurrences(of: " Inc.", with: "")
                .replacingOccurrences(of: " Corp.", with: "")
            let firstWord = brand.split(separator: " ").first.map(String.init) ?? brand
            if !name.lowercased().contains(firstWord.lowercased()) {
                name = "\(brand) \(name)"
            }
        }
        return name
    }

    /// Arregla nombres de audio: erratas del firmware y "Bluetooth" cuando va por el receptor USB.
    /// "G435 Bluetooth Gam ng Headset" → "G435 Gaming Headset"
    static func cleanAudioName(_ name: String) -> String {
        var n = name.replacingOccurrences(of: "Gam ng", with: "Gaming")
            .replacingOccurrences(of: "Bluetooth ", with: "")
            .replacingOccurrences(of: " Bluetooth", with: "")
        n = n.split(separator: " ").joined(separator: " ")
        return n
    }

    /// Modelos Logitech G que a veces llegan sin marca (p. ej. por un receptor con chip de terceros).
    static func inferredBrand(for name: String) -> String? {
        let pattern = #"^(G|PRO X?)\s?\d{3}"#
        guard name.range(of: pattern, options: .regularExpression) != nil else { return nil }
        let lower = name.lowercased()
        let words = ["gaming", "headset", "mouse", "keyboard", "lightspeed", "wireless"]
        return words.contains { lower.contains($0) } ? "Logitech" : nil
    }

    static func capacity(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal)
    }

    /// Nombre en español a partir del tipo, para dispositivos sin nombre útil.
    static func kindName(interfaces: [(Int, Int, Int)]) -> String {
        let classes = Set(interfaces.map { $0.0 })
        if interfaces.contains(where: { $0.0 == 3 && $0.2 == 1 }) { return "Teclado USB" }
        if interfaces.contains(where: { $0.0 == 3 && $0.2 == 2 }) { return "Ratón USB" }
        if classes.contains(8) { return "Unidad de almacenamiento" }
        if classes.contains(14) { return "Cámara USB" }
        if classes.contains(1) { return "Audio USB" }
        if classes.contains(7) { return "Impresora" }
        if classes.contains(6) { return "Cámara o teléfono" }
        return "Dispositivo USB"
    }
}

// MARK: - Ajustes

enum OverlayStyle: String {
    case card, island, banner, dock
}

enum Settings {
    private static let d = UserDefaults.standard

    static func registerDefaults() {
        d.register(defaults: ["style": OverlayStyle.card.rawValue, "showDisconnects": true, "sound": true, "lowBatteryAlerts": true])
    }

    static var style: OverlayStyle {
        get { OverlayStyle(rawValue: d.string(forKey: "style") ?? "") ?? .card }
        set { d.set(newValue.rawValue, forKey: "style") }
    }

    static var showDisconnects: Bool {
        get { d.bool(forKey: "showDisconnects") }
        set { d.set(newValue, forKey: "showDisconnects") }
    }

    static var lowBatteryAlerts: Bool {
        get { d.bool(forKey: "lowBatteryAlerts") }
        set { d.set(newValue, forKey: "lowBatteryAlerts") }
    }

    /// Resumen (batería y Wi‑Fi) al desbloquear el Mac.
    static var unlockSummary: Bool {
        get { d.object(forKey: "unlockSummary") as? Bool ?? true }
        set { d.set(newValue, forKey: "unlockSummary") }
    }

    /// Vista previa en directo al conectar una cámara.
    static var cameraPreview: Bool {
        get { d.object(forKey: "cameraPreview") as? Bool ?? true }
        set { d.set(newValue, forKey: "cameraPreview") }
    }

    static var sound: Bool {
        get { d.bool(forKey: "sound") }
        set { d.set(newValue, forKey: "sound") }
    }
}

// MARK: - Iconos (SF Symbols)

enum Symbols {
    /// Devuelve el primer símbolo que exista en esta versión de macOS.
    static func first(_ names: [String]) -> String {
        names.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "cable.connector"
    }

    /// Adivina el icono a partir del nombre del dispositivo.
    static func fromName(_ name: String) -> [String]? {
        let n = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { n.contains($0) } }

        if has("airpods max") { return ["airpods.max", "airpodsmax", "headphones"] }
        if has("airpods pro") { return ["airpods.pro", "airpodspro", "airpods", "earbuds"] }
        if has("airpods") { return ["airpods.gen4", "airpods.gen3", "airpods", "earbuds"] }
        if has("powerbeats") { return ["beats.powerbeatspro", "beats.earphones", "earbuds"] }
        if has("beats studio buds", "beats fit", "beats solo buds") { return ["beats.studiobuds", "beats.fitpro", "earbuds"] }
        if has("beats") { return ["beats.headphones", "headphones"] }
        if has("magic keyboard", "keyboard", "teclado", "keychron") { return ["keyboard"] }
        if has("magic mouse") { return ["magicmouse", "computermouse"] }
        if has("trackpad") { return ["rectangle.and.hand.point.up.left.filled", "hand.point.up.left"] }
        if has("mouse", "ratón", "raton", "mx master", "mx anywhere") { return ["computermouse"] }
        if has("pencil") { return ["applepencil.gen2", "applepencil"] }
        if has("ipad") { return ["ipad"] }
        if has("iphone") { return ["iphone"] }
        if has("ipod") { return ["ipod"] }
        if has("watch") { return ["applewatch"] }
        if has("homepod") { return ["homepod", "hifispeaker"] }
        if has("controller", "xbox", "dualsense", "dualshock", "gamepad", "joy-con", "8bitdo", "mando") { return ["gamecontroller"] }
        if has("speaker", "altavoz", "jbl", "soundlink", "sonos", "boom") { return ["hifispeaker", "speaker.wave.2"] }
        if has("buds", "wf-", "earbuds", "galaxy buds") { return ["earbuds", "headphones"] }
        if has("headphone", "headset", "auricular", "wh-", "qc", "bose", "sony", "jabra") { return ["headphones"] }
        if has("webcam", "camera", "cámara", "camara", "facetime", "brio", "c920") { return ["web.camera", "camera"] }
        if has("microphone", "micrófono", "mic", "yeti", "rode", "shure") { return ["mic"] }
        if has("printer", "impresora") { return ["printer"] }
        if has("display", "monitor", "pantalla") { return ["display"] }
        if has("ssd", "disk", "drive", "flash", "sandisk", "storage", "card reader", "lexar", "kingston", "t7") {
            return ["externaldrive.fill", "externaldrive"]
        }
        if has("pixel", "galaxy", "android", "phone") { return ["smartphone", "iphone"] }
        return nil
    }

    static func bluetooth(name: String, major: UInt32, minor: UInt32) -> String {
        if let byName = fromName(name) { return first(byName) }
        switch major {
        case 0x01: return first(["laptopcomputer"])
        case 0x02: return first(["iphone"])
        case 0x04:
            switch minor {
            case 0x04: return first(["mic"])
            case 0x05, 0x0A: return first(["hifispeaker", "speaker.wave.2"])
            case 0x08: return first(["car"])
            default: return first(["headphones"])
            }
        case 0x05:
            if minor & 0x0F == 0x01 || minor & 0x0F == 0x02 { return first(["gamecontroller"]) }
            switch minor & 0x30 {
            case 0x10, 0x30: return first(["keyboard"])
            case 0x20: return first(["computermouse"])
            default: return first(["dot.radiowaves.left.and.right"])
            }
        case 0x06: return first(["printer"])
        case 0x07: return first(["applewatch"])
        case 0x08: return first(["gamecontroller"])
        default: return first(["dot.radiowaves.left.and.right"])
        }
    }

    /// interfaces: (clase, subclase, protocolo) de las interfaces USB del dispositivo.
    static func usb(name: String, interfaces: [(Int, Int, Int)]) -> String {
        if let byName = fromName(name) { return first(byName) }
        let classes = Set(interfaces.map { $0.0 })
        if interfaces.contains(where: { $0.0 == 3 && $0.2 == 1 }) { return first(["keyboard"]) }
        if interfaces.contains(where: { $0.0 == 3 && $0.2 == 2 }) { return first(["computermouse"]) }
        if classes.contains(8) { return first(["externaldrive.fill", "externaldrive"]) }
        if classes.contains(14) { return first(["web.camera", "camera"]) }
        if classes.contains(1) { return first(["headphones"]) }
        if classes.contains(7) { return first(["printer"]) }
        if classes.contains(6) { return first(["camera"]) }
        if classes.contains(0xE0) { return first(["antenna.radiowaves.left.and.right"]) }
        if classes.contains(3) { return first(["gamecontroller"]) }
        return first(["cable.connector", "cable.connector.horizontal"])
    }
}
