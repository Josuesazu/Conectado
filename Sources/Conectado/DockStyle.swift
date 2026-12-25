import AppKit
import SwiftUI

/// Dónde está el Dock. macOS no permite modificarlo, pero sí saber su rectángulo
/// (CoreDock, función privada; no pide permisos). Si algo no cuadra devuelve nil y se usa la notificación.
enum DockInfo {
    struct Place {
        var screen: NSScreen
        /// Rectángulo del Dock en coordenadas de AppKit (origen abajo a la izquierda).
        var rect: NSRect
        /// Espacio libre entre el Dock y el borde derecho de la pantalla.
        var freeRight: CGFloat { screen.frame.maxX - rect.maxX }
    }

    private typealias GetRect = @convention(c) (UnsafeMutablePointer<CGRect>) -> Void
    private typealias GetFlag = @convention(c) () -> UInt8

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) // RTLD_DEFAULT
    }
    private static let getRect = symbol("CoreDockGetRect").map { unsafeBitCast($0, to: GetRect.self) }
    private static let getAutoHide = symbol("CoreDockGetAutoHideEnabled").map { unsafeBitCast($0, to: GetFlag.self) }

    /// nil si el Dock está oculto, en un lateral, o no queda sitio a su derecha.
    static func current() -> Place? {
        guard let getRect, let primary = NSScreen.screens.first else { return nil }
        if let getAutoHide, getAutoHide() != 0 { return nil }
        var r = CGRect.zero
        getRect(&r)
        guard r.width > r.height, r.height > 10 else { return nil }
        let rect = NSRect(x: r.minX, y: primary.frame.maxY - r.maxY, width: r.width, height: r.height)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) }),
              abs(rect.minY - screen.frame.minY) < 20 else { return nil }
        let place = Place(screen: screen, rect: rect)
        return place.freeRight >= DockView.minSpace ? place : nil
    }
}

/// Aviso que sale del extremo del Dock, junto a la papelera: asoma como un icono más y se expande hacia la derecha.
struct DockView: View {
    let event: DeviceEvent
    let shown: Bool
    @ObservedObject var anim: AnimState
    /// Alto de la pieza (el del Dock) y ancho ya expandida.
    let height: CGFloat
    let width: CGFloat

    /// Separación con el Dock y con el borde inferior de la pantalla.
    static let gap: CGFloat = 6
    static let minHeight: CGFloat = 46
    static let maxWidth: CGFloat = 460
    static let minSpace: CGFloat = 220

    private var corner: CGFloat { height * 0.36 }
    private var expanded: Bool { shown && anim.textIn }
    private var accent: Color {
        if event.isWarning { return warningRed }
        if !event.connected { return Color(white: 0.55) }
        return (event.members.first?.transport ?? event.transport).accent
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        DockContent(event: event, anim: anim, height: height, accent: accent)
            .frame(width: width, alignment: .leading)
            .frame(width: expanded ? width : height, height: height, alignment: .leading)
            .clipShape(shape)
            .background {
                ZStack {
                    if Snapshot.active {
                        shape.fill(Color(white: 0.15).opacity(0.88))
                    } else {
                        VisualEffectBackground(cornerRadius: corner)
                    }
                    LinearGradient(colors: [accent.opacity(event.isWarning ? 0.55 : 0.22), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .clipShape(shape)
                }
            }
            .overlay(shape.strokeBorder(event.isWarning ? warningRed.opacity(0.6) : .white.opacity(0.14), lineWidth: 0.8))
            .contentShape(shape)
            .padding(.leading, Self.gap)
            // Escondida queda a la izquierda del borde de la ventana, que coincide con el final del Dock:
            // por eso parece salir de él.
            .offset(x: shown ? 0 : -(height + Self.gap * 2))
            .onAppear(perform: animateIn)
            .onChange(of: event.battery) { _, _ in fillBattery() }
    }

    /// Ancho que necesita el contenido, sin pasar del espacio disponible.
    @MainActor static func fittingWidth(for event: DeviceEvent, height: CGFloat, available: CGFloat) -> CGFloat {
        let content = DockContent(event: event, anim: AnimState(), height: height, accent: .white).fixedSize()
        let needed = ceil(NSHostingView(rootView: content).fittingSize.width) + 2
        return max(height, min(needed, maxWidth, available))
    }

    private func animateIn() {
        if !event.connected { anim.ring = 1 }
        // 1) asoma el icono  2) se expande  3) insignia y batería
        withAnimation(.spring(response: 0.5, dampingFraction: 0.62).delay(0.12)) { anim.iconIn = true }
        withAnimation(.easeInOut(duration: 0.75).delay(0.2)) {
            anim.ring = event.lowBattery.map { max(0.04, CGFloat($0) / 100) } ?? (event.connected ? 1 : 0)
        }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.76).delay(0.5)) { anim.textIn = true }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.5).delay(0.95)) { anim.badge = true }
        if !event.battery.isEmpty { fillBattery() }
    }

    private func fillBattery() {
        withAnimation(.easeOut(duration: 0.4).delay(0.8)) { anim.batteryFill = 1 }
    }
}

