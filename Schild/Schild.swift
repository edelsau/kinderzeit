import Foundation
import ManagedSettings
import ManagedSettingsUI
import UIKit

/// Aussehen des Sperrbildschirms nach dem Tageslimit.
class Schild: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration { bauen() }
    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration { bauen() }
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration { bauen() }
    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration { bauen() }

    private func bauen() -> ShieldConfiguration {
        var text = "Für heute ist Schluss. Hast du mehr Zeit bekommen? Dann tippe auf „Freigabe prüfen“."
        if let p = Ablage.letztePruefung, Date().timeIntervalSince(p) < 120 {
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            text = Ablage.pruefungOk ? "Um \(f.string(from: p)) Uhr geprüft: noch keine Freigabe da."
                                     : "Keine Verbindung zum Server. Bist du im Internet?"
        }
        return ShieldConfiguration(
            backgroundBlurStyle: .systemThickMaterial,
            icon: UIImage(systemName: "hourglass"),
            title: ShieldConfiguration.Label(text: "Bildschirmzeit aufgebraucht", color: .label),
            subtitle: ShieldConfiguration.Label(text: text, color: .secondaryLabel),
            primaryButtonLabel: ShieldConfiguration.Label(text: "OK", color: .white),
            primaryButtonBackgroundColor: .systemBlue,
            secondaryButtonLabel: ShieldConfiguration.Label(text: "Freigabe prüfen", color: .systemBlue))
    }
}
