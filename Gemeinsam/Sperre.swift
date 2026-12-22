import Foundation
import FamilyControls
import ManagedSettings
import DeviceActivity

/// Tageslimit: Pro Wochentag eine Überwachung von 0:00 bis 23:59.
/// Ist das Limit erreicht, ruft iOS die Monitor-Erweiterung auf, und die sperrt die ausgewählten Apps bis Mitternacht.
enum Sperre {
    static let store = ManagedSettingsStore(named: ManagedSettingsStore.Name("tageslimit"))
    static let limitEvent = DeviceActivityEvent.Name("limit")
    static let warnEvent = DeviceActivityEvent.Name("warnung")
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
        pruefungPlanen()
    }

    static func aus() {
        store.clearAllSettings()
        Ablage.gesperrtSeit = nil
    }

    // MARK: Selbstprüfung: solange gesperrt ist, weckt iOS die Monitor-Erweiterung etwa alle 15 Minuten (kürzer erlaubt Apple nicht)
    static let pruefNamen = ["pruefA", "pruefB"]
    static func istPruefung(_ a: DeviceActivityName) -> Bool { pruefNamen.contains(a.rawValue) }
    static var pruefungLaeuft: Bool { DeviceActivityCenter().activities.contains { istPruefung($0) } }

    static func pruefungPlanen(nach alt: DeviceActivityName? = nil) {
        let name = alt?.rawValue == pruefNamen[0] ? pruefNamen[1] : pruefNamen[0]
        let teile: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let jetzt = Date()
        let plan = DeviceActivitySchedule(
            intervalStart: Calendar.current.dateComponents(teile, from: jetzt),
            intervalEnd: Calendar.current.dateComponents(teile, from: jetzt.addingTimeInterval(15 * 60 + 30)),
            repeats: false)
        do {
            try DeviceActivityCenter().startMonitoring(DeviceActivityName(name), during: plan)
        } catch {
            Task { await Server.senden(["_type": "kz_fehler", "text": "Selbstprüfung: \(error.localizedDescription)"]) }
        }
    }

    /// In Erweiterungen meldet iOS den Bildschirmzeit-Status nicht zuverlässig; dort nicht darauf bestehen.
    static let inErweiterung = Bundle.main.bundleURL.pathExtension == "appex"

    /// Plant alle Wochentage neu. Wird aufgerufen, wenn sich Limits oder Auswahl ändern.
    /// false = noch nicht möglich, wird beim nächsten Kontakt nachgeholt (Ablage.planOffen).
    @discardableResult
    static func planen() -> Bool {
        let center = DeviceActivityCenter()
        if auswahlLeer {
            center.stopMonitoring()
            aus()
            Ablage.planOffen = false
            return true
        }
        guard inErweiterung || AuthorizationCenter.shared.authorizationStatus == .approved else {
            Ablage.planOffen = true
            return false
        }
        center.stopMonitoring()
        aus()
        Ablage.planOffen = false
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
            if minuten > 0 && minuten < 24 * 60 {
                events[limitEvent] = event(a, minuten)
                if minuten > 20 { events[warnEvent] = event(a, minuten - 10) }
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
        return true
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
