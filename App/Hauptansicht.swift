import SwiftUI
import FamilyControls
import UserNotifications

/// Bewusst schlicht: Status für das Kind, alles andere hinter der Eltern-PIN.
struct Hauptansicht: View {
    @ObservedObject var ortung = Ortung.shared
    @State private var pinFrage = false
    @State private var pin = ""
    @State private var elternOffen = false
    @State private var stand = Date()
    private let takt = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        let _ = stand   // neu zeichnen, wenn sich etwas geändert hat (Takt oder Server-Antwort)
        return NavigationStack {
            List {
                Section {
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
                }
                Section("Bildschirmzeit heute") {
                    let m = Ablage.limitHeute
                    zeile("Tageslimit", m > 0 ? dauer(m) : "kein Limit", true)
                    if Ablage.gesperrtSeit != nil {
                        Text("Für heute aufgebraucht. Morgen geht es wieder.").foregroundStyle(.red)
                    }
                }
                if ortung.status != .authorizedAlways {
                    Section {
                        Text("Bitte in den Einstellungen bei Kinderzeit → Standort „Immer“ wählen.")
                        Button("Einstellungen öffnen") {
                            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                        }
                    }
                }
                Section {
                    Button("Eltern-Bereich") { pin = ""; pinFrage = true }
                } footer: {
                    Text("Version " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"))
                }
            }
            .navigationTitle(Ablage.name.isEmpty ? "Kinderzeit" : "Kinderzeit – \(Ablage.name)")
            .navigationDestination(isPresented: $elternOffen) { ElternBereich() }
            .alert("Eltern-PIN", isPresented: $pinFrage) {
                SecureField("PIN", text: $pin).keyboardType(.numberPad)
                Button("Öffnen") { elternOffen = !Ablage.elternPIN.isEmpty && pin == Ablage.elternPIN }
                Button("Abbrechen", role: .cancel) {}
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
        .onChange(of: auswahl) { _, neu in Ablage.auswahl = neu; Sperre.planen(); App.statusMelden() }
        .onChange(of: erlaubt) { _, neu in Ablage.erlaubt = neu; Sperre.planen(); App.statusMelden() }
    }

    private func anzahl(_ s: FamilyActivitySelection) -> Int {
        s.applicationTokens.count + s.categoryTokens.count + s.webDomainTokens.count
    }
}
