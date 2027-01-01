import SwiftUI

@main
struct ChienCamApp: App {
    @StateObject private var station = Station()
    var body: some Scene {
        WindowGroup { Root().environmentObject(station).preferredColorScheme(.dark).tint(Color("Bleu")) }
    }
}

struct Root: View {
    @EnvironmentObject var s: Station
    @AppStorage("cc_code") var code = ""
    @AppStorage("cc_turn") var relay = ""
    @AppStorage("cc_run") var wasRunning = false

    var body: some View {
        NavigationStack {
            Group { if s.running { Live() } else { setup } }
                .navigationTitle("ChienCam")
        }
        .onAppear { if wasRunning { go() } }
        .onChange(of: s.running) { wasRunning = $0 }
    }

    func go() {
        s.start(code: code.trimmingCharacters(in: .whitespacesAndNewlines), relay: relay.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var setup: some View {
        Form {
            Section {
                TextField("Code secret", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Mot de passe du relais", text: $relay)
            } header: { Text("Mêmes infos que sur ton autre iPhone") } footer: {
                Text("Le code secret est celui de la page web. Le mot de passe du relais est celui de Metered.")
            }
            Section {
                Button(action: go) { Label("Démarrer l'écoute", systemImage: "ear").frame(maxWidth: .infinity).fontWeight(.semibold) }
            } footer: {
                Text(s.problem ?? "Ce téléphone sera la Station, à laisser près du chien et branché.")
                    .foregroundStyle(s.problem == nil ? Color.secondary : Color.red)
            }
        }
    }
}

struct Live: View {
    @EnvironmentObject var s: Station
    var color: Color {
        switch s.light { case .live: return .green; case .ready: return Color("Bleu"); case .bad: return .red; default: return .orange }
    }
    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: s.listening ? "ear.fill" : "checkmark.shield.fill").font(.title2).foregroundStyle(color)
                    Text(s.status).fontWeight(.semibold)
                }.padding(.vertical, 6)
                HStack(spacing: 12) {
                    Image(systemName: "waveform").foregroundStyle(.secondary)
                    ProgressView(value: s.level).animation(.linear(duration: 0.3), value: s.level)
                }
            } footer: {
                Text("Verrouille l'iPhone ou reviens à l'accueil, l'écoute continue. Ne balaie pas l'app vers le haut dans le multitâche.")
            }
            Section("Alertes d'aboiement") {
                VStack(alignment: .leading) {
                    Text("Sensibilité")
                    Slider(value: $s.sensitivity, in: 1...10, step: 1) { Text("Sensibilité") }
                }
                Toggle("Notification sur mon téléphone (ntfy)", isOn: $s.push)
                Button { UIPasteboard.general.string = s.topic } label: {
                    Label("Copier mon adresse ntfy", systemImage: "doc.on.doc")
                }
            }
            if !s.log.isEmpty {
                Section("Journal") {
                    ForEach(s.log) { e in
                        HStack { Text(e.text); Spacer(); Text(e.time, style: .time).foregroundStyle(.secondary).monospacedDigit() }.font(.subheadline)
                    }
                }
            }
            Section {
                Button { s.flip() } label: { Label("Changer de caméra", systemImage: "arrow.triangle.2.circlepath.camera") }.disabled(!s.listening)
                Button(role: .destructive) { s.stop() } label: { Label("Arrêter l'écoute", systemImage: "stop.circle") }
            }
        }
    }
}
