import AppKit
import SwiftUI

/// Estado de animación (evitamos @State: las Command Line Tools no traen el plugin de macros de SwiftUI).
final class AnimState: ObservableObject {
    @Published var iconIn = false
    @Published var ring: CGFloat = 0
    @Published var badge = false
    @Published var glow = false
    @Published var textIn = false
    @Published var bounce = false
    @Published var batteryFill: CGFloat = 0
    @Published var wiggle: Double = 0
    /// Lista: cuántos iconos de la pila y cuántas filas se ven ya.
    @Published var stackIn = 0
    @Published var rowsIn = 0
}

/// Rojo de los avisos de batería baja.
let warningRed = Color(red: 1.0, green: 0.23, blue: 0.19)

struct OverlayRoot: View {
    @ObservedObject var model: OverlayModel
    var onTap: () -> Void

    var body: some View {
        ZStack {
            if let event = model.event {
                switch model.style {
                case .card:
                    Group {
                        if event.isGroup {
                            GroupCardView(event: event, shown: model.shown, anim: model.anim)
                        } else {
                            CardView(event: event, shown: model.shown, anim: model.anim)
                        }
                    }
                        .id(event.id)
                        .onTapGesture(perform: onTap)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                case .island:
                    IslandView(event: event, shown: model.shown, anim: model.anim, topInset: model.topInset,
                               notchWidth: model.notchWidth, hasNotch: model.hasNotch)
                        .id(event.id)
                        .onTapGesture(perform: onTap)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                case .dock:
                    DockView(event: event, shown: model.shown, anim: model.anim, height: model.dockHeight, width: model.dockWidth)
                        .id(event.id)
                        .onTapGesture(perform: onTap)
                        .padding(.bottom, DockView.gap)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                case .banner:
                    BannerView(event: event, shown: model.shown, anim: model.anim, sober: model.quiet)
                        .id(event.id)
                        .onTapGesture(perform: onTap)
                        .padding(.top, BannerView.windowInset.top)
                        .padding(.trailing, BannerView.windowInset.right)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
        }
    }
}

// MARK: - Tarjeta (estilo AirPods en iPhone)

struct CardView: View {
    let event: DeviceEvent
    let shown: Bool
    @ObservedObject var anim: AnimState

    private var accent: Color {
        if event.isWarning { return warningRed }
        return event.connected ? event.transport.accent : Color(white: 0.55)
    }

    /// Hasta dónde llega el anillo: en un aviso, el porcentaje de batería que queda.
    private var ringTarget: CGFloat {
        guard let level = event.lowBattery else { return event.connected ? 1 : 0 }
        return max(0.04, CGFloat(level) / 100)
    }

    private var batterySymbol: String {
        Symbols.first((event.lowBattery ?? 100) <= 5 ? ["battery.0percent", "battery.0"] : ["battery.25percent", "battery.25"])
    }

    var body: some View {
        VStack(spacing: 0) {
            if event.isWarning {
                Text("BATERÍA BAJA")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(1.5)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(warningRed.opacity(0.9)))
                    .opacity(anim.textIn ? 1 : 0)
                    .padding(.top, 2)
            }
            hero
            if let brand = event.brand {
                BrandTag(brand: brand, size: 11)
                    .padding(.top, 2)
                    .opacity(anim.textIn ? 1 : 0)
            }
            Text(event.displayName)
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 274)
                .padding(.top, 4)
                .opacity(anim.textIn ? 1 : 0)
                .offset(y: anim.textIn ? 0 : 8)

            HStack(spacing: 6) {
                if event.isWarning {
                    Image(systemName: batterySymbol)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(warningRed, .white.opacity(0.8))
                } else {
                    Image(systemName: event.statusSymbol)
                }
                Text(event.statusText)
            }
            .font(.system(size: event.isWarning ? 15 : 13, weight: event.isWarning ? .semibold : .medium))
            .foregroundStyle(event.isWarning ? Color(red: 1, green: 0.78, blue: 0.76) : .white.opacity(0.6))
            .padding(.top, 5)
            .opacity(anim.textIn ? 1 : 0)
            .offset(y: anim.textIn ? 0 : 8)

            if event.isWarning {
                Text("Conéctalo para cargarlo")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 3)
                    .opacity(anim.textIn ? 1 : 0)
            }

            // En un aviso solo enseñamos el detalle si hay varias baterías (AirPods).
            if !event.battery.isEmpty && (!event.isWarning || event.battery.left != nil) {
                BatteryRow(battery: event.battery, fill: anim.batteryFill)
                    .padding(.top, 18)
                    .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity),
                                            removal: .opacity))
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 18)
        .padding(.bottom, 26)
        .frame(width: 330)
        .background(
            ZStack {
                if Snapshot.active {
                    RoundedRectangle(cornerRadius: 38, style: .continuous).fill(Color(white: 0.13).opacity(0.85))
                } else {
                    VisualEffectBackground(cornerRadius: 38)
                }
                if event.isWarning {
                    // Medio rojo: intenso arriba y desvaneciéndose hacia abajo.
                    LinearGradient(colors: [Color(red: 0.78, green: 0.06, blue: 0.08).opacity(0.9),
                                            Color(red: 0.55, green: 0.03, blue: 0.05).opacity(0.55),
                                            Color(red: 0.3, green: 0.02, blue: 0.03).opacity(0.25)],
                                   startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
                } else {
                    // Brillo de color sutil detrás del icono
                    RadialGradient(colors: [accent.opacity(0.28), .clear], center: .top, startRadius: 10, endRadius: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
                }
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 38, style: .continuous)
                .strokeBorder(LinearGradient(colors: event.isWarning
                                                ? [warningRed.opacity(0.9), warningRed.opacity(0.2)]
                                                : [.white.opacity(0.25), .white.opacity(0.05)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: event.isWarning ? 1.5 : 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 22, y: 12)
        .scaleEffect(shown ? 1 : 0.82, anchor: .bottom)
        .offset(y: shown ? 0 : 300)
        .opacity(shown ? 1 : 0)
        .padding(.bottom, OverlayController.cardBottomInset)
        .animation(.spring(response: 0.5, dampingFraction: 0.78), value: event.battery)
        .onAppear(perform: animateIn)
        .onChange(of: event.battery) { _, _ in fillBattery() }
    }

    private var hero: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [accent.opacity(0.65), accent.opacity(0)], center: .center,
                                     startRadius: 0, endRadius: 100))
                .frame(width: 200, height: 200)
                .scaleEffect(anim.glow ? 1.1 : 0.85)
                .opacity(anim.iconIn ? (anim.glow ? 0.9 : 0.55) : 0)
                .blur(radius: 6)

            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: 5)
                .frame(width: 148, height: 148)

            Circle()
                .trim(from: 0, to: anim.ring)
                .stroke(AngularGradient(colors: [accent.opacity(0.15), accent, accent], center: .center),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 148, height: 148)
                .shadow(color: accent.opacity(0.8), radius: 8)

            Image(systemName: event.symbol)
                .font(.system(size: 66, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .symbolEffect(.bounce, value: anim.badge)
                .rotationEffect(.degrees(anim.wiggle))
                .scaleEffect(anim.iconIn ? 1 : 0.25)
                .rotation3DEffect(.degrees(anim.iconIn ? 0 : -120), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                .opacity(anim.iconIn ? (event.connected ? 1 : 0.6) : 0)

            Image(systemName: event.isWarning ? "exclamationmark.circle.fill"
                                              : (event.connected ? "checkmark.circle.fill" : "minus.circle.fill"))
                .font(.system(size: 32, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, event.isWarning ? warningRed : (event.connected ? Color.green : Color.orange))
                .background(Circle().fill(Color.black.opacity(0.6)).padding(3))
                .scaleEffect(anim.badge ? 1 : 0.01)
                .offset(x: 52, y: 52)
        }
        .frame(height: 200)
    }

    private func animateIn() {
        if !event.connected { anim.ring = 1 }
        withAnimation(.spring(response: 0.75, dampingFraction: 0.6).delay(0.12)) { anim.iconIn = true }
        withAnimation(.easeInOut(duration: 0.95).delay(0.22)) { anim.ring = ringTarget }
        withAnimation(.easeOut(duration: 0.4).delay(0.3)) { anim.textIn = true }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.5).delay(0.95)) { anim.badge = true }
        withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true).delay(0.4)) { anim.glow = true }
        if !event.battery.isEmpty { fillBattery() }
        if event.isWarning { shake() }
    }

    /// Sacude el icono como un timbre, dos veces.
    private func shake() {
        let angles: [Double] = [14, -12, 10, -8, 5, 0]
        for round in 0..<2 {
            for (i, angle) in angles.enumerated() {
                let delay = 0.9 + Double(round) * 1.4 + Double(i) * 0.07
                withAnimation(.easeInOut(duration: 0.07).delay(delay)) { anim.wiggle = angle }
            }
        }
    }

    private func fillBattery() {
        withAnimation(.easeOut(duration: 0.9).delay(0.2)) { anim.batteryFill = 1 }
    }
}

