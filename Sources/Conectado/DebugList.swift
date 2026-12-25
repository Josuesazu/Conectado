import Foundation
import IOBluetooth

/// `Conectado --list`: imprime cómo vería la app los dispositivos conectados ahora mismo.
enum DebugList {
    nonisolated(unsafe) static var enabled = false

    static func print(_ transport: String, _ name: String, _ symbol: String, _ battery: Battery?) {
        var line = "[\(transport)] \(name)  — icono: \(symbol)"
        if let b = battery, !b.isEmpty {
            let parts = [b.left.map { "izq \($0)%" }, b.right.map { "der \($0)%" },
                         b.caseLevel.map { "estuche \($0)%" }, b.main.map { "\($0)%" }].compactMap { $0 }
            line += "  — batería: " + parts.joined(separator: ", ")
        }
        Swift.print(line)
    }

    static func run() {
        enabled = true
        setvbuf(stdout, nil, _IOLBF, 0)
        Swift.print("Dispositivos detectados:")
        let usb = USBMonitor()
        usb.start()
        for device in (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []) where device.isConnected() {
            if BluetoothMonitor.isContinuityDevice(device) {
                Swift.print("[Bluetooth] \(device.name ?? "?")  — ignorado (Handoff/Continuidad)")
                continue
            }
            let details = device.addressString.map { BatteryReader.readDetails(address: $0) }
            let name = details?.name ?? device.name ?? "?"
            print("Bluetooth", name, Symbols.bluetooth(name: name, major: device.deviceClassMajor, minor: device.deviceClassMinor), details?.battery)
        }
        let logi = LogitechMonitor()
        logi.start()
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        withExtendedLifetime((usb, logi)) {}
    }
}
