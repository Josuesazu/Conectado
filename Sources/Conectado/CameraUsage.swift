import CoreMediaIO
import Foundation

/// ¿Qué cámaras se están usando ahora mismo (en cualquier app)? Vía CoreMediaIO.
enum CameraUsage {
    private static func address<A: BinaryInteger, B: BinaryInteger, C: BinaryInteger>(
        _ selector: A, scope: B = UInt32(kCMIOObjectPropertyScopeGlobal),
        element: C = UInt32(kCMIOObjectPropertyElementMain)) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(scope),
                                  mElement: CMIOObjectPropertyElement(element))
    }

    private static func deviceIDs() -> [CMIOObjectID] {
        var addr = address(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size) == 0, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &ids) == 0 else { return [] }
        return ids
    }

    private static func uid(_ id: CMIOObjectID) -> String? {
        var addr = address(kCMIODevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<CFString?>.size), &used, &value) == 0 else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func isRunning(_ id: CMIOObjectID) -> Bool {
        var addr = address(kCMIODevicePropertyDeviceIsRunningSomewhere,
                           scope: kCMIOObjectPropertyScopeWildcard, element: kCMIOObjectPropertyElementWildcard)
        var value: UInt32 = 0
        var used: UInt32 = 0
        CMIOObjectGetPropertyData(id, &addr, 0, nil, 4, &used, &value)
        return value != 0
    }

    /// UID de cada cámara → si está en uso.
    static func states() -> [String: Bool] {
        var result: [String: Bool] = [:]
        for id in deviceIDs() { if let uid = uid(id) { result[uid] = isRunning(id) } }
        return result
    }

    static func isRunning(uid: String) -> Bool { states()[uid] ?? false }
}
