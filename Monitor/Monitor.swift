import Foundation
import DeviceActivity
import ManagedSettings
import UserNotifications

/// Wird von iOS aufgerufen (eigener Prozess), auch wenn die App nicht läuft.
class Monitor: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        Sperre.aus()   // neuer Tag: wieder frei
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        Sperre.aus()
    }

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        if event.rawValue.hasPrefix("s"), let m = Int(event.rawValue.dropFirst()) {
            stufeMelden(m)
        } else if event == Sperre.warnEvent {
            hinweis("Noch 10 Minuten", "Deine Bildschirmzeit für heute ist bald aufgebraucht.")
            melden("warnung")
        } else if event == Sperre.limitEvent {
            Sperre.an()
            hinweis("Bildschirmzeit aufgebraucht", "Für heute ist Schluss. Morgen geht es wieder.")
            melden("limit")
        }
    }

    private func stufeMelden(_ minuten: Int) {
        let sem = DispatchSemaphore(value: 0)
        Task {
            await Server.senden(["_type": "kz_nutzung", "minuten": minuten, "tst": Int(Date().timeIntervalSince1970),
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
