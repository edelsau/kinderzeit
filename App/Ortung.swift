import Foundation
import CoreLocation
import UIKit

/// Stille Ortung ohne Karte: wesentliche Ortswechsel, Besuche und ein mitwandernder Zaun von 150 m.
/// Diese Dienste starten die App auch dann wieder, wenn iOS sie beendet hat.
final class Ortung: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = Ortung()
    private let lm = CLLocationManager()
    @Published var status: CLAuthorizationStatus = .notDetermined
    @Published var genau = true
    private var zuletzt: CLLocation?
    private var takt: Timer?
    private var letzteGesendet = Date.distantPast
    private var endeTimer: Timer?
    @Published var ausBis: Date?
    static let taktSekunden: TimeInterval = 300   // alle 5 Minuten: Freigaben/Limits holen + Position melden

    static let istTablet = UIDevice.current.userInterfaceIdiom == .pad

    override init() {
        super.init()
        status = lm.authorizationStatus
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyHundredMeters
        lm.pausesLocationUpdatesAutomatically = false
        lm.showsBackgroundLocationIndicator = false
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    /// Setzt um, was gerade gilt: Ortung an oder (vom anderen Elternteil) aus. Darf beliebig oft aufgerufen werden.
    func anwenden() {
        guard !Ortung.istTablet else { return }   // iPads bleiben zu Hause: keine Ortung, keine Nachfrage
        endeTimer?.invalidate(); endeTimer = nil
        if Ablage.ortungAus, let ende = Ablage.ortAusBis {
            ausBis = ende
            // alles beenden, was den Standort benutzt; iOS zeigt danach keine Ortung mehr an
            takt?.invalidate(); takt = nil
            lm.stopUpdatingLocation()
            lm.stopMonitoringSignificantLocationChanges()
            lm.stopMonitoringVisits()
            for r in lm.monitoredRegions { lm.stopMonitoring(for: r) }
            lm.allowsBackgroundLocationUpdates = false
            zuletzt = nil
            // läuft die App am Ende gerade, schaltet sie selbst wieder ein; sonst wecken Monitor-Erweiterung, Push und Abruf
            let t = Timer(fire: ende.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
                self?.anwenden(); App.statusMelden()
            }
            RunLoop.main.add(t, forMode: .common)
            endeTimer = t
        } else {
            ausBis = nil
            einschalten()
        }
    }

    func starten() { anwenden() }

    private func einschalten() {
        switch lm.authorizationStatus {
        case .notDetermined: lm.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: lm.requestAlwaysAuthorization()
        default: break
        }
        guard [.authorizedAlways, .authorizedWhenInUse].contains(lm.authorizationStatus) else { return }
        if lm.authorizationStatus == .authorizedAlways {
            lm.allowsBackgroundLocationUpdates = true
            // Dauerbetrieb: grobe, stromsparende Ortung hält die App im Hintergrund wach (für den 5-Minuten-Takt)
            lm.desiredAccuracy = kCLLocationAccuracyHundredMeters
            lm.distanceFilter = 50
            lm.startUpdatingLocation()
            taktStarten()
        }
        lm.startMonitoringSignificantLocationChanges()
        lm.startMonitoringVisits()
        lm.requestLocation()
    }

    private func taktStarten() {
        guard takt == nil else { return }
        let t = Timer(timeInterval: Ortung.taktSekunden, repeats: true) { [weak self] _ in self?.taktSchlag() }
        t.tolerance = 30
        RunLoop.main.add(t, forMode: .common)
        takt = t
    }

    private func taktSchlag() {
        let app = UIApplication.shared
        var aufgabe: UIBackgroundTaskIdentifier = .invalid
        aufgabe = app.beginBackgroundTask { app.endBackgroundTask(aufgabe) }
        // Position nur melden, wenn seit 5 Min. nichts gesendet wurde (Bewegung wird ohnehin gemeldet)
        if let l = lm.location, Date().timeIntervalSince(letzteGesendet) > Ortung.taktSekunden - 30 {
            schicken(lat: l.coordinate.latitude, lon: l.coordinate.longitude, acc: l.horizontalAccuracy,
                     tst: Date(), vel: nil)
        }
        Task {
            await Server.konfigHolen()
            app.endBackgroundTask(aufgabe)
        }
    }

    /// Einmal kurz orten (z. B. beim Hintergrund-Abruf).
    func jetzt() { if !Ablage.ortungAus && !Ortung.istTablet { lm.requestLocation() } }

    var statusText: String {
        if Ortung.istTablet { return "nicht genutzt" }
        if Ablage.ortungAus { return "ausgeschaltet" }
        switch status {
        case .authorizedAlways: return genau ? "immer" : "immer (ungenau)"
        case .authorizedWhenInUse: return "nur beim Benutzen"
        case .denied: return "abgelehnt"
        case .restricted: return "gesperrt"
        default: return "noch nicht gefragt"
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        status = m.authorizationStatus
        genau = m.accuracyAuthorization == .fullAccuracy
        if status == .authorizedWhenInUse { m.requestAlwaysAuthorization() }
        if [.authorizedAlways, .authorizedWhenInUse].contains(status) { starten() }
        App.statusMelden()
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations orte: [CLLocation]) {
        guard !Ablage.ortungAus, let l = orte.last, l.horizontalAccuracy >= 0 else { return }
        zaun(um: l, m)
        if let z = zuletzt, l.timestamp.timeIntervalSince(z.timestamp) < 60, l.distance(from: z) < 50 { return }
        zuletzt = l
        schicken(lat: l.coordinate.latitude, lon: l.coordinate.longitude, acc: l.horizontalAccuracy,
                 tst: l.timestamp, vel: l.speed >= 0 ? l.speed * 3.6 : nil)
    }

    func locationManager(_ m: CLLocationManager, didVisit v: CLVisit) {
        let t = v.departureDate == .distantFuture ? v.arrivalDate : v.departureDate
        schicken(lat: v.coordinate.latitude, lon: v.coordinate.longitude, acc: v.horizontalAccuracy, tst: t, vel: nil)
    }

    func locationManager(_ m: CLLocationManager, didExitRegion r: CLRegion) { jetzt() }
    func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {}

    private func zaun(um l: CLLocation, _ m: CLLocationManager) {
        for r in m.monitoredRegions where r.identifier == "zaun" { m.stopMonitoring(for: r) }
        let r = CLCircularRegion(center: l.coordinate, radius: 150, identifier: "zaun")
        r.notifyOnEntry = false
        r.notifyOnExit = true
        m.startMonitoring(for: r)
    }

    private func schicken(lat: Double, lon: Double, acc: Double, tst: Date, vel: Double?) {
        guard !Ablage.ortungAus else { return }
        letzteGesendet = Date()
        var d: [String: Any] = ["_type": "location", "lat": lat, "lon": lon, "acc": Int(acc.rounded()),
                                "tst": Int(tst.timeIntervalSince1970), "tid": "KZ"]
        if let v = vel { d["vel"] = Int(v.rounded()) }
        let b = UIDevice.current.batteryLevel
        if b >= 0 { d["batt"] = Int((b * 100).rounded()) }
        let app = UIApplication.shared
        var aufgabe: UIBackgroundTaskIdentifier = .invalid
        aufgabe = app.beginBackgroundTask { app.endBackgroundTask(aufgabe) }
        Task {
            if await Server.senden(d) { Ablage.letzteMeldung = Date() }
            app.endBackgroundTask(aufgabe)
        }
    }
}