// MARK: - Batería

struct BatteryRow: View {
    let battery: Battery
    let fill: CGFloat

    var body: some View {
        HStack(spacing: 22) {
            if let l = battery.left { BatteryGauge(level: l, fill: fill, symbol: Symbols.first(["airpod.left", "earbuds"]), label: "Izq.") }
            if let r = battery.right { BatteryGauge(level: r, fill: fill, symbol: Symbols.first(["airpod.right", "earbuds"]), label: "Der.") }
            if let c = battery.caseLevel {
                BatteryGauge(level: c, fill: fill, symbol: Symbols.first(["airpodspro.chargingcase.wireless.fill", "airpods.chargingcase.fill", "case.fill"]), label: "Estuche")
            }
            if let m = battery.main, battery.left == nil, battery.right == nil {
                BatteryGauge(level: m, fill: fill, symbol: "battery.100percent", label: "Batería")
            }
        }
    }
}

struct BatteryGauge: View {
    let level: Int
    let fill: CGFloat
    let symbol: String
    let label: String

    private var color: Color { level <= 20 ? .red : (level <= 40 ? .yellow : .green) }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.12), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: fill * CGFloat(level) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbol)
                    .font(.system(size: 17))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .frame(width: 48, height: 48)
            Text("\(level)%")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
        }
    }
}

