import Foundation
import IOKit
import IOKit.usb

/// Escucha conexiones y desconexiones de dispositivos USB con notificaciones de IOKit.
final class USBMonitor {
    var onEvent: ((DeviceEvent) -> Void)?

    private var port: IONotificationPortRef?
    private var addIter: io_iterator_t = 0
    private var removeIter: io_iterator_t = 0
    private var known: [UInt64: (name: String, symbol: String)] = [:]
    private var terminated: Set<UInt64> = []

    /// Dispositivos USB conectados ahora mismo (para "Mostrar mis dispositivos").
    var connectedDevices: [DeviceEvent] {
        known.sorted { $0.key < $1.key }.map {
            DeviceEvent(deviceKey: "usb:\($0.key)", name: $0.value.name, symbol: $0.value.symbol, transport: .usb, connected: true)
        }
    }

    func start() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        let source = IONotificationPortGetRunLoopSource(port).takeUnretainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)

        let ctx = Unmanaged.passUnretained(self).toOpaque()

        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("IOUSBHostDevice"), { ctx, iter in
            Unmanaged<USBMonitor>.fromOpaque(ctx!).takeUnretainedValue().drainAdded(iter, notify: true)
        }, ctx, &addIter)
        drainAdded(addIter, notify: false) // dispositivos ya conectados: se registran sin animación

        IOServiceAddMatchingNotification(port, kIOTerminatedNotification, IOServiceMatching("IOUSBHostDevice"), { ctx, iter in
            Unmanaged<USBMonitor>.fromOpaque(ctx!).takeUnretainedValue().drainRemoved(iter, notify: true)
        }, ctx, &removeIter)
        drainRemoved(removeIter, notify: false)
    }

    private func drainAdded(_ iter: io_iterator_t, notify: Bool) {
        var service = IOIteratorNext(iter)
        while service != 0 {
            let id = Self.entryID(service)
            if notify {
                // Esperamos un momento a que se enumeren las interfaces (para elegir mejor el icono).
                let s = service
                IOObjectRetain(s)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                    self?.inspect(s, id: id, notify: true)
                    IOObjectRelease(s)
                }
            } else {
                inspect(service, id: id, notify: false)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iter)
        }
    }

    private func drainRemoved(_ iter: io_iterator_t, notify: Bool) {
        var service = IOIteratorNext(iter)
        while service != 0 {
            let id = Self.entryID(service)
            if let info = known.removeValue(forKey: id) {
                if notify {
                    onEvent?(DeviceEvent(deviceKey: "usb:\(id)", name: info.name, symbol: info.symbol,
                                         transport: .usb, connected: false))
                }
            } else {
                terminated.insert(id) // se desconectó antes de que lo inspeccionáramos
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iter)
        }
    }

    private func inspect(_ service: io_object_t, id: UInt64, notify: Bool, attempt: Int = 0) {
        if terminated.remove(id) != nil { return }

        let deviceClass: Int = Self.prop(service, "bDeviceClass") ?? 0
        if deviceClass == 9 { return } // hubs

        let product: String? = Self.prop(service, "USB Product Name") ?? Self.prop(service, "kUSBProductString")
        let vendor: String? = Self.prop(service, "USB Vendor Name") ?? Self.prop(service, "kUSBVendorString")
        let rawName = product ?? Self.registryName(service) ?? ""

        let lower = rawName.lowercased()
        let ignored = ["hub", "billboard", "internal", "built-in", "host controller", "bluetooth usb", "pd3.0", "usb-c device"]
        if ignored.contains(where: { lower.contains($0) }) { return }
        if deviceClass == 17 || deviceClass == 254 { return } // billboard / específico de aplicación

        // Los receptores Logitech los gestiona LogitechMonitor (que sabe el nombre real del ratón/teclado).
        let vendorID: Int = Self.prop(service, "idVendor") ?? 0
        if (vendorID == 0x046D || vendor?.lowercased() == "logitech") && lower.contains("receiver") { return }

        let interfaces = Self.interfaces(of: service)
        let classes = Set(interfaces.map { $0.0 })
        var name: String
        var customSymbol: String?

        if classes.contains(1), let audioName = Self.coreAudioName(for: service, vendorID: vendorID) {
            // Audio USB: el nombre bueno lo tiene CoreAudio ("G435 … Headset"), no el chip del receptor.
            name = Naming.friendly(Naming.cleanAudioName(audioName), vendor: vendor)
        } else if classes.contains(1) && notify && attempt == 0 {
            // El motor de audio tarda un poco más en aparecer: reintentamos una vez.
            IOObjectRetain(service)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.inspect(service, id: id, notify: notify, attempt: 1)
                IOObjectRelease(service)
            }
            return
        } else if classes.contains(8) && (rawName.isEmpty || Naming.isGeneric(rawName) || rawName.lowercased().contains("reader")) {
            // Almacenamiento genérico: ¿lector de tarjetas vacío o unidad con algo dentro?
            if let bytes = Self.mediaSize(of: service) {
                name = "Unidad USB de \(Naming.capacity(bytes))"
            } else {
                name = "Lector de tarjetas"
                customSymbol = Symbols.first(["sdcard.fill", "sdcard", "externaldrive"])
            }
        } else if rawName.isEmpty || Naming.isGeneric(rawName) {
            name = Naming.kindName(interfaces: interfaces)
        } else {
            name = Naming.friendly(rawName, vendor: vendor)
        }

        let symbol = customSymbol ?? Symbols.usb(name: name, interfaces: interfaces)
        known[id] = (name, symbol)
        if DebugList.enabled { DebugList.print("USB", name, symbol, nil) }

        if notify {
            onEvent?(DeviceEvent(deviceKey: "usb:\(id)", name: name, symbol: symbol, transport: .usb, connected: true))
        }
    }

    // MARK: - IOKit helpers

    static func prop<T>(_ entry: io_object_t, _ key: String) -> T? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? T
    }

    private static func entryID(_ entry: io_object_t) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(entry, &id)
        return id
    }

    private static func registryName(_ entry: io_object_t) -> String? {
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: 128)
        defer { buffer.deallocate() }
        guard IORegistryEntryGetName(entry, buffer) == KERN_SUCCESS else { return nil }
        return String(cString: buffer)
    }

    /// Busca el dispositivo de CoreAudio que corresponde a este USB (su UID incluye el número de serie
    /// y su "model UID" incluye vid:pid en hexadecimal).
    private static func coreAudioName(for service: io_object_t, vendorID: Int) -> String? {
        let serial: String? = prop(service, "USB Serial Number") ?? prop(service, "kUSBSerialNumberString")
        let productID: Int = prop(service, "idProduct") ?? 0
        let vidpid = String(format: "%04x:%04x", vendorID, productID)
        let devices = AudioDevices.all()
        if let serial, !serial.isEmpty, let match = devices.first(where: { $0.uid.contains(":\(serial):") }) {
            return match.name
        }
        return devices.first(where: { $0.model.lowercased().hasSuffix(vidpid) })?.name
    }

    /// Tamaño del medio (disco / tarjeta) dentro del dispositivo, si hay uno.
    private static func mediaSize(of service: io_object_t) -> Int64? {
        var iter: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(service, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iter) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iter) }
        var child = IOIteratorNext(iter)
        while child != 0 {
            defer { IOObjectRelease(child) }
            if IOObjectConformsTo(child, "IOMedia") != 0, (prop(child, "Whole") as Bool?) == true,
               let size: Int64 = prop(child, "Size"), size > 0 {
                return size
            }
            child = IOIteratorNext(iter)
        }
        return nil
    }

    private static func interfaces(of service: io_object_t) -> [(Int, Int, Int)] {
        var result: [(Int, Int, Int)] = []
        var iter: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(service, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iter) == KERN_SUCCESS else {
            return result
        }
        var child = IOIteratorNext(iter)
        while child != 0 {
            if let cls: Int = prop(child, "bInterfaceClass") {
                result.append((cls, prop(child, "bInterfaceSubClass") ?? 0, prop(child, "bInterfaceProtocol") ?? 0))
            }
            IOObjectRelease(child)
            child = IOIteratorNext(iter)
        }
        IOObjectRelease(iter)
        return result
    }
}
