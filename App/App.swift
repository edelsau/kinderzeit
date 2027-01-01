import SwiftUI
import BackgroundTasks
import FamilyControls
import DeviceActivity
import UserNotifications

@main
struct KinderzeitApp: SwiftUI.App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        WindowGroup { Hauptansicht() }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        App.mdmKonfigLesen()
        // MDM-Einstellungen können sich später ändern: beim Zurückkehren in den Vordergrund neu lesen
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            App.mdmKonfigLesen()
            // jedes Öffnen der App holt sofort Freigaben/Limits vom Server
            Task { await Server.konfigHolen(); await App.statusSenden() }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: App.abrufID, using: nil) { t in
            App.abrufPlanen()
            Task {
                await Server.konfigHolen()
                await MainActor.run { Ortung.shared.anwenden(); Ortung.shared.jetzt() }
                App.abrufPlanen()   // Ende der Ortungspause kann sich geändert haben
                await App.statusSenden()
                t.setTaskCompleted(success: true)
            }
        }
        // Neue Überwachungs-Logik einmalig nach einem Update einplanen (v2: Nutzungsstufen alle 15 Min.)
        // v3: feinere Stufen vor dem Limit und „s1“ für die Restzeit-Anzeige
        if Ablage.d.integer(forKey: "planVersion") < 3 {
            Sperre.planen()
            Ablage.d.set(3, forKey: "planVersion")
        }
        NotificationCenter.default.addObserver(forName: Server.ortungGeaendert, object: nil, queue: .main) { _ in
            Ortung.shared.anwenden()
            App.abrufPlanen()
            App.statusMelden()
        }
        Sperre.handsperreAnwenden()   // Sperre vom Server nach Neustart/Update sofort wieder herstellen
        application.registerForRemoteNotifications()
        Restzeitmelder.starten()
        Ortung.shared.starten()   // auch beim Neustart durch iOS im Hintergrund
        App.abrufPlanen()
        Task { await Server.konfigHolen() }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        let t = token.map { String(format: "%02x", $0) }.joined()
        if t != Ablage.pushToken { Ablage.pushToken = t; App.statusMelden() }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { await Server.senden(["_type": "kz_fehler", "text": "Push-Anmeldung: \(error.localizedDescription)"]) }
    }

    /// Anstoß vom Server (Freigabe, Limit oder Ortung geändert)
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler fertig: @escaping (UIBackgroundFetchResult) -> Void) {
        Task {
            await Server.konfigHolen()
            await MainActor.run { Ortung.shared.anwenden(); Ortung.shared.jetzt() }
            async let status: Void = App.statusSenden()
            await Restzeitmelder.nachmelden()
            await status
            fertig(.newData)
        }
    }
}

enum App {
    static let abrufID = "de.agroaktiv.kinderzeit.melden"

    /// Einstellungen, die das MDM beim Installieren mitschickt (Managed App Configuration).
    static func mdmKonfigLesen() {
        guard let k = UserDefaults.standard.dictionary(forKey: "com.apple.configuration.managed") else { return }
        if let u = k["ort_url"] as? String, let url = URL(string: u), url != Ablage.ortURL { Ablage.ortURL = url }
        // nur bei Änderung schreiben – jedes Schreiben löst UserDefaults.didChangeNotification aus (sonst Endlosschleife)
        if let n = k["name"] as? String, n != Ablage.name { Ablage.name = n }
        if let p = k["eltern_pin"] as? String, p != Ablage.elternPIN { Ablage.elternPIN = p }
    }

    static func abrufPlanen() {
        let r = BGAppRefreshTaskRequest(identifier: abrufID)
        var wann = Date(timeIntervalSinceNow: 30 * 60)
        if Ablage.ortungAus, let ende = Ablage.ortAusBis, ende < wann { wann = ende }
        r.earliestBeginDate = wann
        try? BGTaskScheduler.shared.submit(r)
    }

    static func statusMelden() { Task { await statusSenden() } }

    static func statusSenden() async {
        try? await Task.sleep(nanoseconds: 1_500_000_000)   // Bildschirmzeit-Status ist direkt nach dem Start noch nicht geladen
        // Status kann direkt nach dem Start noch „offen“ melden, obwohl er erlaubt ist: einmal nachfassen
        if AuthorizationCenter.shared.authorizationStatus != .approved {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
        }
        let fc: String
        switch AuthorizationCenter.shared.authorizationStatus {
        case .approved: fc = "erlaubt"
        case .denied: fc = "abgelehnt"
        default: fc = "offen"
        }
        // Überwachung kann verloren gehen (Bildschirmzeit kurz entzogen, Update, Neustart):
        // ist sie erlaubt, aber nichts wird überwacht, sofort neu einplanen
        let center = DeviceActivityCenter()
        if fc == "erlaubt" && !center.activities.contains(where: { $0 != Sperre.ortungWecker }) { Sperre.planen() }
        let ueberwacht = center.activities.count
        let a = Ablage.auswahl, e = Ablage.erlaubt
        let n = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        await Server.senden([
            "_type": "kz_status",
            "ortung": Ortung.shared.statusText,
            "bildschirmzeit": fc,
            "auswahl": a.applicationTokens.count + a.categoryTokens.count + a.webDomainTokens.count,
            "erlaubt": e.applicationTokens.count + e.categoryTokens.count + e.webDomainTokens.count,
            "hinweise": n == .authorized ? "an" : "aus",
            "gesperrt": Ablage.gesperrtSeit != nil,
            "ueberwacht": ueberwacht,
            "push_token": Ablage.pushToken,
            "ort_pause": true,   // diese Fassung kann die Ortung wirklich ausschalten
            "handsperre": Ablage.handsperre,   // diese Fassung sperrt sofort auf Zuruf des Servers
        ])
    }
}