// MARK: - Isla (sale del notch)

struct IslandView: View {
    let event: DeviceEvent
    let shown: Bool
    @ObservedObject var anim: AnimState
    let topInset: CGFloat
    let notchWidth: CGFloat
    let hasNotch: Bool

    private var accent: Color {
        if event.isWarning { return warningRed }
        return event.connected ? event.transport.accent : Color(white: 0.55)
    }
    private var expandedWidth: CGFloat { event.battery.left != nil ? 460 : 400 }
    private var width: CGFloat { shown ? expandedWidth : notchWidth }
    private var height: CGFloat { shown ? topInset + 66 : topInset }
    private var radius: CGFloat { shown ? 30 : 10 }

    var body: some View {
        ZStack(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius,
                                   bottomTrailingRadius: radius, topTrailingRadius: 0, style: .continuous)
                .fill(event.isWarning
                      ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.62, green: 0.04, blue: 0.06), .black],
                                                     startPoint: .top, endPoint: .bottom))
                      : AnyShapeStyle(Color.black))
                .overlay(
                    UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius,
                                           bottomTrailingRadius: radius, topTrailingRadius: 0, style: .continuous)
                        .strokeBorder(warningRed.opacity(event.isWarning && shown ? 0.8 : 0), lineWidth: 1.5)
                )
                .shadow(color: .black.opacity(shown ? 0.4 : 0), radius: 18, y: 8)

            HStack(spacing: 12) {
                if event.isGroup {
                    IconStack(members: event.members, size: 34, spacing: 20, revealed: event.members.count)
                        .frame(height: 44)
                } else {
                    ZStack {
                        Circle().fill(accent.opacity(0.28))
                        Circle().strokeBorder(accent.opacity(0.9), lineWidth: 1.5)
                        Image(systemName: event.symbol)
                            .font(.system(size: 21))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.white)
                            .symbolEffect(.bounce, value: anim.bounce)
                    }
                    .frame(width: 44, height: 44)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if let brand = event.brand { BrandTag(brand: brand, size: 9) }
                        Text(event.displayName)
                    }
                        .truncationMode(.tail)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(event.isGroup ? event.members.map(\.name).joined(separator: " · ") : event.statusText)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, 16)
            .padding(.top, topInset + 4)
            .frame(width: expandedWidth, alignment: .leading)
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.6, anchor: .top)
            .blur(radius: shown ? 0 : 6)
            .animation(.easeOut(duration: 0.3).delay(shown ? 0.12 : 0), value: shown)
        }
        .frame(width: width, height: height, alignment: .top)
        .clipped()
        .opacity(hasNotch ? 1 : (shown ? 1 : 0))
        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: event.battery)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { anim.bounce.toggle() }
        }
    }

    @ViewBuilder private var trailing: some View {
        let b = event.battery
        if event.isGroup {
            Image(systemName: event.connected ? "checkmark.circle.fill" : "minus.circle.fill")
                .font(.system(size: 24))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, event.connected ? Color.green : Color.orange)
        } else if let level = event.lowBattery, b.left == nil {
            MiniBattery(level: level, label: nil).fixedSize()
        } else if let l = b.left, let r = b.right {
            HStack(spacing: 8) {
                MiniBattery(level: l, label: "I")
                MiniBattery(level: r, label: "D")
                if let c = b.caseLevel { MiniBattery(level: c, label: "E") }
            }
            .fixedSize()
            .transition(.opacity.combined(with: .scale))
        } else if let m = b.main {
            MiniBattery(level: m, label: nil).fixedSize().transition(.opacity.combined(with: .scale))
        } else {
            Image(systemName: event.connected ? "checkmark.circle.fill" : "minus.circle.fill")
                .font(.system(size: 24))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, event.connected ? Color.green : Color.orange)
        }
    }
}

