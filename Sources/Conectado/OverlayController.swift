import AppKit
import SwiftUI

final class OverlayModel: ObservableObject {
    @Published var event: DeviceEvent?
    @Published var shown = false
    @Published var style: OverlayStyle = .card
    // Geometría de la "isla" (notch)
    @Published var topInset: CGFloat = 32
    @Published var notchWidth: CGFloat = 180
    @Published var hasNotch = false
    /// No molestar: notificación discreta, sin sonido.
    @Published var quiet = false
    // Estilo Dock: alto y ancho de la pieza que sale junto a la papelera.
    @Published var dockHeight: CGFloat = 59
    @Published var dockWidth: CGFloat = 300
    var anim = AnimState()
}

/// Ventana flotante transparente que no roba el foco.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Permite colocarla encima de la barra de menús / notch.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Muestra los eventos en cola con su animación. Lo que llega de golpe (p. ej. un hub USB)
/// se junta en una sola tarjeta con la lista de dispositivos.
final class OverlayController {
    private let model = OverlayModel()
    private lazy var panel: OverlayPanel = makePanel()
    private var queue: [DeviceEvent] = []
    private var current: DeviceEvent?
    private var currentShownAt = Date.distantPast
    private var hideWork: DispatchWorkItem?
    private var hideDeadline = Date()
    /// Mientras macOS reorganiza las pantallas no enseñamos tarjetas nuevas (se quedan en cola).
    private var holdUntil = Date.distantPast
    private var holdWork: DispatchWorkItem?
    /// Ventana de recogida: esperamos un poco por si llegan más dispositivos a la vez.
    private var collectUntil = Date.distantPast
    private var collectStarted = Date.distantPast
    private var collectWork: DispatchWorkItem?

    static let collectDebounce: TimeInterval = 0.8
    static let collectMax: TimeInterval = 3.0
    /// Durante este tiempo tras aparecer, una tarjeta acepta rezagados en su lista.
    static let mergeWindow: TimeInterval = 2.5
    static let maxRows = 6

    /// Hueco bajo la tarjeta dentro de la ventana, para que la sombra no se corte.
    /// La ventana baja por debajo de la zona visible lo que haga falta para que la tarjeta quede donde siempre.
    static let cardBottomInset: CGFloat = 80
    private static let cardVisibleGap: CGFloat = 34
    private let cardSize = NSSize(width: 480, height: 580)

    /// Si devuelve true (No molestar activo), se muestra la notificación discreta y sin sonido.
    var isQuiet: (() -> Bool)?
    /// Para la demo: la próxima tarjeta sale en modo discreto.
    var quietNext = false
    /// Para la demo: estilo de la próxima tarjeta, sin tocar el elegido en el menú.
    var styleNext: OverlayStyle?
    private var dockFollower: Timer?

    func enqueue(_ event: DeviceEvent) {
        if let i = queue.firstIndex(where: { $0.deviceKey == event.deviceKey }) {
            queue[i] = event
            return
        }
        if let current, current.contains(event.deviceKey, connected: event.connected) { return }

        // ¿Llega tarde a una tarjeta que acaba de aparecer? Se añade a su lista en vivo.
        if mergeIntoCurrent(event) { return }

        if event.transport == .display && event.connected {
            queue.insert(event, at: 0) // el monitor primero; luego lo que venía conectado a él
        } else {
            queue.append(event)
        }

        if event.isWarning {
            if current == nil { showNext() }
        } else {
            startCollecting()
        }
    }

