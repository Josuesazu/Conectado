import SwiftUI

// MARK: - Notificación: forma de aviso de macOS con nuestro estilo (anillo, insignia, brillo, baterías)

struct BannerView: View {
    /// Márgenes de la ventana alrededor de la notificación, para que quepa la sombra.
    static let windowInset = NSEdgeInsets(top: 8, left: 44, bottom: 50, right: 44)
    let event: DeviceEvent
    let shown: Bool
    @ObservedObject var anim: AnimState
    /// No molestar: más sobria (sin brillos, sin sacudidas, colores apagados).
    var sober = false

    static let width: CGFloat = 360
    static let corner: CGFloat = 22
    static let maxRows = 4
    private static let tile: CGFloat = 42

    private var accent: Color {
        if sober { return event.isWarning ? warningRed.opacity(0.75) : Color(white: 0.6) }
        if event.isWarning { return warningRed }
        if !event.connected { return Color(white: 0.55) }
        return (event.members.first?.transport ?? event.transport).accent
    }

    /// Hasta dónde se dibuja el borde del icono: en un aviso, el porcentaje de batería que queda.
    private var ringTarget: CGFloat {
        guard let level = event.lowBattery else { return event.connected ? 1 : 0 }
        return max(0.04, CGFloat(level) / 100)
    }

    private var visibleMembers: [DeviceEvent] { Array(event.members.prefix(Self.maxRows)) }

