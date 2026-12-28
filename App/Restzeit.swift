import ActivityKit
import Foundation
import UIKit

/// Meldet dem Server die Schlüssel, mit denen er die Restzeit-Anzeige per Push startet, ändert und beendet.
/// Aus dem Hintergrund darf eine App eine Live-Aktivität nicht selbst starten, deshalb macht das der Server.
@MainActor
enum Restzeitmelder {
    private static var laeuft = false
    private static var beobachtet = Set<String>()

    static func starten() {
        guard !laeuft else { return }
        laeuft = true
        if #available(iOS 17.2, *) {
            Task {
                for await t in Activity<AnzeigeDaten>.pushToStartTokenUpdates { melden(["start": hex(t)]) }
            }
        }
        for a in Activity<AnzeigeDaten>.activities { beobachten(a) }
        Task {
            for await a in Activity<AnzeigeDaten>.activityUpdates { beobachten(a) }
        }
    }

    private static func beobachten(_ a: Activity<AnzeigeDaten>) {
        guard beobachtet.insert(a.id).inserted else { return }
        Task {
            for await t in a.pushTokenUpdates { melden(["update": hex(t), "anzeige": a.id]) }
        }
        Task {
            for await s in a.activityStateUpdates {
                if s == .dismissed { melden(["ende": "weggewischt", "anzeige": a.id]) }
                if s == .ended { melden(["ende": "beendet", "anzeige": a.id]) }
            }
        }
    }

    /// Stiller Anstoß vom Server: Die App läuft nur kurz im Hintergrund. Deshalb hier warten, bis der Schlüssel der Anzeige da
    /// und gemeldet ist (iPadOS 17 liefert ihn sonst erst beim nächsten Öffnen der App).
    static func nachmelden() async {
        starten()
        for _ in 0..<24 {
            for a in Activity<AnzeigeDaten>.activities where a.activityState == .active {
                beobachten(a)
                if let t = a.pushToken {
                    await Server.senden(["_type": "kz_anzeige", "update": hex(t), "anzeige": a.id])
                    return
                }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    private static func melden(_ d: [String: Any]) {
        var x = d
        x["_type"] = "kz_anzeige"
        let app = UIApplication.shared
        var aufgabe: UIBackgroundTaskIdentifier = .invalid
        aufgabe = app.beginBackgroundTask { app.endBackgroundTask(aufgabe) }
        Task {
            for versuch in 0..<3 {
                if await Server.senden(x) { break }
                try? await Task.sleep(nanoseconds: UInt64(2 + versuch * 3) * 1_000_000_000)
            }
            app.endBackgroundTask(aufgabe)
        }
    }

    private static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
}
