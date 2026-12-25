import AppKit

/// Sonido propio para los avisos de batería baja: tres notas descendentes con un timbre suave
/// (se genera al vuelo, no es ningún sonido del sistema).
enum AlertSound {
    private static var cache: [Bool: NSSound] = [:]
    private static var playing: NSSound?

    static func play(critical: Bool) {
        if cache[critical] == nil, let data = makeWAV(critical: critical) {
            cache[critical] = NSSound(data: data)
        }
        guard let sound = cache[critical] else { return }
        sound.stop()
        sound.volume = 0.7
        sound.play()
        playing = sound
    }

    /// Mi5 – Do5 – La4 (al 10 %); al 5 % se repite más agudo y urgente.
    private static func makeWAV(critical: Bool) -> Data? {
        let rate = 44_100.0
        var notes: [(freq: Double, length: Double)] = [(659.25, 0.16), (523.25, 0.16), (440.0, 0.42)]
        if critical {
            notes = [(880.0, 0.12), (698.46, 0.12), (587.33, 0.22), (0, 0.12),
                     (880.0, 0.12), (698.46, 0.12), (587.33, 0.45)]
        }

        var samples: [Int16] = []
        for note in notes {
            let count = Int(note.length * rate)
            for i in 0..<count {
                guard note.freq > 0 else { samples.append(0); continue }
                let t = Double(i) / rate
                // Ataque corto y caída exponencial, con armónicos para que suene a campanita.
                let envelope = min(1, t / 0.008) * exp(-t * (note.length > 0.3 ? 4.5 : 9))
                let wave = sin(2 * .pi * note.freq * t)
                    + 0.35 * sin(2 * .pi * note.freq * 2 * t)
                    + 0.12 * sin(2 * .pi * note.freq * 3 * t)
                samples.append(Int16(max(-1, min(1, wave / 1.47 * envelope * 0.8)) * Double(Int16.max)))
            }
        }

        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36) + byteCount)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate) * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(byteCount)
        for sample in samples { append(sample) }
        return data
    }
}