struct MiniBattery: View {
    let level: Int
    let label: String?

    var body: some View {
        HStack(spacing: 4) {
            if let label {
                Text(label).font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.5))
            }
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.4), lineWidth: 1).frame(width: 24, height: 12)
                RoundedRectangle(cornerRadius: 2)
                    .fill(level <= 20 ? Color.red : Color.green)
                    .frame(width: max(2, 20 * CGFloat(level) / 100), height: 8)
                    .padding(.leading, 2)
            }
            Text("\(level)%")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
    }
}

// MARK: - Fondo con desenfoque (vidrio)

struct VisualEffectBackground: NSViewRepresentable {
    var cornerRadius: CGFloat
    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            // Liquid Glass de Apple tal cual lo trae el sistema (respeta Apariencia y "Reducir transparencia").
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            return glass
        }
        // macOS anteriores al 26: difuminado clásico.
        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.maskImage = Self.mask(radius: cornerRadius)
        return blur
    }

    func updateNSView(_ view: NSView, context: Context) {}

    private static func mask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}


// MARK: - Lista (varios dispositivos a la vez)

/// Color de cada dispositivo de la lista (gris si se desconectó).
private func rowAccent(_ e: DeviceEvent) -> Color { e.connected ? e.transport.accent : Color(white: 0.55) }

/// Iconos superpuestos, como una pila de fichas.
struct IconStack: View {
    let members: [DeviceEvent]
    var size: CGFloat = 64
    var spacing: CGFloat = 40
    var revealed: Int
    static let maxIcons = 4

    var body: some View {
        let shown = Array(members.prefix(Self.maxIcons))
        let width = size + spacing * CGFloat(max(0, shown.count - 1))
        ZStack(alignment: .leading) {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, member in
                ZStack {
                    Circle().fill(Color(white: 0.12))
                    Circle().fill(rowAccent(member).opacity(0.3))
                    Circle().strokeBorder(rowAccent(member).opacity(0.95), lineWidth: size > 40 ? 2 : 1.5)
                    Image(systemName: member.symbol)
                        .font(.system(size: size * 0.42))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.5), radius: 6, x: -3)
                .offset(x: CGFloat(i) * spacing)
                .scaleEffect(revealed > i ? 1 : 0.2)
                .opacity(revealed > i ? 1 : 0)
                .zIndex(Double(shown.count - i))
            }
        }
        .frame(width: width, height: size, alignment: .leading)
    }
}

