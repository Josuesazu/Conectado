import AppKit
import SwiftUI
import AVFoundation

/// `Conectado --snapshot <carpeta>`: renderiza las vistas en su estado final a PNG (para revisar el diseño).
@MainActor enum Snapshot {
    nonisolated(unsafe) static var active = false

    static func run(to dir: String) {
        active = true
        let url = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        func done(ring: CGFloat = 1) -> AnimState {
            let a = AnimState()
            a.iconIn = true; a.ring = ring; a.badge = true; a.glow = true; a.textIn = true; a.batteryFill = 1
            return a
        }
        let airpods = DeviceEvent(deviceKey: "a", name: "AirPods Pro", symbol: Symbols.first(["airpods.pro", "airpodspro", "airpods"]),
                                  transport: .bluetooth, connected: true, battery: Battery(left: 92, right: 88, caseLevel: 64))
        let usb = DeviceEvent(deviceKey: "u", name: "SanDisk Extreme", symbol: Symbols.first(["externaldrive.fill", "externaldrive"]),
                              transport: .usb, connected: true)
        let off = DeviceEvent(deviceKey: "m", name: "MX Master 3S", symbol: "computermouse", transport: .bluetooth, connected: false)

        let mouse = DeviceEvent(deviceKey: "g502", name: "Logitech G502 Lightspeed Mouse", symbol: "computermouse",
                                transport: .wireless, connected: true, battery: Battery(main: 55))
        let keyboard = DeviceEvent(deviceKey: "g513", name: "Logitech G513 Keyboard", symbol: "keyboard",
                                   transport: .usb, connected: true)
        var myAirPods = airpods
        myAirPods.name = "AirPods Pro de Josu"
        myAirPods.battery = Battery(left: 77, right: 87, caseLevel: 40)
        var low10 = mouse; low10.battery = Battery(main: 10); low10.lowBattery = 10
        var low5 = mouse; low5.battery = Battery(main: 5); low5.lowBattery = 5
        var lowPods = myAirPods; lowPods.battery = Battery(left: 8, right: 34, caseLevel: 60)
        lowPods.lowBattery = 8; lowPods.lowBatteryPart = "Auricular izquierdo"
        func full() -> AnimState { let a = done(); a.stackIn = 4; a.rowsIn = 6; return a }
        let hub = DeviceEvent.group([
            DeviceEvent(deviceKey: "d", name: "Monitor 27\u{2033}", symbol: "display", transport: .display, connected: true),
            keyboard,
            DeviceEvent(deviceKey: "h", name: "Logitech G435 Gaming Headset", symbol: "headphones", transport: .usb, connected: true),
            mouse,
            DeviceEvent(deviceKey: "sd", name: "Lector de tarjetas", symbol: Symbols.first(["sdcard.fill", "sdcard"]), transport: .usb, connected: true),
        ])
        var hubOff = DeviceEvent.group(hub.members.map { var m = $0; m.connected = false; m.battery = Battery(); return m })
        hubOff.refreshGroupTitle()
        func banner(_ e: DeviceEvent) -> AnyView {
            AnyView(BannerView(event: e, shown: true, anim: full()).padding(20).environment(\.colorScheme, .dark))
        }
        var unlock = DeviceEvent(deviceKey: "mac", name: "MacBook Pro", symbol: "laptopcomputer", transport: .system,
                                 connected: true, battery: Battery(main: 91))
        unlock.customStatus = "Casa_5G · Cargando"
        unlock.customStatusSymbol = "wifi"
        // Con un Dock de mentira a la izquierda, para ver cómo encaja.
        func dock(_ e: DeviceEvent) -> AnyView {
            AnyView(HStack(spacing: 0) {
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.25)).frame(width: 45, height: 45) }
                    Image(systemName: "trash").font(.system(size: 26)).foregroundStyle(.white).frame(width: 45, height: 45)
                }
                .padding(7).background(RoundedRectangle(cornerRadius: 21).fill(Color(white: 0.15).opacity(0.7)))
                DockView(event: e, shown: true, anim: full(), height: 59,
                         width: DockView.fittingWidth(for: e, height: 59, available: 700))
            })
        }
        let views: [(String, AnyView)] = [
            ("dock-raton", dock(mouse)),
            ("dock-airpods", dock(myAirPods)),
            ("dock-lista", dock(hub)),
            ("dock-aviso", dock(low10)),
            ("notif-raton", banner(mouse)),
            ("notif-airpods", banner(myAirPods)),
            ("notif-lista", banner(hub)),
            ("notif-aviso", banner(low10)),
            ("notif-desconectado", banner(off)),
            ("desbloqueo-tarjeta", AnyView(CardView(event: unlock, shown: true, anim: done()))),
            ("desbloqueo-notif", banner(unlock)),
            ("marca-raton", AnyView(CardView(event: mouse, shown: true, anim: done()))),
            ("marca-notif-raton", banner(mouse)),
            ("marca-notif-monitor", banner({ var m = DeviceEvent(deviceKey: "mon", name: "Monitor 27\u{2033}", symbol: "display", transport: .display, connected: true); m.brandHint = "ASUS"; return m }())),
            ("marca-lista", AnyView(GroupCardView(event: hub, shown: true, anim: full()))),
            ("marca-isla", AnyView(IslandView(event: mouse, shown: true, anim: done(), topInset: 32, notchWidth: 180, hasNotch: true))),
            ("camara-vista", AnyView({ let m = CameraPreviewModel(); m.name = "iPhone de Josu"; m.symbol = "iphone"; m.battery = 44; m.live = true; m.shown = true; return CameraPreviewView(model: m, session: AVCaptureSession()).frame(width: 400, height: 300) }())),
            ("camara-mini", AnyView({ let m = CameraPreviewModel(); m.battery = 44; m.live = true; m.shown = true; m.minimized = true; return CameraPreviewView(model: m, session: AVCaptureSession()).frame(width: 100, height: 100) }())),
            ("discreta-raton", AnyView(BannerView(event: mouse, shown: true, anim: full(), sober: true).padding(20))),
            ("discreta-aviso", AnyView(BannerView(event: low10, shown: true, anim: full(), sober: true).padding(20))),
            ("notif-aviso-airpods", banner(lowPods)),
            ("notif-teclado", banner(keyboard)),
            ("lista-hub", AnyView(GroupCardView(event: hub, shown: true, anim: full()))),
            ("lista-hub-desconectado", AnyView(GroupCardView(event: hubOff, shown: true, anim: full()))),
            ("lista-isla", AnyView(IslandView(event: hub, shown: true, anim: done(), topInset: 32, notchWidth: 180, hasNotch: true))),
            ("aviso-10", AnyView(CardView(event: low10, shown: true, anim: done(ring: 0.1)))),
            ("aviso-5", AnyView(CardView(event: low5, shown: true, anim: done(ring: 0.05)))),
            ("aviso-airpods", AnyView(CardView(event: lowPods, shown: true, anim: done(ring: 0.08)))),
            ("aviso-isla", AnyView(IslandView(event: low10, shown: true, anim: done(), topInset: 32, notchWidth: 180, hasNotch: true))),
            ("mis-airpods", AnyView(CardView(event: myAirPods, shown: true, anim: done()))),
            ("mi-raton", AnyView(CardView(event: mouse, shown: true, anim: done()))),
            ("mi-teclado", AnyView(CardView(event: keyboard, shown: true, anim: done()))),
            ("card-airpods", AnyView(CardView(event: airpods, shown: true, anim: done()))),
            ("card-usb", AnyView(CardView(event: usb, shown: true, anim: done()))),
            ("card-off", AnyView(CardView(event: off, shown: true, anim: done()))),
            ("island-airpods", AnyView(IslandView(event: airpods, shown: true, anim: done(), topInset: 32, notchWidth: 180, hasNotch: true))),
            ("island-usb", AnyView(IslandView(event: usb, shown: true, anim: done(), topInset: 32, notchWidth: 180, hasNotch: true))),
        ]
        for (name, view) in views {
            let renderer = ImageRenderer(content: view.padding(30).background(Color(red: 0.25, green: 0.3, blue: 0.4)).environment(\.colorScheme, .dark))
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: url.appendingPathComponent("\(name).png"))
            }
        }
    }
}
