import AppIntents
import SwiftUI

// MARK: Ações para os Atalhos e a Siri

struct IniciarAlertas: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Iniciar alertas"
    static var description = IntentDescription("Liga os alertas de estrada sem abrir a app.")
    func perform() async throws -> some IntentResult {
        await MainActor.run { Servico.shared.iniciar() }
        return .result()
    }
}

struct AbrirAlertas: AppIntent {
    static var title: LocalizedStringResource = "Abrir e iniciar alertas"
    static var description = IntentDescription("Abre a app e liga os alertas.")
    static var openAppWhenRun = true
    func perform() async throws -> some IntentResult {
        await MainActor.run { Servico.shared.iniciar() }
        return .result()
    }
}

struct PararAlertas: AppIntent {
    static var title: LocalizedStringResource = "Parar alertas"
    func perform() async throws -> some IntentResult {
        await MainActor.run { Servico.shared.parar() }
        return .result()
    }
}

struct MarcarPolicia: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Marcar polícia"
    func perform() async throws -> some IntentResult {
        await MainActor.run { _ = Servico.shared.marcarPolicia() }
        return .result()
    }
}

struct Atalhos: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: IniciarAlertas(), phrases: ["Iniciar \(.applicationName)"], shortTitle: "Iniciar alertas", systemImageName: "car.fill")
        AppShortcut(intent: PararAlertas(), phrases: ["Parar \(.applicationName)"], shortTitle: "Parar alertas", systemImageName: "stop.fill")
        AppShortcut(intent: MarcarPolicia(), phrases: ["Polícia em \(.applicationName)"], shortTitle: "Marcar polícia", systemImageName: "shield.fill")
    }
}

// MARK: Ecrã

@main struct AlertasApp: App {
    var body: some Scene { WindowGroup { Ecra().environmentObject(Servico.shared).preferredColorScheme(.dark) } }
}

struct Ecra: View {
    @EnvironmentObject var s: Servico
    @State private var definicoes = false

    var cor: Color {
        switch s.proximo?.tipo {
        case .radar, .media: return .yellow
        case .acidente: return .orange
        case .policia: return .blue
        default: return Color(white: 0.13)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(s.proximo?.titulo ?? (s.ligado ? "Sem alertas" : "Desligado")).font(.system(size: 42, weight: .bold)).minimumScaleFactor(0.6)
                Text(detalhe).font(.title2)
            }
            .foregroundStyle(s.proximo == nil || s.proximo?.tipo == .policia ? Color.white : Color.black)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading).padding(.horizontal, 22)
            .background(cor.ignoresSafeArea(edges: .top))

            Spacer()
            HStack(spacing: 24) {
                VStack(spacing: 0) {
                    Text("\(s.kmh)").font(.system(size: 130, weight: .bold)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                    Text("km/h").foregroundStyle(.secondary)
                }
                Text(s.limite > 0 ? "\(s.limite)" : "–").font(.system(size: 36, weight: .bold))
                    .foregroundStyle(s.limite > 0 ? Color.black : Color.gray)
                    .frame(width: 96, height: 96)
                    .background(Circle().fill(s.limite > 0 ? Color.white : Color.clear))
                    .overlay(Circle().strokeBorder(s.limite > 0 ? Color.red : Color.gray, lineWidth: 11))
                    .accessibilityLabel(s.limite > 0 ? "Limite \(s.limite)" : "Limite desconhecido")
            }
            if let m = s.media { Text(m).font(.title2).padding(.top, 8) }
            Spacer()

            if s.permissao != .authorizedAlways {
                Button("Autorizar localização «Sempre»") {
                    if s.permissao == .denied || s.permissao == .restricted || s.permissao == .authorizedWhenInUse {
                        s.pedirPermissao()
                        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                    } else { s.pedirPermissao() }
                }.padding(.bottom, 12)
            }
            HStack(spacing: 12) {
                Button { s.ligado ? s.parar() : s.iniciar() } label: { Text(s.ligado ? "Parar" : "Iniciar").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(.borderedProminent).tint(s.ligado ? .gray : .green)
                Button { s.marcarPolicia() } label: { Text("Polícia aqui").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(.borderedProminent).tint(.blue).disabled(!s.ligado)
                Button { definicoes = true } label: { Image(systemName: "gearshape.fill").frame(minWidth: 30, minHeight: 44) }
                    .buttonStyle(.bordered).accessibilityLabel("Definições")
            }.font(.headline).padding(16)
        }
        .background((s.excesso ? Color(red: 0.65, green: 0.05, blue: 0.1) : Color.black).ignoresSafeArea())
        .onChange(of: s.ligado) { _, l in UIApplication.shared.isIdleTimerDisabled = l }
        .sheet(isPresented: $definicoes) { Definicoes() }
    }

    var detalhe: String {
        if let p = s.proximo { return "a \(p.metros) m" + (p.limite > 0 ? " · limite \(p.limite)" : "") }
        return s.mensagem
    }
}

struct Definicoes: View {
    @AppStorage("tolerancia") private var tolerancia = 5.0
    @AppStorage("tomtom") private var chave = ""
    @Environment(\.dismiss) private var fechar

    var body: some View {
        NavigationStack {
            Form {
                Section("Velocidade") { Stepper("Avisar \(Int(tolerancia)) km/h acima do limite", value: $tolerancia, in: 0...20, step: 1) }
                Section {
                    TextField("Chave TomTom", text: $chave).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("Acidentes") } footer: { Text("Opcional. Sem chave, a app não avisa de acidentes.") }
                Section { } footer: {
                    Text("Radares e limites: © colaboradores do OpenStreetMap (ODbL). Os dados podem falhar; a sinalização da estrada prevalece.")
                }
            }
            .navigationTitle("Definições").toolbar { Button("Fechar") { fechar() } }
        }
    }
}
