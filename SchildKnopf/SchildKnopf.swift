import Foundation
import ManagedSettings

/// Knöpfe auf dem Sperrbildschirm einer App: „OK“ schließt, „Freigabe prüfen“ fragt sofort beim Server nach.
class SchildKnopf: ShieldActionDelegate {
    override func handle(action: ShieldAction, for application: ApplicationToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) { bearbeiten(action, completionHandler) }
    override func handle(action: ShieldAction, for webDomain: WebDomainToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) { bearbeiten(action, completionHandler) }
    override func handle(action: ShieldAction, for category: ActivityCategoryToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) { bearbeiten(action, completionHandler) }

    private func bearbeiten(_ action: ShieldAction, _ fertig: @escaping (ShieldActionResponse) -> Void) {
        guard action == .secondaryButtonPressed else { fertig(.close); return }
        Task {
            Server.weg = "knopf"
            Ablage.pruefungOk = await Server.konfigHolen(timeout: 10)
            Ablage.letztePruefung = Date()
            fertig(.defer)   // Anzeige neu aufbauen; ist die Sperre weg, verschwindet sie von selbst
        }
    }
}
