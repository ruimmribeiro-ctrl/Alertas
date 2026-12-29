// Radares e limites: vêm dentro da app e atualizam-se sozinhos a partir do GitHub.
import Foundation

final class Dados {
    private let fila = DispatchQueue(label: "dados")
    private let base = URL(string: Bundle.main.object(forInfoDictionaryKey: "DadosURL") as? String ?? "")
    private let pasta: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("dados")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private var quadriculas: [String: [Via]] = [:]
    private var atual = Set<String>(), aPedir = Set<String>()

    /// Cópia mais recente guardada no telemóvel ou, se não houver, a que veio com a app.
    private func ler(_ nome: String) -> Data? {
        (try? Data(contentsOf: pasta.appendingPathComponent(nome)))
            ?? Bundle.main.resourceURL.flatMap { try? Data(contentsOf: $0.appendingPathComponent("dados/" + nome)) }
    }

    private func atualizar(_ nome: String, dias: Double, valido: @escaping (Data) -> Bool, pronto: @escaping () -> Void) {
        let f = pasta.appendingPathComponent(nome)
        if let d = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date,
           -d.timeIntervalSinceNow < dias * 86400 { return }
        guard let base, base.scheme == "https", aPedir.insert(nome).inserted else { return }
        URLSession.shared.dataTask(with: base.appendingPathComponent(nome)) { d, r, _ in
            self.fila.async {
                // Só volta a tentar no próximo arranque se falhar, para não insistir durante a viagem.
                guard let d, (r as? HTTPURLResponse)?.statusCode == 200, valido(d) else { return }
                try? d.write(to: f, options: .atomic)
                self.aPedir.remove(nome)
                pronto()
            }
        }.resume()
    }

    func recomecar() { fila.async { self.aPedir = [] } }

    func radares(_ feito: @escaping ([Radar]) -> Void) {
        fila.async {
            let ler = { if let d = self.ler("radares.json"), let r = Radar.ler(d) { DispatchQueue.main.async { feito(r) } } }
            ler()
            self.atualizar("radares.json", dias: 3, valido: { (Radar.ler($0)?.count ?? 0) > 20 }, pronto: ler)
        }
    }

    /// Entrega as vias à volta do carro, só quando muda de quadrícula.
    func vias(_ p: Ponto, _ feito: @escaping ([Via]) -> Void) {
        fila.async {
            let q = Quadricula.perto(p)
            guard q != self.atual else { return }
            self.atual = q
            self.quadriculas = self.quadriculas.filter { q.contains($0.key) }
            let entregar = { let v = self.quadriculas.values.flatMap { $0 }; DispatchQueue.main.async { feito(v) } }
            for n in q {
                let f = "v\(n).json"
                if self.quadriculas[n] == nil { self.quadriculas[n] = self.ler(f).flatMap(Via.ler) ?? [] }
                self.atualizar(f, dias: 30, valido: { Via.ler($0) != nil }) {
                    guard self.atual.contains(n) else { return }
                    self.quadriculas[n] = self.ler(f).flatMap(Via.ler) ?? []
                    entregar()
                }
            }
            entregar()
        }
    }

    // Acidentes (TomTom). Só funciona com a chave preenchida nas definições.
    private static let nomes = [1: "Acidente", 3: "Perigo na estrada", 8: "Estrada cortada", 11: "Estrada inundada", 14: "Carro avariado"]
    static func incidentes(_ p: Ponto, chave: String, _ feito: @escaping ([Incidente]?) -> Void) {
        var c = URLComponents(string: "https://api.tomtom.com/traffic/services/5/incidentDetails")!
        c.queryItems = [
            .init(name: "key", value: chave),
            .init(name: "bbox", value: String(format: "%.4f,%.4f,%.4f,%.4f", locale: Locale(identifier: "en_US_POSIX"),
                                              p.lon - 0.2, p.lat - 0.2, p.lon + 0.2, p.lat + 0.2)),
            .init(name: "fields", value: "{incidents{type,geometry{type,coordinates},properties{id,iconCategory}}}"),
            .init(name: "categoryFilter", value: "1,3,8,11,14"), .init(name: "timeValidityFilter", value: "present")]
        URLSession.shared.dataTask(with: c.url!) { d, r, _ in
            let l = (r as? HTTPURLResponse)?.statusCode == 200 ? d.flatMap(lerIncidentes) : nil
            DispatchQueue.main.async { feito(l) }
        }.resume()
    }
    static func lerIncidentes(_ d: Data) -> [Incidente]? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let l = j["incidents"] as? [[String: Any]] else { return nil }
        return l.compactMap { i in
            guard let g = i["geometry"] as? [String: Any], let pr = i["properties"] as? [String: Any], let id = pr["id"] as? String else { return nil }
            let cs = (g["coordinates"] as? [[Double]]) ?? (g["coordinates"] as? [Double]).map { [$0] } ?? []
            let pts = cs.filter { $0.count >= 2 }.map { Ponto(lat: $0[1], lon: $0[0]) }
            return pts.isEmpty ? nil : Incidente(id: "i" + id, nome: nomes[pr["iconCategory"] as? Int ?? 0] ?? "Incidente", pts: pts)
        }
    }
}
