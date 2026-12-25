import AppKit
import AVFoundation
import SwiftUI

/// Estado de la ventana de vista previa.
final class CameraPreviewModel: ObservableObject {
    @Published var name = ""
    @Published var symbol = "web.camera"
    @Published var battery: Int?
    @Published var charging = false
    @Published var shown = false
    @Published var live = false
    @Published var minimized = false
    /// Ancho de la tarjeta (se ajusta con el tirador de la esquina).
    @Published var width: CGFloat = CameraPreviewController.defaultWidth

    // Arrastres en curso (no publicados: no redibujan).
    var moving = false
    var resizing = false

    var onClose: () -> Void = {}
    var onMinimize: () -> Void = {}
    var onExpand: () -> Void = {}
    var onResizeBegan: () -> Void = {}
    var onResize: () -> Void = {}
    var onMoveBegan: () -> Void = {}
    var onMove: () -> Void = {}
}

/// Ventana flotante con la imagen de la cámara en directo, con el estilo de nuestras notificaciones.
/// Se abre cuando otra app usa una cámara externa y se cierra cuando deja de usarla.
/// Se puede mover, cambiar de tamaño y minimizar a un botón de cámara.
final class CameraPreviewController: NSObject {
    private let model = CameraPreviewModel()
    private var panel: OverlayPanel?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "conectado.camera")
    private(set) var deviceID: String?
    private var device: AVCaptureDevice?
    /// Abierta porque otra app empezó a usar la cámara: se cierra sola cuando deja de usarla.
    private var autoClose = false
    private var checkTimer: Timer?
    /// La app que empezó a usar la cámara: si se cierra, cerramos la vista previa.
    private var ownerPID: pid_t?
    private var ownerName: String?
    /// macOS nos ha dicho alguna vez que otra app la usa (en algunas cámaras sí lo dice, en el iPhone a veces no).
    private var sawOtherApp = false

    /// Batería del iPhone de una cámara (la pone AppDelegate).
    var batteryProvider: ((String) -> (level: Int, charging: Bool)?)?

    static let defaultWidth: CGFloat = 360
    static let minWidth: CGFloat = 240
    static let maxWidth: CGFloat = 900
    static let bubble: CGFloat = 58
    /// Márgenes de la ventana alrededor de la tarjeta (para la sombra).
    static let margin = NSEdgeInsets(top: 8, left: 44, bottom: 50, right: 44)
    /// Distancia de la tarjeta al borde derecho de la pantalla.
    static let screenGap: CGFloat = 14

    // Arrastres (mover / redimensionar), en coordenadas de pantalla.
    private var dragStartMouse = NSPoint.zero
    private var dragStartFrame = NSRect.zero
    private var dragStartWidth: CGFloat = 0

    override init() {
        super.init()
        model.onClose = { [weak self] in self?.close() }
        model.onMinimize = { [weak self] in self?.setMinimized(true) }
        model.onExpand = { [weak self] in self?.setMinimized(false) }
        model.onResizeBegan = { [weak self] in self?.beginDrag() }
        model.onResize = { [weak self] in self?.resizeDrag() }
        model.onMoveBegan = { [weak self] in self?.beginDrag() }
        model.onMove = { [weak self] in self?.moveDrag() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier == self.ownerPID else { return }
            Trace.log("se cerró \(app.localizedName ?? "la app") → cierro la vista previa")
            self.close()
        }
    }

    var isShowing: Bool { deviceID != nil }

    /// Abre la vista previa de una cámara (pide permiso la primera vez).
    func show(_ device: AVCaptureDevice, autoClose: Bool = false, owner: NSRunningApplication? = nil) {
        if deviceID == device.uniqueID { return }
        self.autoClose = autoClose
        ownerPID = owner?.processIdentifier
        ownerName = owner?.localizedName
        sawOtherApp = false
        Trace.log("vista previa pedida: \(device.localizedName) · permiso \(AVCaptureDevice.authorizationStatus(for: .video).rawValue)")
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: open(device)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { if ok { self.open(device) } else { Trace.log("cámara: permiso denegado") } }
            }
        default:
            Trace.log("cámara: sin permiso (actívalo en Ajustes > Privacidad > Cámara)")
        }
    }

    func updateBattery(deviceID id: String, level: Int, charging: Bool) {
        guard id == deviceID else { return }
        withAnimation(.spring(response: 0.4)) {
            model.battery = level
            model.charging = charging
        }
    }

    /// Cierra si la que se desconecta es la cámara que enseñamos.
    func deviceDisconnected(_ id: String) {
        if id == deviceID { close() }
    }

    func close() {
        guard deviceID != nil else { return }
        deviceID = nil
        device = nil
        checkTimer?.invalidate()
        checkTimer = nil
        ownerPID = nil
        withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { model.shown = false }
        stopSession()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.deviceID == nil else { return }
            self.panel?.orderOut(nil)
            self.model.live = false
            self.model.minimized = false
        }
        Trace.log("vista previa cerrada")
    }

    // MARK: - Abrir, minimizar

    private func open(_ device: AVCaptureDevice) {
        deviceID = device.uniqueID
        self.device = device
        var name = device.localizedName
        for prefix in ["Cámara de ", "Cámara del ", "Camera of "] where name.hasPrefix(prefix) { name = String(name.dropFirst(prefix.count)) }
        model.name = name
        model.symbol = device.modelID.lowercased().hasPrefix("iphone") ? "iphone" : Symbols.first(["web.camera", "video"])
        if let b = batteryProvider?(device.uniqueID) {
            model.battery = b.level
            model.charging = b.charging
        } else {
            model.battery = nil
            model.charging = false
        }
        model.minimized = false
        model.live = false
        startSession()

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let screen = Self.screenUnderMouse().visibleFrame
        layout(anchorTopRight: NSPoint(x: screen.maxX - Self.screenGap, y: screen.maxY), animate: false)
        model.shown = false
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { self.model.shown = true }
        }
        Trace.log("vista previa: \(name)" + (ownerName.map { " (la usa \($0))" } ?? ""))
        scheduleChecks()
    }

    private func setMinimized(_ minimized: Bool) {
        guard deviceID != nil, model.minimized != minimized else { return }
        let anchor = topRight()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { model.minimized = minimized }
        layout(anchorTopRight: anchor, animate: false)
        // Minimizada no hace falta la imagen: soltamos la cámara (la otra app la sigue usando).
        if minimized { stopSession() } else { startSession() }
        scheduleChecks()
    }

    /// ¿Sigue la otra app usando la cámara? Sin cortar nunca la imagen:
    /// - minimizada no usamos la cámara, así que basta con mirar si sigue en uso;
    /// - abierta, nos fiamos de lo que diga macOS ("en uso por otra app") y de si la app se cierra.
    private func scheduleChecks() {
        checkTimer?.invalidate()
        guard autoClose else { return }
        checkTimer = Timer.scheduledTimer(withTimeInterval: model.minimized ? 2 : 1, repeats: true) { [weak self] _ in
            guard let self, let uid = self.deviceID else { return }
            if self.model.minimized {
                if !CameraUsage.isRunning(uid: uid) {
                    Trace.log("la otra app dejó de usar la cámara")
                    self.close()
                }
            } else if let device = self.device {
                let other = device.isInUseByAnotherApplication
                if other, !self.sawOtherApp {
                    self.sawOtherApp = true
                    Trace.log("macOS indica que otra app usa la cámara")
                } else if !other, self.sawOtherApp {
                    Trace.log("la otra app dejó de usar la cámara")
                    self.close()
                }
            }
        }
    }

    // MARK: - Sesión de captura

    private func startSession() {
        guard let device else { return }
        sessionQueue.async { [weak self, session] in
            guard let self else { return }
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) { session.addInput(input) }
            session.sessionPreset = .high
            session.commitConfiguration()
            session.startRunning()
            DispatchQueue.main.async {
                withAnimation(.easeOut(duration: 0.4)) { self.model.live = session.isRunning }
            }
        }
    }

    private func stopSession() {
        sessionQueue.async { [session] in
            session.stopRunning()
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            session.commitConfiguration()
        }
    }

    // MARK: - Ventana: tamaño, posición, arrastres

    static func cardHeight(width: CGFloat) -> CGFloat {
        12 + 32 + 10 + (width - 24) * 9 / 16 + 12
    }

    private var contentSize: NSSize {
        model.minimized ? NSSize(width: Self.bubble, height: Self.bubble)
                        : NSSize(width: model.width, height: Self.cardHeight(width: model.width))
    }

    /// Esquina superior derecha de la tarjeta (no de la ventana, que es más grande por la sombra).
    private func topRight() -> NSPoint {
        guard let f = panel?.frame else { return .zero }
        return NSPoint(x: f.maxX - Self.margin.right, y: f.maxY - Self.margin.top)
    }

    /// Coloca la tarjeta con su esquina superior derecha en `anchor` (crece hacia la izquierda y hacia abajo).
    private func layout(anchorTopRight anchor: NSPoint, animate: Bool) {
        guard let panel else { return }
        let m = Self.margin
        let size = NSSize(width: contentSize.width + m.left + m.right, height: contentSize.height + m.top + m.bottom)
        panel.setFrame(NSRect(x: anchor.x + m.right - size.width, y: anchor.y + m.top - size.height,
                              width: size.width, height: size.height),
                       display: true, animate: animate)
    }

    private func beginDrag() {
        dragStartMouse = NSEvent.mouseLocation
        dragStartFrame = panel?.frame ?? .zero
        dragStartWidth = model.width
    }

    private func moveDrag() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        panel.setFrameOrigin(NSPoint(x: dragStartFrame.minX + mouse.x - dragStartMouse.x,
                                     y: dragStartFrame.minY + mouse.y - dragStartMouse.y))
    }

    /// Tirador en la esquina inferior izquierda: hacia fuera agranda, hacia dentro achica (mantiene 16:9).
    private func resizeDrag() {
        let mouse = NSEvent.mouseLocation
        let dx = dragStartMouse.x - mouse.x            // a la izquierda: más ancho
        let dy = (dragStartMouse.y - mouse.y) * 16 / 9 // hacia abajo: más alto
        let delta = abs(dx) > abs(dy) ? dx : dy
        model.width = min(Self.maxWidth, max(Self.minWidth, dragStartWidth + delta))
        layout(anchorTopRight: NSPoint(x: dragStartFrame.maxX - Self.margin.right, y: dragStartFrame.maxY - Self.margin.top),
               animate: false)
    }

    private func makePanel() -> OverlayPanel {
        let panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)
        let host = ClickThroughHostingView(rootView: CameraPreviewView(model: model, session: session))
        host.frame = panel.contentView?.bounds ?? .zero
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        return panel
    }

    private static func screenUnderMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
}