private struct DockContent: View {
    let event: DeviceEvent
    @ObservedObject var anim: AnimState
    let height: CGFloat
    let accent: Color

    private static let maxIcons = 4
    private var inset: CGFloat { max(7, height * 0.15) }
    private var tile: CGFloat { height - inset * 2 }

    var body: some View {
        HStack(spacing: 11) {
            icons
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let brand = event.brand { BrandTag(brand: brand, size: 8).fixedSize() }
                    Text(event.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                HStack(spacing: 5) { detail }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .opacity(anim.textIn ? 1 : 0)
        }
        .padding(.leading, inset)
        .padding(.trailing, inset + 8)
        .frame(height: height)
    }

    @ViewBuilder private var detail: some View {
        if event.isWarning, let level = event.lowBattery {
            Text((event.lowBatteryPart.map { "\($0) al" } ?? "Queda un") + " \(level)\u{00A0}% · conéctalo")
                .foregroundStyle(Color(red: 1, green: 0.78, blue: 0.76))
        } else if !event.isGroup, let l = event.battery.left {
            HStack(spacing: 10) {
                MiniBattery(level: l, label: "IZQ")
                if let r = event.battery.right { MiniBattery(level: r, label: "DER") }
                if let c = event.battery.caseLevel { MiniBattery(level: c, label: "ESTUCHE") }
            }
            .fixedSize()
        } else {
            Text(event.isGroup ? event.groupTransports
                 : event.customStatus ?? (event.connected ? "Conectado" : "Desconectado"))
            if !event.isGroup, let m = event.battery.main {
                MiniBattery(level: m, label: nil).fixedSize().opacity(anim.batteryFill)
            }
        }
    }

    /// Un icono, o varios superpuestos si llegan a la vez.
    private var icons: some View {
        let list = event.isGroup ? Array(event.members.prefix(Self.maxIcons)) : [event]
        return HStack(spacing: -tile * 0.42) {
            ForEach(Array(list.enumerated()), id: \.element.deviceKey) { i, member in
                iconTile(member.symbol, color: event.isGroup && member.connected ? member.transport.accent : accent)
                    .zIndex(Double(list.count - i))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            badge.scaleEffect(anim.badge ? 1 : 0.01).offset(x: 4, y: 3)
        }
        .scaleEffect(anim.iconIn ? 1 : 0.4)
        .opacity(anim.iconIn ? 1 : 0)
    }

    private func iconTile(_ symbol: String, color: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: tile * 0.26, style: .continuous)
        return ZStack {
            if event.isGroup { shape.fill(Color(white: 0.16)) }
            shape.fill(LinearGradient(colors: [color.opacity(0.5), color.opacity(0.2)], startPoint: .top, endPoint: .bottom))
            shape.trim(from: 0, to: anim.ring).stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round)).padding(0.9)
            Image(systemName: symbol)
                .font(.system(size: tile * 0.45))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .opacity(event.connected ? 1 : 0.6)
        }
        .frame(width: tile, height: tile)
    }

    @ViewBuilder private var badge: some View {
        if event.isGroup {
            Text("\(event.members.count)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(minWidth: 16, minHeight: 16)
                .background(Circle().fill(Color.red))
        } else {
            Image(systemName: event.isWarning ? "exclamationmark.circle.fill"
                                              : (event.connected ? "checkmark.circle.fill" : "minus.circle.fill"))
                .font(.system(size: 14, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, event.isWarning ? warningRed : (event.connected ? Color.green : Color.orange))
        }
    }
}
