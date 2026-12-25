import Foundation
import Intents

/// Modo No molestar / Concentración: si está activo, los avisos salen como notificación discreta y sin sonido.
final class FocusMonitor {
    /// `--force-focus`: actúa como si No molestar estuviera activo (para probar).
    private let forced = CommandLine.arguments.contains("--force-focus")

    func start() {
        INFocusStatusCenter.default.requestAuthorization { status in
            Trace.log("Concentración: permiso \(status == .authorized ? "concedido" : "no concedido (\(status.rawValue))")")
        }
    }

    /// ¿Está activo No molestar (o cualquier modo de Concentración)?
    var isFocused: Bool {
        if forced { return true }
        return INFocusStatusCenter.default.focusStatus.isFocused ?? false
    }
}
