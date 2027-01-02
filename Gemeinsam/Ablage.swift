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
    /// Eltern-PIN aus der MDM-Konfiguration (Stand der letzten Installation)
    static var elternPIN: String {
        get { d.string(forKey: "elternPIN") ?? "" }
        set { d.set(newValue, forKey: "elternPIN") }
    }
    /// In AgroAktiv eingestellter Eltern-Code, kommt mit den Einstellungen vom Server und hat Vorrang.
    static var elternPINServer: String {
        get { d.string(forKey: "elternPINServer") ?? "" }
        set { d.set(newValue, forKey: "elternPINServer") }
    }
    /// Tag (yyyy-MM-dd), an dem der Eltern-Code vom Server kam. Er wechselt jede Nacht.
    static var elternPINTag: String {
        get { d.string(forKey: "elternPINTag") ?? "" }
        set { d.set(newValue, forKey: "elternPINTag") }
    }
    /// Eltern-Code für den Fall ohne Internet: gilt nur an dem Tag, an dem er abgeholt wurde. Leer = Prüfung nur mit Internet möglich.
    static var elternCodeOhneNetz: String { elternPINTag == heuteText ? elternPINServer : "" }
    /// Sperre nach falscher Eingabe (vom Server oder, ohne Internet, vom Gerät selbst)
    static var elternSperreBis: Date? {
        get { d.object(forKey: "elternSperreBis") as? Date }
        set { d.set(newValue, forKey: "elternSperreBis") }
    }
    private static var elternFehlerTag: String { d.string(forKey: "elternFehlerTag") ?? "" }
    /// Zählt eine falsche Eingabe ohne Internet und sperrt 5, 10, 20, 40, 60 Minuten. Gibt die Minuten zurück.
    static func elternFehlerZaehlen() -> Int {
        let n = (elternFehlerTag == heuteText ? d.integer(forKey: "elternFehler") : 0) + 1
        d.set(n, forKey: "elternFehler"); d.set(heuteText, forKey: "elternFehlerTag")
        let m = min(60, 5 << min(n - 1, 4))
        elternSperreBis = Date(timeIntervalSinceNow: Double(m) * 60)
        return m
    }

    // MARK: Nutzungsstufen (vom Monitor geschrieben), damit keine Meldung verloren geht
    /// Höchste heute erreichte Nutzungsstufe in Minuten (0 = heute noch nichts gemeldet)
    static var nutzungHeute: Int { d.string(forKey: "nutzTag") == heuteText ? d.integer(forKey: "nutzMax") : 0 }
    /// Noch nicht beim Server angekommene Stufen: [{"minuten": 15, "tst": 1798...}, ...]
    static var nutzungOffen: [[String: Int]] {
        d.string(forKey: "nutzTag") == heuteText ? (d.array(forKey: "nutzOffen") as? [[String: Int]] ?? []) : []
    }
    /// Stufe festhalten (vor dem Versand); wird beim nächsten erfolgreichen Kontakt mitgeschickt.
    static func nutzungMerken(_ minuten: Int, tst: Int) {
        if d.string(forKey: "nutzTag") != heuteText {
            d.set(heuteText, forKey: "nutzTag"); d.set(0, forKey: "nutzMax"); d.set([[String: Int]](), forKey: "nutzOffen")
        }
        if minuten > d.integer(forKey: "nutzMax") { d.set(minuten, forKey: "nutzMax") }
        var q = d.array(forKey: "nutzOffen") as? [[String: Int]] ?? []
        if !q.contains(where: { $0["minuten"] == minuten }) { q.append(["minuten": minuten, "tst": tst]) }
        d.set(Array(q.suffix(60)), forKey: "nutzOffen")
    }
    /// Die ersten `anzahl` offenen Stufen sind beim Server angekommen.
    static func nutzungGesendet(bis anzahl: Int) {
        var q = d.array(forKey: "nutzOffen") as? [[String: Int]] ?? []
        q.removeFirst(min(anzahl, q.count))
        d.set(q, forKey: "nutzOffen")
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
    /// Restzeit laut Server für das Startbild der App: bis (Sekunden seit 1970, 0 = keine Uhrzeit), rest (Minuten, -1 = kein Limit), uhr
    static var restBis: Double { get { d.double(forKey: "restBis") } set { d.set(newValue, forKey: "restBis") } }
    static var restMin: Int { get { d.object(forKey: "restMin") as? Int ?? -1 } set { d.set(newValue, forKey: "restMin") } }
    static var restUhr: Bool { get { d.bool(forKey: "restUhr") } set { d.set(newValue, forKey: "restUhr") } }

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

    /// Ortung vom anderen Elternteil ausgeschaltet bis zu diesem Zeitpunkt (kommt vom Server). Danach gilt sie von selbst wieder.
    static var ortAusBis: Date? {
        get { d.object(forKey: "ortAusBis") as? Date }
        set { d.set(newValue, forKey: "ortAusBis") }
    }
    static var ortungAus: Bool { (ortAusBis ?? .distantPast) > Date() }
    /// Sperre vom Server (von Hand, Zeitplan oder entzogener Bildschirmzeit-Zugriff): Die App schirmt sofort ab,
    /// das MDM-Profil kommt später dazu. Kommt mit jeder kz_konfig als "sperre".
    static var handsperre: Bool {
        get { d.bool(forKey: "handsperre") }
        set { d.set(newValue, forKey: "handsperre") }
    }
    static var handsperreGruende: [String] {
        get { d.stringArray(forKey: "handsperreGruende") ?? [] }
        set { d.set(newValue, forKey: "handsperreGruende") }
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
    /// wird gesendet, wenn der Server die Ortung aus- oder eingeschaltet hat
    static let ortungGeaendert = Notification.Name("KinderzeitOrtungGeaendert")
    /// z. B. "1.0.15 (15)"; App und Monitor-Erweiterung haben dieselbe Versionsnummer.
    static var version: String {
        let i = Bundle.main.infoDictionary
        return (i?["CFBundleShortVersionString"] as? String ?? "") + " (" + (i?["CFBundleVersion"] as? String ?? "") + ")"
    }

    /// Schickt ein JSON-Objekt an die Meldeadresse. Antwort ist eine JSON-Liste; darin ggf. {"_type":"kz_konfig",...}.
    @discardableResult
    static func senden(_ daten: [String: Any]) async -> Bool {
        guard let url = Ablage.ortURL else { return false }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var x = daten
        x["app"] = "kz"
        x["version"] = version   // bei jeder Meldung, auch aus der Monitor-Erweiterung: der Server sieht Updates ohne Öffnen der App
        // Nutzung immer mitschicken: heutige Höchststufe und noch nicht zugestellte Stufen (Nachreichen bei jedem Kontakt)
        let offen = Ablage.nutzungOffen
        x["nutzung_heute"] = Ablage.nutzungHeute
        if !offen.isEmpty { x["nutzung_offen"] = offen }
        r.httpBody = try? JSONSerialization.data(withJSONObject: x)
        guard let (data, antw) = try? await URLSession.shared.data(for: r),
              (antw as? HTTPURLResponse)?.statusCode == 200 else { return false }
        if !offen.isEmpty { Ablage.nutzungGesendet(bis: offen.count) }
        if let liste = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for e in liste where e["_type"] as? String == "kz_konfig" { konfigUebernehmen(e) }
        }
        return true
    }

    /// Antwort des Servers auf eine Aktion im Vater-Bereich.
    struct VaterStand {
        var ok = false
        var text = ""
        var zeitBis: Date?   // Ende der eingetragenen Vaterzeit, nil = gerade keine
        var ausBis: Date?    // Ortung ausgeschaltet bis, nil = Ortung an
    }

    /// Vater-Bereich: Der Code wird nur auf dem Server geprüft und nie auf dem Handy gespeichert. aktion: status, ort_aus, ort_an
    static func vater(code: String, aktion: String) async -> VaterStand {
        let keinNetz = VaterStand(text: "Der Server ist gerade nicht erreichbar. Bitte Internet prüfen und noch einmal versuchen.")
        guard let url = Ablage.ortURL else { return keinNetz }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: [
            "_type": "kz_vater", "app": "kz", "version": version, "code": code, "aktion": aktion])
        guard let (data, antw) = try? await URLSession.shared.data(for: r),
              (antw as? HTTPURLResponse)?.statusCode == 200,
              let liste = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let v = liste.first(where: { $0["_type"] as? String == "kz_vater" }) else { return keinNetz }
        for e in liste where e["_type"] as? String == "kz_konfig" { konfigUebernehmen(e) }
        func zeit(_ k: String) -> Date? {
            guard let s = (v[k] as? NSNumber)?.doubleValue, s > 0 else { return nil }
            return Date(timeIntervalSince1970: s)
        }
        return VaterStand(ok: (v["ok"] as? NSNumber)?.boolValue ?? false, text: v["text"] as? String ?? "",
                          zeitBis: zeit("zeit_bis"), ausBis: zeit("aus_bis"))
    }

    /// Prüft den Eltern-Code. Mit Internet entscheidet der Server (auch über Sperren), ohne Internet das Gerät mit dem Code von heute.
    static func eltern(code: String) async -> (ok: Bool, text: String) {
        if let url = Ablage.ortURL {
            var r = URLRequest(url: url, timeoutInterval: 12)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: ["_type": "kz_eltern", "app": "kz", "version": version, "code": code])
            if let (data, antw) = try? await URLSession.shared.data(for: r), (antw as? HTTPURLResponse)?.statusCode == 200,
               let liste = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
               let v = liste.first(where: { $0["_type"] as? String == "kz_eltern" }) {
                for e in liste where e["_type"] as? String == "kz_konfig" { konfigUebernehmen(e) }
                let bis = (v["sperre_bis"] as? NSNumber)?.doubleValue ?? 0
                Ablage.elternSperreBis = bis > 0 ? Date(timeIntervalSince1970: bis) : nil
                return ((v["ok"] as? NSNumber)?.boolValue ?? false, v["text"] as? String ?? "")
            }
        }
        if let b = Ablage.elternSperreBis, b > Date() {
            return (false, "Gesperrt nach falscher Eingabe. Bitte in \(max(1, Int((b.timeIntervalSinceNow / 60).rounded(.up)))) Min. noch einmal versuchen.")
        }
        let heute = Ablage.elternCodeOhneNetz
        guard !heute.isEmpty else { return (false, "Ohne Internet lässt sich der Code gerade nicht prüfen. Bitte zuerst mit dem WLAN verbinden.") }
        if code == heute { return (true, "") }
        return (false, "Der Code stimmt nicht. Die Eingabe ist jetzt \(Ablage.elternFehlerZaehlen()) Minuten gesperrt.")
    }

    /// Holt die Einstellungen (Tageslimits) vom Server.
    static func konfigHolen() async {
        guard let url = Ablage.ortURL?.appendingPathComponent("app") else { return }
        guard let (data, antw) = try? await URLSession.shared.data(from: url),
              (antw as? HTTPURLResponse)?.statusCode == 200,
              let e = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        konfigUebernehmen(e)
    }

    static func konfigUebernehmen(_ e: [String: Any]) {
        var neuPlanen = false
        if let p = e["pin"] as? String, !p.isEmpty {
            if p != Ablage.elternPINServer { Ablage.elternPINServer = p }
            if let t = e["tag"] as? String, t != Ablage.elternPINTag { Ablage.elternPINTag = t }
        }
        // Ortungspause: Sekunden seit 1970, 0 = Ortung an. Fehlt das Feld (alter Server), bleibt alles, wie es ist.
        if let s = (e["ort_aus_bis"] as? NSNumber)?.doubleValue {
            let neu: Date? = s > Date().timeIntervalSince1970 ? Date(timeIntervalSince1970: s) : nil
            if neu != Ablage.ortAusBis {
                Ablage.ortAusBis = neu
                Sperre.ortungWeckerPlanen()
                DispatchQueue.main.async { NotificationCenter.default.post(name: Server.ortungGeaendert, object: nil) }
            }
        }
        // Sperre vom Server (01.01.2027): fehlt das Feld (alter Server), bleibt alles, wie es ist.
        if let s = (e["sperre"] as? NSNumber)?.boolValue {
            let gruende = e["gruende"] as? [String] ?? []
            if s != Ablage.handsperre || gruende != Ablage.handsperreGruende {
                Ablage.handsperre = s
                Ablage.handsperreGruende = gruende
                Sperre.handsperreAnwenden()
                DispatchQueue.main.async { NotificationCenter.default.post(name: Server.geaendert, object: nil) }
            } else {
                Sperre.handsperreAnwenden()   // Schild zur Sicherheit nachziehen (z. B. nach Neustart oder geänderter Auswahl)
            }
        }
        if let r = e["restzeit"] as? [String: Any] {
            let bis = (r["bis"] as? NSNumber)?.doubleValue ?? 0, rest = (r["rest"] as? NSNumber)?.intValue ?? -1
            let uhr = (r["uhr"] as? NSNumber)?.boolValue ?? false
            if bis != Ablage.restBis || rest != Ablage.restMin || uhr != Ablage.restUhr {
                Ablage.restBis = bis; Ablage.restMin = rest; Ablage.restUhr = uhr
                DispatchQueue.main.async { NotificationCenter.default.post(name: Server.geaendert, object: nil) }
            }
        }
        if let tag = e["tag"] as? String {
            let b = (e["bonus"] as? NSNumber)?.intValue ?? 0
            if tag != Ablage.bonusTag || b != Ablage.bonusMin {
                Ablage.bonusTag = tag
                Ablage.bonusMin = b
                neuPlanen = true
            }
        }
        defer {
            if neuPlanen {
                Sperre.planen()
                DispatchQueue.main.async { NotificationCenter.default.post(name: Server.geaendert, object: nil) }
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
    }
}
