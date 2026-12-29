// GPS em segundo plano e voz. É isto que mantém os avisos com o ecrã desligado.
import AVFoundation
import CoreLocation
import SwiftUI
import UIKit

final class Voz: NSObject, AVSpeechSynthesizerDelegate {
    private let s = AVSpeechSynthesizer()
    override init() { super.init(); s.delegate = self }

    func dizer(_ t: String, urgente: Bool = false) {
        let a = AVAudioSession.sharedInstance()
        try? a.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? a.setActive(true)
        if urgente, s.isSpeaking { s.stopSpeaking(at: .word) }
        let u = AVSpeechUtterance(string: t)
        u.voice = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "pt-PT" }
            .max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "pt-PT")
        u.preUtteranceDelay = 0.3   // dá tempo ao Bluetooth do carro para acordar
        s.speak(u)
    }
    private func largar() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if !self.s.isSpeaking { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { largar() }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { largar() }
}

final class Servico: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = Servico()

    @Published var ligado = false
    @Published var kmh = 0
    @Published var limite = 0
    @Published var excesso = false
    @Published var proximo: Proximo?
    @Published var media: String?
    @Published var mensagem = ""
    @Published var permissao: CLAuthorizationStatus = .notDetermined

    private let motor = Motor(), dados = Dados(), voz = Voz(), gps = CLLocationManager()
    private var ultimoIncidente = Date.distantPast, ultimoMovimento = Date(), ultimoFix: CLLocation?

    override init() {
        super.init()
        gps.delegate = self
        gps.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        gps.activityType = .automotiveNavigation
        gps.pausesLocationUpdatesAutomatically = false
        permissao = gps.authorizationStatus
        if let d = UserDefaults.standard.data(forKey: "policia"), let l = try? JSONDecoder().decode([Marca].self, from: d) { motor.policia = l }
    }

    func pedirPermissao() {
        if gps.authorizationStatus == .notDetermined { gps.requestWhenInUseAuthorization() } else { gps.requestAlwaysAuthorization() }
    }

    func iniciar() {
        guard gps.authorizationStatus == .authorizedAlways || gps.authorizationStatus == .authorizedWhenInUse else {
            mensagem = "Falta autorizar a localização"; pedirPermissao(); return
        }
        ultimoMovimento = Date()
        guard !ligado else { return }
        ligado = true; mensagem = "À espera do GPS"
        dados.recomecar()
        dados.radares { [weak self] r in self?.motor.radares = r }
        gps.allowsBackgroundLocationUpdates = true
        gps.showsBackgroundLocationIndicator = true
        gps.startUpdatingLocation()
        voz.dizer("Alertas ligados")
    }

    func parar() {
        guard ligado else { return }
        ligado = false; gps.stopUpdatingLocation(); gps.allowsBackgroundLocationUpdates = false
        kmh = 0; limite = 0; excesso = false; proximo = nil; media = nil; mensagem = ""; ultimoFix = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    @discardableResult func marcarPolicia() -> Bool {
        guard let l = ultimoFix, -l.timestamp.timeIntervalSinceNow < 30 else { voz.dizer("Ainda não tenho GPS"); return false }
        let agora = Date().timeIntervalSince1970
        motor.policia = motor.policia.filter { agora - $0.t < 3 * 3600 } + [Marca(lat: l.coordinate.latitude, lon: l.coordinate.longitude, t: agora)]
        UserDefaults.standard.set(try? JSONEncoder().encode(motor.policia), forKey: "policia")
        voz.dizer("Polícia marcada")
        return true
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) { permissao = m.authorizationStatus }

    func locationManager(_ m: CLLocationManager, didUpdateLocations ls: [CLLocation]) {
        guard ligado, let l = ls.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 60, -l.timestamp.timeIntervalSinceNow < 10 else { return }
        let p = Ponto(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
        ultimoFix = l; mensagem = ""
        let ud = UserDefaults.standard
        motor.tolerancia = ud.object(forKey: "tolerancia") as? Double ?? 5
        dados.vias(p) { [weak self] v in self?.motor.vias = v }

        let chave = ud.string(forKey: "tomtom") ?? ""
        if !chave.isEmpty, -ultimoIncidente.timeIntervalSinceNow > 120 {
            ultimoIncidente = Date()
            Dados.incidentes(p, chave: chave) { [weak self] i in if let i { self?.motor.incidentes = i } }
        }
        let avisos = motor.processar(Leitura(p: p, velocidade: max(0, l.speed), rumo: l.course >= 0 ? l.course : nil, t: l.timestamp.timeIntervalSince1970))
        for a in avisos { voz.dizer(a.voz, urgente: a.tipo == .radar) }

        kmh = Int(motor.kmh.rounded()); limite = motor.limite; excesso = motor.emExcesso; proximo = motor.proximo
        media = motor.media.map { "Média \($0.atual)" + ($0.limite > 0 ? " · limite \($0.limite)" : "") }

        // Rede de segurança: 20 minutos parado e desliga-se, mesmo que o automatismo de paragem falhe.
        if motor.kmh > 5 { ultimoMovimento = Date() } else if -ultimoMovimento.timeIntervalSinceNow > 1200 { parar() }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError e: Error) { if ligado { mensagem = "Sem sinal de GPS" } }
}
