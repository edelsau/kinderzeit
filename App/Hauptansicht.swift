import SwiftUI
import FamilyControls
import UserNotifications

/// Bewusst schlicht: Status für das Kind, alles andere hinter der Eltern-PIN.
struct Hauptansicht: View {
    @ObservedObject var ortung = Ortung.shared
    @State private var pinFrage = false
    @State private var pin = ""
    @State private var elternOffen = false
    @State private var elternFehler = ""
    @State private var elternFehlerDa = false
    @Environment(\.scenePhase) private var phase
    @State private var vaterFrage = false
    @State private var vaterCode = ""
    @State private var vaterOffen = false
    @State private var vaterStand = Server.VaterStand()
    @State private var vaterFehler = ""
    @State private var vaterFehlerDa = false
    @State private var stand = Date()
    private let takt = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        let _ = stand   // neu zeichnen, wenn sich etwas geändert hat (Takt oder Server-Antwort)
        return NavigationStack {
            List {
                restzeit
                if !Ortung.istTablet { Section {
                    if let b = ortung.ausBis, b > Date() {
                        HStack {
                            Text("Standort"); Spacer()
                            Text("aus bis " + b.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                        }
                    } else {
                        zeile("Standort", ortung.status == .authorizedAlways ? "aktiv" : "bitte erlauben",
                              ortung.status == .authorizedAlways)
                    }
                    if let t = Ablage.letzteMeldung {
                        HStack { Text("Zuletzt gemeldet"); Spacer(); Text(t, style: .relative).foregroundStyle(.secondary) }
                    }
                } }
                Section("Bildschirmzeit heute") {
                    let m = Ablage.limitHeute
                    zeile("Tageslimit", m > 0 ? dauer(m) : "kein Limit", true)
                    if Ablage.gesperrtSeit != nil {
                        Text("Für heute aufgebraucht. Morgen geht es wieder.").foregroundStyle(.red)
                    }
                    if Ablage.handsperre {
                        Text("Gerade gesperrt" + (Ablage.handsperreGruende.isEmpty ? "" : " (" + Ablage.handsperreGruende.joined(separator: ", ") + ")") + ".").foregroundStyle(.red)
                    }
                }
                if !Ortung.istTablet && ortung.status != .authorizedAlways {
                    Section {
                        Text("Bitte in den Einstellungen bei Kinderzeit → Standort „Immer“ wählen.")
                        Button("Einstellungen öffnen") {
                            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                        }
                    }
                }
                Section {
                    Button("Eltern-Bereich") { pin = ""; pinFrage = true }
                    Button("Vater-Bereich") { vaterCode = ""; vaterFrage = true }
                        .alert("Code für den Vater-Bereich", isPresented: $vaterFrage) {
                            SecureField("Code", text: $vaterCode).keyboardType(.numberPad)
                            Button("Öffnen") { vaterOeffnen() }
                            Button("Abbrechen", role: .cancel) {}
                        }
                } footer: {
                    Text("Version " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"))
                }
            }
            .navigationTitle(Ablage.name.isEmpty ? "Kinderzeit" : "Kinderzeit – \(Ablage.name)")
            .navigationDestination(isPresented: $elternOffen) { ElternBereich() }
            .navigationDestination(isPresented: $vaterOffen) { VaterBereich(code: vaterCode, stand: vaterStand) }
            .alert("Vater-Bereich", isPresented: $vaterFehlerDa) {
                Button("OK", role: .cancel) {}
            } message: { Text(vaterFehler) }
            .alert("Code für den Eltern-Bereich", isPresented: $pinFrage) {
                SecureField("Code", text: $pin).keyboardType(.numberPad)
                Button("Öffnen") { elternOeffnen() }
                Button("Abbrechen", role: .cancel) {}
            } message: { Text("Der Code steht in AgroAktiv und wechselt jeden Tag.") }
            .alert("Eltern-Bereich", isPresented: $elternFehlerDa) {
                Button("OK", role: .cancel) {}
            } message: { Text(elternFehler) }
            // Verlässt jemand die App, sind die geschützten Bereiche wieder zu
            .onChange(of: phase) { _, neu in
                if neu == .background { elternOffen = false; vaterOffen = false; pin = ""; vaterCode = "" }
            }
            .onReceive(takt) { stand = $0 }
            .onReceive(NotificationCenter.default.publisher(for: Server.geaendert)) { _ in stand = Date() }
            .task {
                Ortung.shared.starten()
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                await Server.konfigHolen()
                await App.statusSenden()
            }
        }
    }

    /// Restzeit groß: rückwärts laufende Uhr bis zum Schluss oder der ungefähre Rest vom Tageslimit
    @ViewBuilder private var restzeit: some View {
        let ende = Date(timeIntervalSince1970: Ablage.restBis), jetzt = Date()
        if Ablage.restUhr && ende > jetzt {
            Section("Noch frei") {
                Text(timerInterval: jetzt...ende, countsDown: true)
                    .font(.system(size: 54, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("Schluss um " + ende.formatted(date: .omitted, time: .shortened) + " Uhr").foregroundStyle(.secondary)
            }
        } else if !Ablage.restUhr && Ablage.restMin > 0 && Ablage.gesperrtSeit == nil {
            Section("Noch frei") {
                Text("ca. " + dauer(Ablage.restMin)).font(.system(size: 40, weight: .semibold, design: .rounded))
                if ende > jetzt { Text("Spätestens Schluss um " + ende.formatted(date: .omitted, time: .shortened) + " Uhr").foregroundStyle(.secondary) }
            }
        }
    }

    private func elternOeffnen() {
        let c = pin
        pin = ""
        guard !c.isEmpty else { return }
        Task { @MainActor in
            let e = await Server.eltern(code: c)
            if e.ok { elternOffen = true } else { elternFehler = e.text; elternFehlerDa = true }
        }
    }

    private func vaterOeffnen() {
        Task { @MainActor in
            let s = await Server.vater(code: vaterCode, aktion: "status")
            if s.ok {
                vaterStand = s
                vaterOffen = true
            } else {
                vaterFehler = s.text
                vaterFehlerDa = true
            }
        }
    }

    private func zeile(_ a: String, _ b: String, _ gut: Bool) -> some View {
        HStack {
            Text(a)
            Spacer()
            Label(b, systemImage: gut ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(gut ? .green : .orange)
        }
    }
}

func dauer(_ m: Int) -> String {
    m < 60 ? "\(m) Min." : (m % 60 == 0 ? "\(m / 60) Std." : "\(m / 60) Std. \(m % 60) Min.")
}

/// Hier legen die Eltern einmalig am Gerät fest, was zum Tageslimit zählt.
/// (Apple erlaubt die Auswahl der Apps nur auf dem Gerät selbst; die Minuten kommen aus AgroAktiv.)
struct ElternBereich: View {
    @State private var auswahl = Ablage.auswahl
    @State private var erlaubt = Ablage.erlaubt
    @State private var zeigAuswahl = false
    @State private var zeigErlaubt = false
    @State private var fc = AuthorizationCenter.shared.authorizationStatus
    @State private var fehler: String?

    var body: some View {
        List {
            Section("1. Bildschirmzeit erlauben") {
                if fc == .approved {
                    Label("Erlaubt", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Zugriff auf Bildschirmzeit erlauben") {
                        Task {
                            do { try await AuthorizationCenter.shared.requestAuthorization(for: .individual) }
                            catch { fehler = error.localizedDescription }
                            fc = AuthorizationCenter.shared.authorizationStatus
                            App.statusMelden()
                        }
                    }
                }
            }
            Section {
                Button("Auswählen … (\(anzahl(auswahl)) gewählt)") { zeigAuswahl = true }.disabled(fc != .approved)
                    .familyActivityPicker(isPresented: $zeigAuswahl, selection: $auswahl)
            } header: { Text("2. Was zählt zum Tageslimit?") } footer: {
                Text("Tipp: alle Kategorien antippen.")
            }
            Section {
                Button("Auswählen … (\(anzahl(erlaubt)) gewählt)") { zeigErlaubt = true }
                    .disabled(fc != .approved)
                    .familyActivityPicker(isPresented: $zeigErlaubt, selection: $erlaubt)
            } header: { Text("3. Was bleibt immer erlaubt?") } footer: {
                Text("Zum Beispiel WhatsApp (unter „Soziale Netze“ → „Alle“ antippen), Karten, Schul-Apps. Telefon ist nie gesperrt.")
            }
            Section("Tageslimits (aus AgroAktiv)") {
                ForEach(1...7, id: \.self) { t in
                    let m = Ablage.limits[t] ?? 0
                    HStack { Text(["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"][t - 1])
                        Spacer(); Text(m > 0 ? dauer(m) : "kein Limit").foregroundStyle(.secondary) }
                }
            }
            if Ablage.gesperrtSeit != nil {
                Section { Button("Sperre für heute aufheben", role: .destructive) { Sperre.aus(); App.statusMelden() } }
            }
            if let f = fehler { Section { Text(f).foregroundStyle(.red) } }
        }
        .navigationTitle("Eltern-Bereich")
        .onChange(of: auswahl) { _, neu in Ablage.auswahl = neu; Sperre.planen(); Sperre.handsperreAnwenden(); App.statusMelden() }
        .onChange(of: erlaubt) { _, neu in Ablage.erlaubt = neu; Sperre.planen(); Sperre.handsperreAnwenden(); App.statusMelden() }
    }

    private func anzahl(_ s: FamilyActivitySelection) -> Int {
        s.applicationTokens.count + s.categoryTokens.count + s.webDomainTokens.count
    }
}

/// Bereich für den Vater (eigener Code, vom Server geprüft): Ortung während seiner Zeit aus- und einschalten.
/// Am Ende der Vaterzeit schaltet sie sich von selbst wieder ein.
struct VaterBereich: View {
    let code: String
    @State var stand: Server.VaterStand
    @State private var laeuft = false
    @State private var fehler: String?

    var body: some View {
        List {
            Section {
                HStack {
                    Text("Ortung"); Spacer()
                    Text(stand.ausBis == nil ? "an" : "aus").foregroundStyle(.secondary)
                }
                if let b = stand.ausBis {
                    Text("Schaltet sich am \(datum(b)) Uhr von selbst wieder ein.")
                    Button("Ortung wieder einschalten") { tun("ort_an") }.disabled(laeuft)
                } else if let z = stand.zeitBis {
                    Button("Ortung ausschalten bis \(datum(z)) Uhr", role: .destructive) { tun("ort_aus") }.disabled(laeuft)
                } else {
                    Text("Ausschalten geht nur, während die Kinder bei dir sind. Gerade ist keine Zeit eingetragen.")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("Solange die Ortung aus ist, wird kein Standort übertragen. Am Ende deiner Zeit schaltet sie sich automatisch wieder ein.")
            }
            if let f = fehler { Section { Text(f).foregroundStyle(.red) } }
        }
        .navigationTitle("Vater-Bereich")
    }

    private func datum(_ d: Date) -> String {
        d.formatted(.dateTime.day(.twoDigits).month(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "de_DE")))
    }

    private func tun(_ aktion: String) {
        laeuft = true
        fehler = nil
        Task { @MainActor in
            let s = await Server.vater(code: code, aktion: aktion)
            if s.ok { stand = s } else { fehler = s.text }
            laeuft = false
        }
    }
}
