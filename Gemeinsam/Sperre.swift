import Foundation
import FamilyControls
import ManagedSettings
import DeviceActivity

/// Tageslimit: Pro Wochentag eine Überwachung von 0:00 bis 23:59.
/// Ist das Limit erreicht, ruft iOS die Monitor-Erweiterung auf, und die sperrt die ausgewählten Apps bis Mitternacht.
enum Sperre {
    static let store = ManagedSettingsStore(named: ManagedSettingsStore.Name("tageslimit"))
    /// Der Name enthält die geplanten Minuten ("limit120"), damit die Monitor-Erweiterung veraltete Ereignisse erkennt.
    static func limitEvent(_ minuten: Int) -> DeviceActivityEvent.Name { DeviceActivityEvent.Name("limit\(minuten)") }
    static func warnEvent(_ limit: Int) -> DeviceActivityEvent.Name { DeviceActivityEvent.Name("warnung\(limit)") }

    /// Gilt das geplante Limit noch? Nein, wenn die Eltern inzwischen mehr Zeit oder „ohne Limit“ gegeben haben.
    static func giltNoch(limit minuten: Int) -> Bool {
        let heute = Ablage.limitHeute   // 0 = heute kein Limit
        return heute > 0 && minuten >= heute
    }
    static let stufe = 15   // Minuten je Nutzungsstufe

    static var auswahlLeer: Bool {
        let a = Ablage.auswahl
        return a.applicationTokens.isEmpty && a.categoryTokens.isEmpty && a.webDomainTokens.isEmpty
    }

    static func an() {
        let a = Ablage.auswahl, e = Ablage.erlaubt
        let kategorien = a.categoryTokens.subtracting(e.categoryTokens)
        let apps = a.applicationTokens.subtracting(e.applicationTokens)
        store.shield.applications = apps.isEmpty ? nil : apps
        store.shield.applicationCategories = kategorien.isEmpty ? nil : .specific(kategorien, except: e.applicationTokens)
        store.shield.webDomainCategories = kategorien.isEmpty ? nil : .specific(kategorien, except: e.webDomainTokens)
        let web = a.webDomainTokens.subtracting(e.webDomainTokens)
        store.shield.webDomains = web.isEmpty ? nil : web
        if Ablage.gesperrtSeit == nil { Ablage.gesperrtSeit = Date() }
    }

    static func aus() {
        store.clearAllSettings()
        Ablage.gesperrtSeit = nil
    }

    // MARK: Sperre vom Server (sofort, ohne auf das MDM-Profil zu warten) – eigener Speicher, damit
    // das Tageslimit und der neue Tag (intervalDidStart → aus()) sie nicht berühren.
    static let handStore = ManagedSettingsStore(named: ManagedSettingsStore.Name("handsperre"))

    /// Setzt oder löst den Schild passend zu Ablage.handsperre. Ohne Bildschirmzeit-Erlaubnis oder Auswahl passiert nichts.
    static func handsperreAnwenden() {
        guard Ablage.handsperre, AuthorizationCenter.shared.authorizationStatus == .approved, !auswahlLeer else {
            handStore.clearAllSettings()
            return
        }
        let a = Ablage.auswahl, e = Ablage.erlaubt
        let kategorien = a.categoryTokens.subtracting(e.categoryTokens)
        let apps = a.applicationTokens.subtracting(e.applicationTokens)
        handStore.shield.applications = apps.isEmpty ? nil : apps
        handStore.shield.applicationCategories = kategorien.isEmpty ? nil : .specific(kategorien, except: e.applicationTokens)
        handStore.shield.webDomainCategories = kategorien.isEmpty ? nil : .specific(kategorien, except: e.webDomainTokens)
        let web = a.webDomainTokens.subtracting(e.webDomainTokens)
        handStore.shield.webDomains = web.isEmpty ? nil : web
    }

    // MARK: Wecker für das Ende der Ortungspause
    static let ortungWecker = DeviceActivityName("ortungan")