    var body: some View {
        ZStack(alignment: .top) {
            // Varios a la vez: notificaciones apiladas detrás, como un grupo del Centro de notificaciones.
            if event.isGroup {
                stackedLayer(inset: 22, offset: 14, opacity: 0.45)
                stackedLayer(inset: 11, offset: 7, opacity: 0.7)
            }
            card
        }
        .padding(.bottom, event.isGroup ? 14 : 0)
        // Entra deslizándose desde la derecha, como las notificaciones del sistema.
        .offset(x: shown ? 0 : Self.width + 40)
        .opacity(shown ? 1 : 0)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: event.battery)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: event.members)
        .onAppear(perform: animateIn)
        .onChange(of: event.battery) { _, _ in fillBattery() }
        .onChange(of: event.members.count) { _, _ in revealRows(startDelay: 0.05) }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 11) {
                iconTile
                texts
            }

            // AirPods: una batería por pieza.
            if !event.isGroup, event.battery.left != nil {
                HStack(spacing: 14) {
                    if let l = event.battery.left { MiniBattery(level: l, label: "IZQ") }
                    if let r = event.battery.right { MiniBattery(level: r, label: "DER") }
                    if let c = event.battery.caseLevel { MiniBattery(level: c, label: "ESTUCHE") }
                }
                .fixedSize()
                .padding(.leading, Self.tile + 11)
                .padding(.top, 8)
                .opacity(anim.batteryFill)
                .transition(.opacity)
            }

            // Varios a la vez: la lista compacta.
            if event.isGroup {
                VStack(spacing: 4) {
                    ForEach(Array(visibleMembers.enumerated()), id: \.element.deviceKey) { i, member in
                        MiniRow(member: member)
                            .opacity(anim.rowsIn > i ? 1 : 0)
                            .offset(x: anim.rowsIn > i ? 0 : 20)
                    }
                    if event.members.count > visibleMembers.count {
                        Text("y \(event.members.count - visibleMembers.count) más")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 4)
                            .opacity(anim.rowsIn >= visibleMembers.count ? 1 : 0)
                    }
                }
                .padding(.top, 10)
            }
        }
        .padding(12)
        .frame(width: Self.width, alignment: .leading)
        .background(background)
        .overlay(
            RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
                .strokeBorder(event.isWarning ? warningRed.opacity(sober ? 0.35 : 0.6) : Color.white.opacity(0.14),
                              lineWidth: event.isWarning ? 1.2 : 0.8)
        )
        .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
    }

    // MARK: Icono: forma de icono de app, con nuestro borde animado e insignia

    private var iconTile: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(colors: [accent.opacity(0.45), accent.opacity(0.18)],
                                      startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1.5)
            // El "anillo" de la tarjeta, recorriendo el borde del icono.
            shape.trim(from: 0, to: anim.ring)
                .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .shadow(color: accent.opacity(sober ? 0 : 0.9), radius: 4)
                .padding(0.75)

            Image(systemName: event.isGroup ? (event.members.first?.symbol ?? event.symbol) : event.symbol)
                .font(.system(size: 19))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .symbolEffect(.bounce, value: sober ? false : anim.badge)
                .rotationEffect(.degrees(anim.wiggle))
                .scaleEffect(anim.iconIn ? 1 : 0.3)
                .rotation3DEffect(.degrees(anim.iconIn ? 0 : -120), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                .opacity(anim.iconIn ? (event.connected ? 1 : 0.6) : 0)
        }
        .frame(width: Self.tile, height: Self.tile)
        .background(
            // Brillo del color de la conexión.
            Circle()
                .fill(RadialGradient(colors: [accent.opacity(0.7), accent.opacity(0)], center: .center,
                                     startRadius: 0, endRadius: 36))
                .frame(width: 72, height: 72)
                .scaleEffect(anim.glow ? 1.1 : 0.85)
                .opacity(sober ? 0 : (anim.iconIn ? (anim.glow ? 0.85 : 0.5) : 0))
                .blur(radius: 4)
        )
        .overlay(alignment: .bottomTrailing) {
            badge
                .scaleEffect(anim.badge ? 1 : 0.01)
                .offset(x: 5, y: 5)
        }
    }

    @ViewBuilder private var badge: some View {
        if event.isGroup {
            Text("\(event.members.count)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(minWidth: 17, minHeight: 17)
                .background(Circle().fill(Color.red))
                .contentTransition(.numericText())
        } else {
            Image(systemName: event.isWarning ? "exclamationmark.circle.fill"
                                              : (event.connected ? "checkmark.circle.fill" : "minus.circle.fill"))
                .font(.system(size: 15, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, event.isWarning ? warningRed : (event.connected ? Color.green : Color.orange))
                .background(Circle().fill(Color.black.opacity(0.6)).padding(2))
        }
    }

    // MARK: Textos (como una notificación: título, "ahora" y detalle)

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !event.isWarning, let brand = event.brand { BrandTag(brand: brand, size: 9).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 } }
                Text(event.isWarning ? "Batería baja" : event.displayName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(event.isWarning ? Color(red: 1, green: 0.8, blue: 0.78) : .white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text("ahora")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }
            if event.isWarning {
                HStack(spacing: 6) {
                    if let brand = event.brand { BrandTag(brand: brand, size: 9) }
                    Text(event.displayName)
                }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            HStack(spacing: 5) {
                if event.isWarning {
                    Image(systemName: batterySymbol)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(warningRed, .white.opacity(0.8))
                    Text(warningText)
                } else {
                    Image(systemName: statusSymbol)
                        .font(.system(size: 10))
                    Text(statusText)
                    if !event.isGroup, event.battery.left == nil, let m = event.battery.main {
                        MiniBattery(level: m, label: nil)
                            .fixedSize()
                            .padding(.leading, 4)
                            .opacity(anim.batteryFill)
                    }
                }
            }
            .font(.system(size: 12.5))
            .foregroundStyle(event.isWarning ? Color(red: 1, green: 0.78, blue: 0.76) : .white.opacity(0.62))
            .lineLimit(1)
        }
        .padding(.top, 1)
        .opacity(anim.textIn ? 1 : 0)
        .offset(x: anim.textIn ? 0 : 8)
    }

    private var statusText: String {
        if event.isGroup { return event.groupTransports }
        if let custom = event.customStatus { return custom }
        if event.transport == .display { return event.connected ? "Pantalla conectada" : "Pantalla desconectada" }
        return event.connected ? "Conectado por \(event.transport.rawValue)" : "Desconectado"
    }

    private var warningText: String {
        let level = event.lowBattery ?? 0
        let part = event.lowBatteryPart.map { "\($0) al \(level)\u{00A0}%" } ?? "Queda un \(level)\u{00A0}%"
        return part + " · conéctalo"
    }

    private var statusSymbol: String {
        event.isGroup ? Symbols.first(["square.stack.3d.up.fill", "square.stack.fill"]) : event.statusSymbol
    }

    private var batterySymbol: String {
        Symbols.first((event.lowBattery ?? 100) <= 5 ? ["battery.0percent", "battery.0"] : ["battery.25percent", "battery.25"])
    }

    // MARK: Fondo

    private func glass(_ corner: CGFloat) -> some View {
        Group {
            if Snapshot.active {
                RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Color(white: 0.15).opacity(0.88))
            } else {
                VisualEffectBackground(cornerRadius: corner)
            }
        }
    }

    @ViewBuilder private var background: some View {
        ZStack {
            glass(Self.corner)
            if sober {
                if event.isWarning {
                    LinearGradient(colors: [warningRed.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
                        .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
                }
            } else if event.isWarning {
                LinearGradient(colors: [Color(red: 0.78, green: 0.06, blue: 0.08).opacity(0.7),
                                        Color(red: 0.45, green: 0.03, blue: 0.05).opacity(0.3),
                                        Color(red: 0.3, green: 0.02, blue: 0.03).opacity(0.1)],
                               startPoint: .leading, endPoint: .trailing)
                    .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
            } else {
                // Brillo de color sutil detrás del icono, como en la tarjeta.
                RadialGradient(colors: [accent.opacity(0.24), .clear], center: UnitPoint(x: 0.08, y: 0.2),
                               startRadius: 4, endRadius: 200)
                    .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
            }
        }
    }

    private func stackedLayer(inset: CGFloat, offset: CGFloat, opacity: Double) -> some View {
        glass(Self.corner - 2)
            .overlay(RoundedRectangle(cornerRadius: Self.corner - 2, style: .continuous)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.8))
            .frame(width: Self.width - inset * 2, height: 40)
            .opacity(opacity)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .offset(y: offset)
            .opacity(anim.rowsIn > 0 ? 1 : 0)
    }

    // MARK: Animación (la secuencia de la tarjeta, más corta)

    private func animateIn() {
        if !event.connected { anim.ring = 1 }
        withAnimation(.spring(response: 0.65, dampingFraction: 0.6).delay(0.15)) { anim.iconIn = true }
        withAnimation(.easeInOut(duration: 0.85).delay(0.22)) { anim.ring = ringTarget }
        withAnimation(.easeOut(duration: 0.3).delay(0.25)) { anim.textIn = true }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.5).delay(0.8)) { anim.badge = true }
        if !sober {
            withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true).delay(0.4)) { anim.glow = true }
        }
        if !event.battery.isEmpty { fillBattery() }
        if event.isWarning, !sober { shake() }
        if event.isGroup { revealRows(startDelay: 0.2) }
    }

    private func shake() {
        let angles: [Double] = [14, -12, 10, -8, 5, 0]
        for round in 0..<2 {
            for (i, angle) in angles.enumerated() {
                let delay = 0.85 + Double(round) * 1.4 + Double(i) * 0.07
                withAnimation(.easeInOut(duration: 0.07).delay(delay)) { anim.wiggle = angle }
            }
        }
    }

    private func fillBattery() {
        withAnimation(.easeOut(duration: 0.5).delay(0.35)) { anim.batteryFill = 1 }
    }

    private func revealRows(startDelay: Double) {
        let rows = visibleMembers.count
        let firstRow = anim.rowsIn
        for i in firstRow..<max(firstRow, rows) {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8).delay(startDelay + 0.2 + Double(i - firstRow) * 0.09)) {
                anim.rowsIn = i + 1
            }
        }
    }
}

/// Fila de la lista dentro de la notificación.
struct MiniRow: View {
    let member: DeviceEvent

    private var accent: Color { member.connected ? member.transport.accent : Color(white: 0.55) }

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accent.opacity(0.28))
                Image(systemName: member.symbol)
                    .font(.system(size: 11))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
            }
            .frame(width: 24, height: 24)

            if let brand = member.brand { BrandTag(brand: brand, size: 8) }
            Text(member.displayName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if let m = member.battery.main ?? member.battery.left.map({ min($0, member.battery.right ?? $0) }) {
                MiniBattery(level: m, label: nil).fixedSize()
            } else {
                Image(systemName: member.connected ? "checkmark.circle.fill" : "minus.circle.fill")
                    .font(.system(size: 14))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, member.connected ? Color.green : Color.orange)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}
