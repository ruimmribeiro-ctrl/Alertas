// Lógica dos avisos. Só usa Foundation, para poder ser testada fora do iPhone.
import Foundation

struct Ponto { var lat: Double; var lon: Double }

enum Geo {
    static let m = 111_195.0
    static func xy(_ p: Ponto, _ o: Ponto) -> (x: Double, y: Double) {
        ((p.lon - o.lon) * m * cos(o.lat * .pi / 180), (p.lat - o.lat) * m)
    }
    static func dist(_ a: Ponto, _ b: Ponto) -> Double { let d = xy(b, a); return (d.x * d.x + d.y * d.y).squareRoot() }
    static func rumo(_ a: Ponto, _ b: Ponto) -> Double {
        let d = xy(b, a); return (atan2(d.x, d.y) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
    static func dif(_ a: Double, _ b: Double) -> Double {
        abs((a - b + 540).truncatingRemainder(dividingBy: 360) - 180)
    }
    /// Distância ao longo do rumo (positiva = à frente) e distância para o lado.
    static func relativo(_ p: Ponto, de o: Ponto, rumo r: Double) -> (frente: Double, lado: Double) {
        let d = xy(p, o), a = r * .pi / 180
        return (d.x * sin(a) + d.y * cos(a), abs(d.x * cos(a) - d.y * sin(a)))
    }
    static func distSegmento(_ p: Ponto, _ a: Ponto, _ b: Ponto) -> Double {
        let A = xy(a, p), B = xy(b, p), dx = B.x - A.x, dy = B.y - A.y, q = dx * dx + dy * dy
        let t = q == 0 ? 0 : max(0, min(1, -(A.x * dx + A.y * dy) / q))
        let x = A.x + t * dx, y = A.y + t * dy
        return (x * x + y * y).squareRoot()
    }
}

struct Radar {
    enum Tipo: Int { case fixo = 0, inicioMedia, fimMedia, semaforo }
    var p: Ponto; var limite: Int; var tipo: Tipo; var rumo: Double?; var troco: Int
    var id: String { "r\(Int(p.lat * 1e5))_\(Int(p.lon * 1e5))_\(tipo.rawValue)" }

    /// radares.json: [[lat, lon, limite, tipo, rumo, troço], ...] com rumo -1 se desconhecido.
    static func ler(_ d: Data) -> [Radar]? {
        guard let l = try? JSONDecoder().decode([[Double]].self, from: d) else { return nil }
        return l.compactMap { v in
            guard v.count >= 6, let t = Tipo(rawValue: Int(v[3])) else { return nil }
            return Radar(p: Ponto(lat: v[0], lon: v[1]), limite: Int(v[2]), tipo: t, rumo: v[4] < 0 ? nil : v[4], troco: Int(v[5]))
        }
    }
}

struct Via {
    var frente: Int; var tras: Int; var sentidoUnico: Bool; var pts: [Ponto]
    var minLat = 0.0, maxLat = 0.0, minLon = 0.0, maxLon = 0.0

    /// Quadrícula: [[limite, limite inverso, sentido único, lat, lon, dlat, dlon, ...], ...] em 1e-5 graus.
    static func ler(_ d: Data) -> [Via]? {
        guard let l = try? JSONDecoder().decode([[Int]].self, from: d) else { return nil }
        return l.compactMap { v in
            guard v.count >= 7, v.count % 2 == 1 else { return nil }
            var la = 0, lo = 0, pts: [Ponto] = []
            for i in stride(from: 3, to: v.count, by: 2) {
                la += v[i]; lo += v[i + 1]
                pts.append(Ponto(lat: Double(la) / 1e5, lon: Double(lo) / 1e5))
            }
            var via = Via(frente: v[0], tras: v[1], sentidoUnico: v[2] == 1, pts: pts)
            via.minLat = pts.map(\.lat).min()!; via.maxLat = pts.map(\.lat).max()!
            via.minLon = pts.map(\.lon).min()!; via.maxLon = pts.map(\.lon).max()!
            return via
        }
    }
}

enum Quadricula {
    static let passo = 0.05
    static func nome(_ p: Ponto, _ di: Int = 0, _ dj: Int = 0) -> String {
        "\(Int((p.lat / passo).rounded(.down)) + di)_\(Int((p.lon / passo).rounded(.down)) + dj)"
    }
    /// A quadrícula do carro e as vizinhas a menos de cerca de 1 km.
    static func perto(_ p: Ponto) -> Set<String> {
        var s = Set<String>()
        for a in [-0.01, 0, 0.01] { for b in [-0.012, 0, 0.012] { s.insert(nome(Ponto(lat: p.lat + a, lon: p.lon + b))) } }
        return s
    }
}

struct Incidente { var id: String; var nome: String; var pts: [Ponto] }
struct Marca: Codable { var lat: Double; var lon: Double; var t: Double }

struct Leitura {
    var p: Ponto; var velocidade: Double   // m/s
    var rumo: Double?; var t: Double       // segundos
}

struct Aviso: Equatable {
    enum Tipo: String { case radar, media, policia, acidente, velocidade }
    var tipo: Tipo; var voz: String
}

struct Proximo: Equatable { var tipo: Aviso.Tipo; var titulo: String; var metros: Int; var limite: Int }

final class Motor {
    var radares: [Radar] = []
    var vias: [Via] = []
    var incidentes: [Incidente] = []
    var policia: [Marca] = []
    var tolerancia = 5.0

    private(set) var kmh = 0.0
    private(set) var limite = 0
    private(set) var proximo: Proximo?
    private(set) var media: (atual: Int, limite: Int)?
    private(set) var rumo: Double?

    private var candidato = -1, ancora: Ponto?, ultima: Leitura?
    private var avisado: [String: Double] = [:]
    private var ditos: [(p: Ponto, t: Double)] = []
    private var excessoDesde: Double?, ultimoExcesso = -1e9
    private var troco: (id: Int, limite: Int, t0: Double, metros: Double, avisou: Bool)?

    static func distancia(_ m: Double) -> String {
        if m < 950 { return "\(max(50, Int((m / 50).rounded()) * 50)) metros" }
        let k = (m / 100).rounded() / 10
        if k == 1 { return "1 quilómetro" }
        return (k == k.rounded() ? "\(Int(k))" : "\(k)".replacingOccurrences(of: ".", with: ",")) + " quilómetros"
    }

    func processar(_ l: Leitura) -> [Aviso] {
        var out: [Aviso] = []
        kmh = l.velocidade * 3.6 < 2 ? 0 : l.velocidade * 3.6
        if let r = l.rumo, kmh >= 8 { rumo = r } else if let a = ancora, Geo.dist(a, l.p) > 15 { rumo = Geo.rumo(a, l.p) }
        if ancora == nil || Geo.dist(ancora!, l.p) > 15 { ancora = l.p }
        let andou = ultima.map { l.t - $0.t < 10 ? Geo.dist($0.p, l.p) : 0 } ?? 0
        if let u = ultima, l.t - u.t > 120 { troco = nil }
        ultima = l
        guard let r = rumo, kmh >= 8 else { proximo = nil; excessoDesde = nil; troco?.metros += andou; atualizarMedia(l.t); return out }

        let v = limiteAqui(l.p, r)
        if v == candidato { limite = v }
        candidato = v

        out += seguirTroco(l, andou, r)
        out += aFrente(l, r)

        if limite > 0, kmh > Double(limite) + tolerancia {
            if excessoDesde == nil { excessoDesde = l.t }
            if l.t - excessoDesde! >= 2, l.t - ultimoExcesso >= 30 {
                ultimoExcesso = l.t
                out.append(Aviso(tipo: .velocidade, voz: "Atenção, limite \(limite)"))
            }
        } else { excessoDesde = nil }
        return out
    }

    var emExcesso: Bool { limite > 0 && kmh > Double(limite) + tolerancia }

    private func limiteAqui(_ p: Ponto, _ r: Double) -> Int {
        var melhor = 1e9, res = 0
        let ml = 0.0004, mo = 0.0005
        for w in vias where p.lat > w.minLat - ml && p.lat < w.maxLat + ml && p.lon > w.minLon - mo && p.lon < w.maxLon + mo {
            for i in 1..<w.pts.count {
                let a = w.pts[i - 1], b = w.pts[i], d = Geo.distSegmento(p, a, b)
                if d > 30 { continue }
                let df = Geo.dif(Geo.rumo(a, b), r), frente = w.sentidoUnico || df <= 90, ang = frente ? df : 180 - df
                if ang > 40 { continue }
                let custo = d + ang * 0.4
                if custo < melhor { melhor = custo; res = frente ? w.frente : w.tras }
            }
        }
        return res
    }

    private func aFrente(_ l: Leitura, _ r: Double) -> [Aviso] {
        var lista: [(id: String, prox: Proximo, d: Double)] = []
        let alcance = max(250, min(1200, l.velocidade * 20)), longe = max(800, min(3000, l.velocidade * 70))
        func visivel(_ p: Ponto, _ max: Double, _ folga: Double) -> Double? {
            let x = Geo.relativo(p, de: l.p, rumo: r)
            return x.frente > 0 && x.frente < max && x.lado < folga + 0.15 * x.frente ? x.frente : nil
        }
        let dl = 0.012, dn = 0.016
        for x in radares where abs(x.p.lat - l.p.lat) < dl && abs(x.p.lon - l.p.lon) < dn && x.tipo != .fimMedia {
            if let q = x.rumo, Geo.dif(q, r) > 70 { continue }
            guard let d = visivel(x.p, alcance, 35) else { continue }
            let nome = x.tipo == .inicioMedia ? "Velocidade média" : x.tipo == .semaforo ? "Semáforo com radar" : "Radar"
            lista.append((x.id, Proximo(tipo: x.tipo == .inicioMedia ? .media : .radar, titulo: nome, metros: Int(d), limite: x.limite), d))
        }
        for m in policia where l.t - m.t < 3 * 3600 {
            if let d = visivel(Ponto(lat: m.lat, lon: m.lon), alcance, 40) {
                lista.append(("p\(m.t)", Proximo(tipo: .policia, titulo: "Polícia", metros: Int(d), limite: 0), d))
            }
        }
        for i in incidentes {
            if let d = i.pts.compactMap({ visivel($0, longe, 60) }).min() {
                lista.append((i.id, Proximo(tipo: .acidente, titulo: i.nome, metros: Int(d), limite: 0), d))
            }
        }
        lista.sort { $0.d < $1.d }
        proximo = lista.first?.prox
        var out: [Aviso] = []
        for x in lista where l.t - (avisado[x.id] ?? -1e9) > 600 {
            avisado[x.id] = l.t
            // Radares em par (um por sentido, no mesmo local) dão um só aviso.
            if x.prox.tipo == .radar, let rd = radares.first(where: { $0.id == x.id }) {
                ditos.removeAll { l.t - $0.t > 120 }
                if ditos.contains(where: { Geo.dist($0.p, rd.p) < 60 }) { continue }
                ditos.append((rd.p, l.t))
            }
            out.append(Aviso(tipo: x.prox.tipo, voz: "\(x.prox.titulo) a \(Motor.distancia(x.d))" + (x.prox.limite > 0 ? ", limite \(x.prox.limite)" : "")))
        }
        return out
    }

    private func seguirTroco(_ l: Leitura, _ andou: Double, _ r: Double) -> [Aviso] {
        var out: [Aviso] = []
        troco?.metros += andou
        for x in radares where x.troco > 0 && Geo.dist(x.p, l.p) < 45 {
            if x.tipo == .inicioMedia, troco?.id != x.troco, x.rumo == nil || Geo.dif(x.rumo!, r) < 70 {
                troco = (x.troco, x.limite, l.t, 0, false)
            } else if x.tipo == .fimMedia, let t = troco, t.id == x.troco, t.metros > 200 {
                out.append(Aviso(tipo: .media, voz: "Fim do troço. Média de \(Int((t.metros / max(1, l.t - t.t0) * 3.6).rounded()))"))
                troco = nil
            }
        }
        if let t = troco, t.metros > 25_000 || l.t - t.t0 > 1800 { troco = nil }
        atualizarMedia(l.t)
        if let t = troco, let m = media, t.limite > 0, t.metros > 500, m.atual > t.limite, !t.avisou {
            troco?.avisou = true
            out.append(Aviso(tipo: .media, voz: "A tua média é \(m.atual), limite \(t.limite)"))
        }
        return out
    }

    private func atualizarMedia(_ agora: Double) {
        guard let t = troco, agora > t.t0 else { media = nil; return }
        media = (Int((t.metros / (agora - t.t0) * 3.6).rounded()), t.limite)
    }
}
