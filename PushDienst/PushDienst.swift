import Foundation
import UserNotifications

/// Läuft bei jeder Push-Nachricht vom Server, auch wenn Kinderzeit beendet wurde: holt sofort die Freigabe.
class PushDienst: UNNotificationServiceExtension {
    private var fertig: ((UNNotificationContent) -> Void)?
    private var inhalt: UNNotificationContent?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        fertig = contentHandler
        inhalt = request.content
        Task {
            Server.weg = "push"
            await Server.konfigHolen()
            self.abliefern()
        }
    }

    override func serviceExtensionTimeWillExpire() { abliefern() }

    private func abliefern() {
        DispatchQueue.main.async {
            if let f = self.fertig, let i = self.inhalt { self.fertig = nil; f(i) }
        }
    }
}