struct GroupRow: View {
    let member: DeviceEvent

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(rowAccent(member).opacity(0.25))
                Image(systemName: member.symbol)
                    .font(.system(size: 17))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    if let brand = member.brand { BrandTag(brand: brand, size: 8) }
                    Text(member.displayName)
                }
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    Image(systemName: member.transport.symbol)
                    Text(member.transport.rawValue)
                }
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 6)
            trailing
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    @ViewBuilder private var trailing: some View {
        let b = member.battery
        if let l = b.left, let r = b.right {
            MiniBattery(level: min(l, r), label: nil).fixedSize()
        } else if let m = b.main {
            MiniBattery(level: m, label: nil).fixedSize()
        } else {
            Image(systemName: member.connected ? "checkmark.circle.fill" : "minus.circle.fill")
                .font(.system(size: 18))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, member.connected ? Color.green : Color.orange)
        }
    }
}

struct GroupCardView: View {
    let event: DeviceEvent
    let shown: Bool
    @ObservedObject var anim: AnimState

    private var visible: [DeviceEvent] { Array(event.members.prefix(OverlayController.maxRows)) }
    private var accent: Color {
        event.connected ? (event.members.first?.transport.accent ?? .blue) : Color(white: 0.55)
    }

    var body: some View {
        VStack(spacing: 0) {
            IconStack(members: event.members, revealed: anim.stackIn)
                .frame(height: 80)
                .padding(.top, 4)

            Text(event.name)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.top, 12)
                .contentTransition(.numericText())
                .opacity(anim.textIn ? 1 : 0)
                .offset(y: anim.textIn ? 0 : 8)

            Text(event.groupTransports)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .padding(.top, 3)
                .opacity(anim.textIn ? 1 : 0)

            VStack(spacing: 8) {
                ForEach(Array(visible.enumerated()), id: \.element.deviceKey) { i, member in
                    GroupRow(member: member)
                        .opacity(anim.rowsIn > i ? 1 : 0)
                        .offset(x: anim.rowsIn > i ? 0 : 30)
                        .scaleEffect(anim.rowsIn > i ? 1 : 0.95)
                }
                if event.members.count > visible.count {
                    Text("y \(event.members.count - visible.count) más")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .opacity(anim.rowsIn >= visible.count ? 1 : 0)
                }
            }
            .padding(.top, 16)
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 20)
        .frame(width: 340)
        .background(
            ZStack {
                if Snapshot.active {
                    RoundedRectangle(cornerRadius: 34, style: .continuous).fill(Color(white: 0.13).opacity(0.85))
                } else {
                    VisualEffectBackground(cornerRadius: 34)
                }
                RadialGradient(colors: [accent.opacity(0.25), .clear], center: .top, startRadius: 10, endRadius: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.25), .white.opacity(0.05)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 22, y: 12)
        .scaleEffect(shown ? 1 : 0.82, anchor: .bottom)
        .offset(y: shown ? 0 : 400)
        .opacity(shown ? 1 : 0)
        .padding(.bottom, OverlayController.cardBottomInset)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: event.members)
        .onAppear(perform: animateIn)
        .onChange(of: event.members.count) { _, _ in revealAll(startDelay: 0.05) }
    }

    private func animateIn() {
        withAnimation(.easeOut(duration: 0.4).delay(0.25)) { anim.textIn = true }
        revealAll(startDelay: 0.15)
    }

    /// Hace aparecer, uno a uno, los iconos de la pila y las filas que aún no se ven.
    private func revealAll(startDelay: Double) {
        let icons = min(event.members.count, IconStack.maxIcons)
        let firstIcon = anim.stackIn
        for i in firstIcon..<max(firstIcon, icons) {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6).delay(startDelay + Double(i - firstIcon) * 0.09)) {
                anim.stackIn = i + 1
            }
        }
        let rows = visible.count
        let firstRow = anim.rowsIn
        for i in firstRow..<max(firstRow, rows) {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.78).delay(startDelay + 0.3 + Double(i - firstRow) * 0.12)) {
                anim.rowsIn = i + 1
            }
        }
    }
}
