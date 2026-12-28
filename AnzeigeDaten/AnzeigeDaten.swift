import ActivityKit
import Foundation

/// Inhalt der Live-Aktivität „Restzeit“. Wird vom Server per Push gestartet und aktualisiert
/// (ipad-steuerung: anzeige_pruefen). Feldnamen müssen mit dem Server übereinstimmen.
struct AnzeigeDaten: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Schluss nach der Uhr, Sekunden seit 1970; 0 = keine feste Uhrzeit
        var bis: Double
        /// Rest vom Tageslimit in Minuten (nur in Stufen bekannt); -1 = kein Limit
        var rest: Int
        /// true: rückwärts laufende Uhr bis `bis`; false: „ca. rest Min.“
        var uhr: Bool

        var ende: Date? { bis > 0 ? Date(timeIntervalSince1970: bis) : nil }
        var restText: String {
            rest < 60 ? "\(max(0, rest)) Min." : (rest % 60 == 0 ? "\(rest / 60) Std." : "\(rest / 60):" + String(format: "%02d", rest % 60) + " Std.")
        }
        var schlussText: String? {
            guard let e = ende else { return nil }
            return "Schluss um " + e.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "de_DE"))) + " Uhr"
        }
    }
    var name: String
}
