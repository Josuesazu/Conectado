import SwiftUI

/// Marca del dispositivo, para la etiqueta de color junto al nombre (sin logos: solo el nombre en su color).
struct Brand: Equatable {
    let name: String
    let color: Color

    private struct Entry {
        let name: String
        let color: Color
        /// Palabras que la delatan en el nombre del dispositivo.
        let keys: [String]
        /// Si el nombre empieza por alguna de estas, se quita del nombre (ya sale en la etiqueta).
        var prefixes: [String] = []
    }

    private static func c(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    private static let entries: [Entry] = [
        Entry(name: "Logitech", color: c(0x00B8FC), keys: ["logitech", "logi ", "lightspeed", "mx master", "mx keys", "mx anywhere"], prefixes: ["Logitech", "Logi"]),
        Entry(name: "Apple", color: c(0xE8E8ED), keys: ["airpods", "magic mouse", "magic keyboard", "magic trackpad", "apple", "iphone", "ipad", "homepod", "studio display", "pro display"], prefixes: ["Apple"]),
        Entry(name: "Beats", color: c(0xE2231A), keys: ["beats", "powerbeats"], prefixes: ["Beats"]),
        Entry(name: "Sony", color: c(0xF2F2F2), keys: ["sony", "wh-1000", "wf-1000", "dualsense", "dualshock", "linkbuds"], prefixes: ["Sony"]),
        Entry(name: "Bose", color: c(0xF2F2F2), keys: ["bose", "quietcomfort", "soundlink"], prefixes: ["Bose"]),
        Entry(name: "JBL", color: c(0xFF6A00), keys: ["jbl"], prefixes: ["JBL"]),
        Entry(name: "Samsung", color: c(0x5B8CFF), keys: ["samsung", "galaxy buds", "portable ssd t"], prefixes: ["Samsung"]),
        Entry(name: "Microsoft", color: c(0x00A4EF), keys: ["microsoft", "xbox", "surface"], prefixes: ["Microsoft"]),
        Entry(name: "Razer", color: c(0x44D62C), keys: ["razer"], prefixes: ["Razer"]),
        Entry(name: "Corsair", color: c(0xECE81A), keys: ["corsair"], prefixes: ["Corsair"]),
        Entry(name: "SteelSeries", color: c(0xFF5200), keys: ["steelseries", "arctis"], prefixes: ["SteelSeries"]),
        Entry(name: "HyperX", color: c(0xE31837), keys: ["hyperx"], prefixes: ["HyperX"]),
        Entry(name: "Keychron", color: c(0xF2F2F2), keys: ["keychron"], prefixes: ["Keychron"]),
        Entry(name: "Jabra", color: c(0xFFD200), keys: ["jabra"], prefixes: ["Jabra"]),
        Entry(name: "Sennheiser", color: c(0x8FD3FF), keys: ["sennheiser", "momentum"], prefixes: ["Sennheiser"]),
        Entry(name: "Anker", color: c(0x00A7E1), keys: ["anker", "soundcore"], prefixes: ["Anker"]),
        Entry(name: "Nintendo", color: c(0xE60012), keys: ["nintendo", "joy-con", "pro controller"], prefixes: ["Nintendo"]),
        Entry(name: "8BitDo", color: c(0xF2F2F2), keys: ["8bitdo"], prefixes: ["8BitDo"]),
        Entry(name: "SanDisk", color: c(0xE21836), keys: ["sandisk"], prefixes: ["SanDisk"]),
        Entry(name: "Kingston", color: c(0xE2231A), keys: ["kingston"], prefixes: ["Kingston"]),
        Entry(name: "Lexar", color: c(0x5AB0FF), keys: ["lexar"], prefixes: ["Lexar"]),
        Entry(name: "Elgato", color: c(0x3D8BFF), keys: ["elgato", "stream deck"], prefixes: ["Elgato"]),
        Entry(name: "Shure", color: c(0xF2F2F2), keys: ["shure"], prefixes: ["Shure"]),
        Entry(name: "RØDE", color: c(0xF2F2F2), keys: ["rode ", "røde"], prefixes: ["RODE", "Rode", "RØDE"]),
        Entry(name: "ASUS", color: c(0x2E8BFF), keys: ["asus", "rog "], prefixes: ["ASUS", "Asus"]),
        Entry(name: "LG", color: c(0xE6007E), keys: ["lg ", "ultrafine", "ultragear"], prefixes: ["LG"]),
        Entry(name: "Dell", color: c(0x29A9E1), keys: ["dell"], prefixes: ["Dell", "DELL"]),
        Entry(name: "HP", color: c(0x0096D6), keys: ["hp ", "hewlett"], prefixes: ["HP"]),
        Entry(name: "BenQ", color: c(0x8E7CFF), keys: ["benq"], prefixes: ["BenQ"]),
        Entry(name: "Canon", color: c(0xE60012), keys: ["canon"], prefixes: ["Canon"]),
        Entry(name: "Epson", color: c(0x4D7FE0), keys: ["epson"], prefixes: ["Epson", "EPSON"]),
        Entry(name: "Brother", color: c(0x3F6FD8), keys: ["brother"], prefixes: ["Brother"]),
    ]

    /// Monitores: el fabricante viene en el EDID (código de 3 letras convertido a número).
    static func fromDisplayVendor(_ vendor: UInt32) -> String? {
        switch vendor {
        case 0x06B3: return "ASUS"
        case 0x1E6D: return "LG"
        case 0x10AC: return "Dell"
        case 0x4C2D: return "Samsung"
        case 0x09D1: return "BenQ"
        case 0x0610: return "Apple"
        case 0x22F0, 0x22F1: return "HP"
        default: return nil
        }
    }

    /// Detecta la marca por el nombre (o por una pista, p. ej. el fabricante del monitor).
    static func detect(name: String, hint: String?) -> (brand: Brand, shortName: String)? {
        let lower = " " + name.lowercased() + " "
        let entry = hint.flatMap { h in entries.first { $0.name.lowercased() == h.lowercased() } }
            ?? entries.first { e in e.keys.contains { lower.contains($0.hasSuffix(" ") ? " " + $0 : $0) } }
        guard let entry else { return nil }

        var short = name
        for p in entry.prefixes where short.hasPrefix(p + " ") {
            short = String(short.dropFirst(p.count + 1))
            break
        }
        return (Brand(name: entry.name, color: entry.color), short)
    }
}

/// La etiqueta: el nombre de la marca en su color, dentro de una cápsula.
struct BrandTag: View {
    let brand: Brand
    var size: CGFloat = 10

    var body: some View {
        Text(brand.name.uppercased())
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .tracking(size * 0.08)
            .foregroundStyle(brand.color)
            .padding(.horizontal, size * 0.7)
            .padding(.vertical, size * 0.25)
            .background(Capsule().fill(brand.color.opacity(0.16)))
            .overlay(Capsule().strokeBorder(brand.color.opacity(0.35), lineWidth: 0.8))
            .fixedSize()
    }
}

extension DeviceEvent {
    /// Marca detectada (nil en listas y avisos de grupo).
    var brandInfo: (brand: Brand, shortName: String)? {
        guard !isGroup, transport != .system else { return nil }
        return Brand.detect(name: name, hint: brandHint)
    }
    var brand: Brand? { brandInfo?.brand }
    /// Nombre sin la marca delante (ya sale en la etiqueta).
    var displayName: String { brandInfo?.shortName ?? name }
}