    /// iOS ruft am Ende der Pause die Monitor-Erweiterung auf, auch wenn die App nicht läuft.
    /// Der Zeitraum muss mindestens 15 Minuten lang sein, deshalb beginnt er 20 Minuten vor dem Ende (darf schon laufen).
    static func ortungWeckerPlanen() {
        let center = DeviceActivityCenter()
        center.stopMonitoring([ortungWecker])
        guard let ende = Ablage.ortAusBis, ende > Date() else { return }
        let teile: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let plan = DeviceActivitySchedule(
            intervalStart: Calendar.current.dateComponents(teile, from: ende.addingTimeInterval(-20 * 60)),
            intervalEnd: Calendar.current.dateComponents(teile, from: ende.addingTimeInterval(5)),
            repeats: false)
        do {
            try center.startMonitoring(ortungWecker, during: plan)
        } catch {
            Task { await Server.senden(["_type": "kz_fehler", "text": "Ortungs-Wecker: \(error.localizedDescription)"]) }
        }
    }

    /// Plant alle Wochentage neu. Wird aufgerufen, wenn sich Limits oder Auswahl ändern.
    static func planen() {
        let center = DeviceActivityCenter()
        center.stopMonitoring()
        defer { ortungWeckerPlanen() }   // stopMonitoring() hat auch den Wecker gelöscht
        aus()
        guard !auswahlLeer, AuthorizationCenter.shared.authorizationStatus == .approved else { return }
        let a = Ablage.auswahl
        // Jeden Tag überwachen: Nutzungsstufen alle 15 Min. (bis 8 Std.) für die Tageskurve in AgroAktiv,
        // dazu Warnung und Limit, falls für den Tag eines gesetzt ist.
        for iso in 1...7 {
            var minuten = Ablage.limits[iso] ?? 0
            // Zusatzzeit der Eltern gilt nur heute (beim nächsten Kontakt am Folgetag wird neu geplant)
            if minuten > 0 && iso == Ablage.isoTag(kalender: Calendar.current.component(.weekday, from: Date())) {
                let b = Ablage.bonusHeute
                minuten = b < 0 ? 0 : minuten + b
            }
            let tag = Ablage.kalenderTag(iso: iso)
            var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
            for m in stride(from: stufe, through: 8 * 60, by: stufe) { events[DeviceActivityEvent.Name("s\(m)")] = event(a, m) }
            events[DeviceActivityEvent.Name("s1")] = event(a, 1)   // Handy wird heute benutzt: Restzeit-Anzeige starten
            // kurz vor dem Limit feinere Stufen, damit die Restzeit-Anzeige stimmt
            if minuten > 0 && minuten < 24 * 60 {
                for r in [30, 20, 10, 5, 2] where minuten - r > 1 {
                    events[DeviceActivityEvent.Name("s\(minuten - r)")] = event(a, minuten - r)
                }
            }
            if minuten > 0 && minuten < 24 * 60 {
                events[limitEvent(minuten)] = event(a, minuten)
                if minuten > 20 { events[warnEvent(minuten)] = event(a, minuten - 10) }
            }
            let plan = DeviceActivitySchedule(
                intervalStart: DateComponents(hour: 0, minute: 0, weekday: tag),
                intervalEnd: DateComponents(hour: 23, minute: 59, weekday: tag),
                repeats: true)
            do {
                try center.startMonitoring(DeviceActivityName("tag\(iso)"), during: plan, events: events)
            } catch {
                Task { await Server.senden(["_type": "kz_fehler", "text": "Planung Tag \(iso): \(error.localizedDescription)"]) }
            }
        }
    }

    private static func event(_ a: FamilyActivitySelection, _ minuten: Int) -> DeviceActivityEvent {
        let schwelle = DateComponents(hour: minuten / 60, minute: minuten % 60)
        if #available(iOS 17.4, *) {
            // zählt auch die heutige Nutzung vor dem Einrichten mit
            return DeviceActivityEvent(applications: a.applicationTokens, categories: a.categoryTokens,
                                       webDomains: a.webDomainTokens, threshold: schwelle, includesPastActivity: true)
        }
        return DeviceActivityEvent(applications: a.applicationTokens, categories: a.categoryTokens,
                                   webDomains: a.webDomainTokens, threshold: schwelle)
    }
}
