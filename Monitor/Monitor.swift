import Foundation
import DeviceActivity
import ManagedSettings
import UserNotifications

/// Wird von iOS aufgerufen (eigener Prozess), auch wenn die App nicht läuft.
class Monitor: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        if activity == Sperre.ortungWecker { return }
        Sperre.aus()   // neuer Tag: wieder frei
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        if activity == Sperre.ortungWecker { ortungAn(); return }
        Sperre.aus()
    }

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        if event.rawValue.hasPrefix("s"), let m = Int(event.rawValue.dropFirst()) {
            stufeMelden(m)
        } else if event.rawValue.hasPrefix("warnung") {
            if let m = Int(event.rawValue.dropFirst("warnung".count)), !Sperre.giltNoch(limit: m) { return }
            hinweis("Noch 10 Minuten", "Deine Bildschirmzeit für heute ist bald aufgebraucht.")
            melden("warnung")
        } else if event.rawValue.hasPrefix("limit") {
            // Kommt das Ereignis noch vom alten Plan, obwohl schon mehr Zeit freigegeben ist: nicht sperren.
            if let m = Int(event.rawValue.dropFirst("limit".count)), !Sperre.giltNoch(limit: m) { return }
            Sperre.an()
            hinweis("Bildschirmzeit aufgebraucht", "Für heute ist Schluss. Morgen geht es wieder.")
            melden("limit")
        }
    }

    /// Ende der Ortungspause: Die Ortung selbst kann nur die App starten. Der Server weckt sie daraufhin per Push.
    private func ortungAn() {
        guard !Ablage.ortungAus else { return }   // wurde inzwischen verlängert
        let sem = DispatchSemaphore(value: 0)
        Task {
            await Server.senden(["_type": "kz_ort_wecker", "tst": Int(Date().timeIntervalSince1970)])
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 15)
    }

    private func stufeMelden(_ minuten: Int) {
        let tst = Int(Date().timeIntervalSince1970)
        Ablage.nutzungMerken(minuten, tst: tst)   // erst festhalten: geht der Versand schief, wird beim nächsten Kontakt nachgereicht
        let sem = DispatchSemaphore(value: 0)
        Task {
            await Server.senden(["_type": "kz_nutzung", "minuten": minuten, "tst": tst,
                                 "limit": Ablage.limitHeute])
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 15)
    }

    private func hinweis(_ titel: String, _ text: String) {
        let c = UNMutableNotificationContent()
        c.title = titel
        c.body = text
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: titel, content: c, trigger: nil))
    }

    private func melden(_ was: String) {
        let sem = DispatchSemaphore(value: 0)
        Task {
            await Server.senden(["_type": "kz_limit", "event": was, "tst": Int(Date().timeIntervalSince1970),
                                 "minuten": Ablage.limitHeute])
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 15)
    }
}
