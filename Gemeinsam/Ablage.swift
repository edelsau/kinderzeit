import Foundation
import FamilyControls

/// Gemeinsamer Speicher von App und Monitor-Erweiterung (App Group).
enum Ablage {
    static let gruppe = "group.group.de.agroaktiv.kinderzeit"
    static let d = UserDefaults(suiteName: gruppe) ?? .standard

    /// Meldeadresse, kommt per MDM ("Managed App Configuration"), z. B. https://mdm.agroaktiv.de/ort/<token>
    static var ortURL: URL? {
        get { d.string(forKey: "ortURL").flatMap(URL.init(string:)) }
        set { d.set(newValue?.absoluteString, forKey: "ortURL") }
    }
    static var name: String {
        get { d.string(forKey: "name") ?? "" }
        set { d.set(newValue, forKey: "name") }
    }
    static var elternPIN: String {
        get { d.string(forKey: "elternPIN") ?? "" }
        set { d.set(newValue, forKey: "elternPIN") }
    }

    /// Tageslimits in Minuten. Schlüssel: ISO-Wochentag 1 = Montag … 7 = Sonntag. 0 oder fehlend = kein Limit.
    static var limits: [Int: Int] {
        get {
            let roh = d.dictionary(forKey: "limits") as? [String: Int] ?? [:]
            var out: [Int: Int] = [:]
            for (k, v) in roh { if let t = Int(k), (1...7).contains(t) { out[t] = max(0, v) } }
            return out
        }
        set { d.set(Dictionary(uniqueKeysWithValues: newValue.map { (String($0.key), $0.value) }), forKey: "limits") }
    }

    /// Was zum Tageslimit zählt (von den Eltern am Gerät ausgewählt).
    static var auswahl: FamilyActivitySelection {
        get { lesen("auswahl") }
        set { schreiben(newValue, "auswahl") }
    }
    /// Was nie gesperrt wird (z. B. WhatsApp, Karten).
    static var erlaubt: FamilyActivitySelection {
        get { lesen("erlaubt") }
        set { schreiben(newValue, "erlaubt") }
    }
    /// Zusatzzeit von den Eltern: gilt nur für den Tag "bonusTag" (yyyy-MM-dd). -1 = heute ohne Limit.
    static var bonusTag: String {
        get { d.string(forKey: "bonusTag") ?? "" }
        set { d.set(newValue, forKey: "bonusTag") }
    }
    static var bonusMin: Int {
        get { d.integer(forKey: "bonusMin") }
        set { d.set(newValue, forKey: "bonusMin") }
    }
    static var heuteText: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date())
    }
    /// Zusatzzeit, die heute gilt (0 wenn keine)
    static var bonusHeute: Int { bonusTag == heuteText ? bonusMin : 0 }
    static var gesperrtSeit: Date? {
        get { d.object(forKey: "gesperrtSeit") as? Date }
        set { d.set(newValue, forKey: "gesperrtSeit") }
    }
    static var letzteMeldung: Date? {
        get { d.object(forKey: "letzteMeldung") as? Date }
        set { d.set(newValue, forKey: "letzteMeldung") }
    }

    /// Letztes „Freigabe prüfen“ auf dem Sperrbildschirm und ob der Server dabei erreichbar war
    static var letztePruefung: Date? {
        get { d.object(forKey: "letztePruefung") as? Date }
        set { d.set(newValue, forKey: "letztePruefung") }
    }
    static var pruefungOk: Bool {
        get { d.bool(forKey: "pruefungOk") }
        set { d.set(newValue, forKey: "pruefungOk") }
    }
    /// Neue Limits/Freigaben sind da, konnten aber noch nicht eingeplant werden (Bildschirmzeit-Status noch nicht geladen)
    static var planOffen: Bool {
        get { d.bool(forKey: "planOffen") }
        set { d.set(newValue, forKey: "planOffen") }
    }
    static var pushToken: String {
        get { d.string(forKey: "pushToken") ?? "" }
        set { d.set(newValue, forKey: "pushToken") }
    }

    private static func lesen(_ k: String) -> FamilyActivitySelection {
        guard let data = d.data(forKey: k), let s = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) else {
            return FamilyActivitySelection()
        }
        return s
    }
    private static func schreiben(_ s: FamilyActivitySelection, _ k: String) {
        d.set(try? JSONEncoder().encode(s), forKey: k)
    }

    /// Calendar-Wochentag (1 = Sonntag … 7 = Samstag) aus ISO-Wochentag (1 = Montag … 7 = Sonntag)
    static func kalenderTag(iso: Int) -> Int { iso % 7 + 1 }
    static func isoTag(kalender: Int) -> Int { kalender == 1 ? 7 : kalender - 1 }
    static var limitHeute: Int {
        let l = limits[isoTag(kalender: Calendar.current.component(.weekday, from: Date()))] ?? 0
        if l <= 0 { return 0 }
        let b = bonusHeute
        return b < 0 ? 0 : l + b
    }
}