// MARK: - Vista

struct CameraPreviewView: View {
    @ObservedObject var model: CameraPreviewModel
    let session: AVCaptureSession

    private let accent = Transport.continuity.accent

    var body: some View {
        Group {
            if model.minimized { bubble } else { card }
        }
        .offset(x: model.shown ? 0 : model.width + 60)
        .opacity(model.shown ? 1 : 0)
        .padding(.top, CameraPreviewController.margin.top)
        .padding(.trailing, CameraPreviewController.margin.right)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    /// Arrastrar desde aquí mueve la ventana.
    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { _ in
                if !model.moving { model.moving = true; model.onMoveBegan() }
                model.onMove()
            }
            .onEnded { _ in model.moving = false }
    }

    // MARK: Abierta

    private var card: some View {
        let width = model.width
        return VStack(alignment: .leading, spacing: 10) {
            header
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.6))
                if !model.live { ProgressView().controlSize(.small).tint(.white) }
                if !Snapshot.active {
                    CameraLayerView(session: session)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .opacity(model.live ? 1 : 0)
                }
            }
            .frame(width: width - 24, height: (width - 24) * 9 / 16)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.8))
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .background(glass(corner: 22))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        .overlay(alignment: .bottomLeading) { resizeGrip }
        .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
        .transition(.scale(scale: 0.3, anchor: .topTrailing).combined(with: .opacity))
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.45), accent.opacity(0.18)], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(accent, lineWidth: 1.5)
                Image(systemName: model.symbol).font(.system(size: 15)).foregroundStyle(.white)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    if model.symbol == "iphone", let apple = Brand.detect(name: "iphone", hint: nil)?.brand {
                        BrandTag(brand: apple, size: 8)
                    }
                    Text(model.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                HStack(spacing: 5) {
                    Circle().fill(model.live ? Color.red : Color.gray).frame(width: 6, height: 6)
                    Text(model.live ? "En directo" : "Conectando…")
                    if let level = model.battery {
                        MiniBattery(level: level, label: nil).fixedSize().padding(.leading, 4)
                        if model.charging { Image(systemName: "bolt.fill").foregroundStyle(.yellow) }
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 4)
            headerButton("minus.circle.fill", help: "Minimizar", action: model.onMinimize)
            headerButton("xmark.circle.fill", help: "Cerrar vista previa", action: model.onClose)
        }
        .contentShape(Rectangle())
        .gesture(moveGesture)
    }

    private func headerButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white.opacity(0.85), .white.opacity(0.15))
            .contentShape(Circle())
            .onTapGesture(perform: action)
            .help(help)
    }

    /// Tirador para cambiar el tamaño (esquina inferior izquierda).
    private var resizeGrip: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white.opacity(0.55))
            .frame(width: 22, height: 22)
            .background(Circle().fill(Color.black.opacity(0.35)))
            .padding(6)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { _ in
                        if !model.resizing { model.resizing = true; model.onResizeBegan() }
                        model.onResize()
                    }
                    .onEnded { _ in model.resizing = false }
            )
            .help("Arrastra para cambiar el tamaño")
    }

    // MARK: Minimizada: solo un botón de cámara

    private var bubble: some View {
        let size = CameraPreviewController.bubble
        return ZStack {
            glass(corner: size / 2)
            Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
            // La batería del iPhone, como anillo alrededor del botón.
            if let level = model.battery {
                Circle()
                    .trim(from: 0, to: CGFloat(level) / 100)
                    .stroke(level <= 20 ? Color.red : Color.green, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
            }
            Image(systemName: Symbols.first(["video.fill", "camera.fill"]))
                .font(.system(size: 19))
                .foregroundStyle(.white)
            Circle().fill(Color.red).frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.4), lineWidth: 1))
                .offset(x: 15, y: -15)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .contentShape(Circle())
        .onTapGesture(perform: model.onExpand)
        .gesture(moveGesture)
        .help("Mostrar la vista previa" + (model.battery.map { " · iPhone al \($0) %" } ?? ""))
        .transition(.scale(scale: 0.3, anchor: .topTrailing).combined(with: .opacity))
    }

    @ViewBuilder private func glass(corner: CGFloat) -> some View {
        ZStack {
            if Snapshot.active {
                RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Color(white: 0.15).opacity(0.88))
            } else {
                VisualEffectBackground(cornerRadius: corner)
            }
            RadialGradient(colors: [accent.opacity(0.22), .clear], center: UnitPoint(x: 0.08, y: 0.1),
                           startRadius: 4, endRadius: 220)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
    }
}

/// La imagen de la cámara (capa de AVFoundation).
struct CameraLayerView: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer = layer
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
