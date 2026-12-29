import Foundation
func confirma(_ c: Bool, _ m: String) { print((c ? "ok   " : "FALHA ") + m); if !c { falhas += 1 } }
var falhas = 0
let d = URL(fileURLWithPath: CommandLine.arguments[1])
func novo() -> Motor {
    let m = Motor(); m.radares = Radar.ler(try! Data(contentsOf: d.appendingPathComponent("radares.json")))!; return m
}
func viagem(_ m: Motor, de a: Double, ate b: Double, kmh: Double, lon: Double = -9.2, t0: Double = 0) -> (vozes: [(Double, String)], limites: [Int]) {
    var v: [(Double, String)] = [], ls: [Int] = [], la = a, t = t0, q = Set<String>()
    let s = b > a ? 1.0 : -1.0
    while (b - la) * s > 0 {
        let p = Ponto(lat: la, lon: lon + Double.random(in: -3e-5...3e-5)), n = Quadricula.perto(p)
        if n != q { q = n; m.vias = n.flatMap { (try? Data(contentsOf: d.appendingPathComponent("v\($0).json"))).flatMap(Via.ler) ?? [] } }
        for x in m.processar(Leitura(p: p, velocidade: kmh / 3.6, rumo: s > 0 ? 0 : 180, t: t)) { v.append((la, x.voz)) }
        ls.append(m.limite); la += s * kmh / 3.6 / Geo.m; t += 1
    }
    return (v, ls)
}
let n = viagem(novo(), de: 38.7005, ate: 38.758, kmh: 78)
for x in n.vozes { print("   N", String(format: "%.4f", x.0), x.1) }
let tn = n.vozes.map(\.1)
confirma(tn.filter { $0.hasPrefix("Radar a") }.count == 1, "radares em par dão um só aviso; os de outra rua e do sentido contrário não avisam")
confirma(tn.contains { $0.hasPrefix("Radar a") && $0.hasSuffix("limite 50") }, "diz o limite do radar")
confirma(tn.contains("Atenção, limite 50"), "avisa excesso de velocidade")
confirma(tn.contains { $0.hasPrefix("Velocidade média a") }, "avisa troço de velocidade média")
confirma(tn.contains { $0.hasPrefix("Fim do troço. Média de 7") }, "dá a média no fim do troço")
confirma(!n.limites.contains(30), "não apanha o limite da rua que cruza")
confirma(n.limites.last == 80, "limite por sentido (80 para norte)")
let s = viagem(novo(), de: 38.758, ate: 38.7005, kmh: 60)
for x in s.vozes { print("   S", String(format: "%.4f", x.0), x.1) }
confirma(s.limites.contains(70), "limite por sentido (70 para sul)")
confirma(s.vozes.contains { $0.1.hasPrefix("Radar a") && $0.1.hasSuffix("limite 60") }, "radar com sentido avisa quem vai para sul")
let r = viagem(novo(), de: 38.7255 - 0.01, ate: 38.75, kmh: 100).vozes.map(\.1)
confirma(r.contains { $0.hasPrefix("A tua média é") }, "avisa se a média passar o limite: \(r.filter { $0.contains("dia") })")
let m = novo(); m.radares = []; m.policia = [Marca(lat: 38.74, lon: -9.2, t: 0), Marca(lat: 38.73, lon: -9.2, t: -4 * 3600)]
m.incidentes = [Incidente(id: "a", nome: "Acidente", pts: [Ponto(lat: 38.755, lon: -9.2)])]
let p = viagem(m, de: 38.725, ate: 38.758, kmh: 70).vozes.map(\.1); print("  ", p)
confirma(p.filter { $0.hasPrefix("Polícia") }.count == 1 && p.contains { $0.hasPrefix("Acidente a") }, "polícia marcada, marca antiga ignorada, acidente")
confirma(viagem(novo(), de: 38.7005, ate: 38.702, kmh: 5).vozes.isEmpty, "calada quando quase parado")
confirma(Motor.distancia(1000) == "1 quilómetro" && Motor.distancia(1520) == "1,5 quilómetros" && Motor.distancia(430) == "450 metros", "distâncias por extenso")
print(falhas == 0 ? "TUDO CERTO" : "\(falhas) FALHAS"); exit(falhas == 0 ? 0 : 1)