/// Kleine Verbindung zum eigenen Server (ipad-steuerung, CT 112).
enum Server {
    /// wird gesendet, wenn sich Limits/Freigaben geändert haben (für die Anzeige in der App)
    static let geaendert = Notification.Name("KinderzeitGeaendert")
    /// Worüber die Freigabe geholt wurde (app, takt, push, knopf, pruefung) – nur fürs Protokoll
    static var weg = "app"
    /// Schickt ein JSON-Objekt an die Meldeadresse. Antwort ist eine JSON-Liste; darin ggf. {"_type":"kz_konfig",...}.
    @discardableResult
    static func senden(_ daten: [String: Any]) async -> Bool {
        guard let url = Ablage.ortURL else { return false }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var x = daten
        x["app"] = "kz"
        r.httpBody = try? JSONSerialization.data(withJSONObject: x)
        guard let (data, antw) = try? await URLSession.shared.data(for: r),
              (antw as? HTTPURLResponse)?.statusCode == 200 else { return false }
        if let liste = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            var neu = false
            for e in liste where e["_type"] as? String == "kz_konfig" { if konfigUebernehmen(e) { neu = true } }
            if neu && daten["_type"] as? String != "kz_stand" { await standMelden() }
        }
        return true
    }

    /// Holt die Einstellungen (Tageslimits) vom Server.
    @discardableResult
    static func konfigHolen(timeout: TimeInterval = 20) async -> Bool {
        guard let url = Ablage.ortURL?.appendingPathComponent("app") else { return false }
        let r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        guard let (data, antw) = try? await URLSession.shared.data(for: r),
              (antw as? HTTPURLResponse)?.statusCode == 200,
              let e = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        if konfigUebernehmen(e) { await standMelden() }
        return true
    }

    /// Bestätigt dem Server, dass eine geänderte Freigabe auf dem Handy wirklich gilt.
    static func standMelden() async {
        await senden(["_type": "kz_stand", "gesperrt": Ablage.gesperrtSeit != nil, "bonus": Ablage.bonusHeute,
                      "limit": Ablage.limitHeute, "weg": weg])
    }

    /// true, wenn sich etwas geändert hat und neu eingeplant wurde
    @discardableResult
    static func konfigUebernehmen(_ e: [String: Any]) -> Bool {
        var neuPlanen = Ablage.planOffen
        if let tag = e["tag"] as? String {
            let b = (e["bonus"] as? NSNumber)?.intValue ?? 0
            if tag != Ablage.bonusTag || b != Ablage.bonusMin {
                Ablage.bonusTag = tag
                Ablage.bonusMin = b
                neuPlanen = true
            }
        }
        if let l = e["limits"] as? [String: Any] {
            var neu: [Int: Int] = [:]
            for (k, v) in l { if let t = Int(k), let m = (v as? NSNumber)?.intValue { neu[t] = m } }
            if neu != Ablage.limits {
                Ablage.limits = neu
                neuPlanen = true
            }
        }
        guard neuPlanen, Sperre.planen() else { return false }
        DispatchQueue.main.async { NotificationCenter.default.post(name: Server.geaendert, object: nil) }
        return true
    }
}