    /// Retiene las tarjetas nuevas durante `seconds` (p. ej. mientras se conecta un monitor).
    func hold(for seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        guard until > holdUntil else { return }
        holdUntil = until
        holdWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.current == nil else { return }
            self.showNext()
        }
        holdWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func updateDetails(deviceKey: String, battery: Battery?, name: String?) {
        func apply(_ e: inout DeviceEvent) -> Bool {
            if e.deviceKey == deviceKey {
                if let battery { e.battery = battery }
                if let name, !name.isEmpty { e.name = name }
                return true
            }
            if let i = e.members.firstIndex(where: { $0.deviceKey == deviceKey }) {
                if let battery { e.members[i].battery = battery }
                if let name, !name.isEmpty { e.members[i].name = name }
                return true
            }
            return false
        }
        if var c = current, apply(&c) {
            current = c
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                model.event = c
                updateDockWidth()
            }
            // Deja tiempo para ver la batería.
            if battery != nil, hideDeadline.timeIntervalSinceNow < 2.8 { scheduleHide(after: 2.8) }
            return
        }
        for i in queue.indices where apply(&queue[i]) { return }
    }

    func dismissCurrent() {
        guard current != nil, model.shown else { return }
        hide()
    }

    // MARK: - Agrupar

    private func startCollecting() {
        let now = Date()
        if collectUntil < now { collectStarted = now } // empieza una tanda nueva
        // Se alarga con cada dispositivo nuevo, pero nunca más de `collectMax` desde el primero.
        collectUntil = min(now.addingTimeInterval(Self.collectDebounce),
                           collectStarted.addingTimeInterval(Self.collectMax))
        collectWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.current == nil else { return }
            self.showNext()
        }
        collectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + collectUntil.timeIntervalSince(now), execute: work)
    }

    /// Saca de la cola el primer evento y, si no es un aviso, todos los que van en la misma dirección.
    private func takeBatch() -> DeviceEvent {
        let first = queue.removeFirst()
        guard !first.isWarning else { return first }
        var members = [first]
        queue.removeAll { e in
            guard !e.isWarning, e.connected == first.connected else { return false }
            members.append(e)
            return true
        }
        return members.count == 1 ? first : DeviceEvent.group(members)
    }

    private func mergeIntoCurrent(_ event: DeviceEvent) -> Bool {
        guard var c = current, model.shown, !c.isWarning, !event.isWarning,
              c.connected == event.connected,
              Date().timeIntervalSince(currentShownAt) < Self.mergeWindow else { return false }
        if c.isGroup {
            c.members.append(event)
            c.refreshGroupTitle()
        } else {
            var group = DeviceEvent.group([c, event])
            group.reuseID(of: c) // misma tarjeta: no se vuelve a animar la entrada
            c = group
        }
        current = c
        Trace.log("añadido a la lista: \(event.name) → \(c.members.count) dispositivos")
        layoutPanel()
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
            model.event = c
            updateDockWidth()
        }
        if !model.quiet { playSound(connected: event.connected) }
        scheduleHide(after: max(hideDeadline.timeIntervalSinceNow, 2.5) + 0.7)
        return true
    }

    // MARK: - Ciclo de presentación

    private func showNext() {
        let now = Date()
        guard !queue.isEmpty, now >= holdUntil else {
            panel.orderOut(nil) // si hay pausa, `hold` lo retomará al terminar
            return
        }
        // Si aún estamos recogiendo una tanda (y lo primero no es un aviso), esperamos.
        if now < collectUntil, !(queue.first?.isWarning ?? false) {
            panel.orderOut(nil)
            return
        }
        let event = takeBatch()
        let quiet = quietNext || isQuiet?() == true
        quietNext = false
        if quiet { Trace.log("No molestar: \(event.name) → notificación discreta") }
        current = event
        currentShownAt = now
        if event.isGroup {
            Trace.log("mostrando lista: \(event.name): " + event.members.map(\.name).joined(separator: ", "))
        } else {
            Trace.log("mostrando: \(event.name) (\(event.transport.rawValue))")
        }

        var style = quiet ? .banner : (styleNext ?? Settings.style)
        styleNext = nil
        if style == .dock, DockInfo.current() == nil {
            Trace.log("Dock oculto, en un lateral o sin sitio → notificación")
            style = .banner
        }
        model.style = style
        model.quiet = quiet
        model.shown = false
        model.anim = AnimState()
        model.event = event
        layoutPanel()
        if style == .dock {
            updateDockWidth()
            followDock()
        }
        panel.orderFrontRegardless()

        if quiet || event.transport == .system {
            // Sin sonido (No molestar, o el resumen al desbloquear).
        } else if let level = event.lowBattery {
            if Settings.sound { AlertSound.play(critical: level <= 5) }
        } else {
            playSound(connected: event.connected)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.74)) { self.model.shown = true }
        }
        if let level = event.lowBattery {
            scheduleHide(after: level <= 5 ? 8 : 6.5) // los avisos se quedan más tiempo
        } else if event.isGroup {
            // Más tiempo cuantos más dispositivos haya en la lista.
            let rows = min(event.members.count, Self.maxRows)
            scheduleHide(after: min(8, 3.6 + Double(rows) * 0.6))
        } else {
            scheduleHide(after: event.connected ? 3.8 : 2.6)
        }
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        hideDeadline = Date().addingTimeInterval(seconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func hide() {
        hideWork?.cancel()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { model.shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.current = nil
            self.model.event = nil
            self.dockFollower?.invalidate()
            self.dockFollower = nil
            self.showNext()
        }
    }

    private func playSound(connected: Bool) {
        guard Settings.sound else { return }
        let sound = NSSound(named: NSSound.Name(connected ? "Glass" : "Pop"))
        sound?.volume = 0.45
        sound?.play()
    }

    // MARK: - Ventana

    private func makePanel() -> OverlayPanel {
        let panel = OverlayPanel(contentRect: NSRect(origin: .zero, size: cardSize),
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)

        let root = OverlayRoot(model: model) { [weak self] in self?.dismissCurrent() }
        let host = ClickThroughHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: cardSize)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        return panel
    }

    private func targetScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Ajusta el ancho de la pieza del Dock a su contenido.
    private func updateDockWidth() {
        guard model.style == .dock, let event = current, let dock = DockInfo.current() else { return }
        let height = model.dockHeight
        model.dockWidth = MainActor.assumeIsolated {
            DockView.fittingWidth(for: event, height: height, available: dock.freeRight - DockView.gap * 2)
        }
    }

    /// El Dock cambia de ancho (ampliación al pasar el ratón, apps que se abren): la pieza lo sigue.
    private func followDock() {
        dockFollower?.invalidate()
        dockFollower = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, self.model.style == .dock, let dock = DockInfo.current(),
                  abs(dock.rect.maxX - self.panel.frame.minX) > 0.5 else { return }
            self.panel.setFrameOrigin(NSPoint(x: dock.rect.maxX, y: self.panel.frame.minY))
        }
    }

    private func layoutPanel() {
        let screen = targetScreen()
        switch model.style {
        case .card:
            let vf = screen.visibleFrame
            var size = cardSize
            if let e = current, e.isGroup {
                let rows = CGFloat(min(e.members.count, Self.maxRows)) + (e.members.count > Self.maxRows ? 0.5 : 0)
                size.height = max(cardSize.height, 360 + rows * 58)
            }
            let origin = NSPoint(x: vf.midX - size.width / 2, y: vf.minY + Self.cardVisibleGap - Self.cardBottomInset)
            panel.setFrame(NSRect(origin: origin, size: size), display: true)

        case .island:
            let notchHeight = screen.safeAreaInsets.top
            let menuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY
            let top = notchHeight > 0 ? notchHeight : max(menuBarHeight, 24)
            var notchWidth: CGFloat = 0
            if notchHeight > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
                notchWidth = screen.frame.width - l.width - r.width
            }
            model.hasNotch = notchHeight > 0
            model.topInset = top
            model.notchWidth = notchWidth > 0 ? notchWidth : 180

            let size = NSSize(width: 560, height: top + 170)
            let origin = NSPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height)
            panel.setFrame(NSRect(origin: origin, size: size), display: false)

        case .dock:
            // La ventana empieza justo donde acaba el Dock: lo que queda a su izquierda se recorta.
            guard let dock = DockInfo.current() else { return }
            model.dockHeight = max(DockView.minHeight, dock.rect.height - DockView.gap)
            let size = NSSize(width: min(dock.freeRight, DockView.maxWidth + DockView.gap * 2 + 40),
                              height: model.dockHeight + DockView.gap + 20)
            panel.setFrame(NSRect(origin: NSPoint(x: dock.rect.maxX, y: dock.screen.frame.minY), size: size), display: true)
            Trace.log("Dock \(dock.rect) → ventana \(panel.frame)")

        case .banner:
            // Arriba a la derecha, bajo la barra de menús, donde salen las notificaciones de macOS.
            let vf = screen.visibleFrame
            let inset = BannerView.windowInset
            var size = NSSize(width: BannerView.width + inset.left + inset.right, height: 260)
            if let e = current, e.isGroup {
                let rows = CGFloat(min(e.members.count, BannerView.maxRows)) + (e.members.count > BannerView.maxRows ? 0.5 : 0)
                size.height = 180 + rows * 34
            }
            // La ventana sobresale por la derecha de la pantalla (ahí la sombra no se ve) para que
            // la notificación quede a 14 pt del borde y la sombra no se corte a los lados.
            let origin = NSPoint(x: vf.maxX - size.width + inset.right - 14, y: vf.maxY - size.height)
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
        }
    }
}

extension OverlayController {
    func updateBattery(deviceKey: String, battery: Battery) {
        updateDetails(deviceKey: deviceKey, battery: battery, name: nil)
    }
}

/// `--trace`: registra en la salida estándar cuándo se muestra cada tarjeta (para depurar tiempos).
enum Trace {
    static let enabled = CommandLine.arguments.contains("--trace")
    static let start = Date()
    static func log(_ message: String) {
        guard enabled else { return }
        print(String(format: "[%5.2f s] ", Date().timeIntervalSince(start)) + message)
        fflush(stdout)
    }
}
