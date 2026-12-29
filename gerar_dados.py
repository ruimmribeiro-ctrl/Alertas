"""Extrai de um ficheiro do OpenStreetMap os radares e os limites de velocidade.
Uso: python gerar_dados.py portugal.osm.pbf dados/"""
import collections, json, math, pathlib, re, sys
import osmium

PASSO = 0.05
CLASSES = {"motorway", "trunk", "primary", "secondary", "tertiary", "unclassified", "residential", "living_street",
           "motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link"}
ZONAS = {"PT:urban": 50, "PT:rural": 90, "PT:trunk": 100, "PT:motorway": 120, "PT:living_street": 20}

def vmax(s):
    if not s: return 0
    if s in ZONAS: return ZONAS[s]
    m = re.match(r"^(\d{1,3})(\s*km/h)?$", s.split(";")[0].strip())
    return int(m[1]) if m else 0

def rumo(a, b):
    x = (b[1] - a[1]) * math.cos(math.radians(a[0])); y = b[0] - a[0]
    return round(math.degrees(math.atan2(x, y)) % 360)

class Relacoes(osmium.SimpleHandler):
    def __init__(s): super().__init__(); s.r = []; s.nos = set()
    def relation(s, r):
        t = r.tags.get("enforcement")
        if r.tags.get("type") != "enforcement" or t not in ("maxspeed", "average_speed", "traffic_signals"): return
        m = collections.defaultdict(list)
        for x in r.members:
            if x.type == "n": m[x.role].append(x.ref); s.nos.add(x.ref)
        s.r.append((r.id, t, vmax(r.tags.get("maxspeed")), dict(m)))

class Mapa(osmium.SimpleHandler):
    def __init__(s, nos):
        super().__init__(); s.nos = nos; s.pos = {}; s.cam = {}; s.q = collections.defaultdict(list)
    def node(s, n):
        cam = n.tags.get("highway") == "speed_camera"
        if cam or n.id in s.nos:
            s.pos[n.id] = (n.location.lat, n.location.lon)
            if cam: s.cam[n.id] = vmax(n.tags.get("maxspeed"))
    def way(s, w):
        h = w.tags.get("highway")
        if h not in CLASSES or w.tags.get("area") == "yes": return
        v = vmax(w.tags.get("maxspeed")) or {"motorway": 120, "living_street": 20}.get(h, 0)
        um = w.tags.get("oneway"); inv = um == "-1"
        unico = um in ("yes", "1", "true", "-1") or (h == "motorway" and um != "no") or w.tags.get("junction") == "roundabout"
        pts = [(round(n.lat * 1e5), round(n.lon * 1e5)) for n in w.nodes if n.location.valid()]
        f, b = vmax(w.tags.get("maxspeed:forward")) or v, vmax(w.tags.get("maxspeed:backward")) or v
        if inv: pts.reverse(); f, b = b, f
        if len(pts) < 2: return
        l = [f, b, int(unico), *pts[0]]
        for a, c in zip(pts, pts[1:]): l += [c[0] - a[0], c[1] - a[1]]
        k = PASSO * 1e5; sitios = set()
        for a, c in zip(pts, pts[1:]):   # todas as quadrículas por onde cada segmento passa
            n = int(max(abs(c[0] - a[0]), abs(c[1] - a[1])) / (k / 10)) + 1
            for i in range(n + 1):
                sitios.add((math.floor((a[0] + (c[0] - a[0]) * i / n) / k), math.floor((a[1] + (c[1] - a[1]) * i / n) / k)))
        for x in sitios: s.q[x].append(l)

def main(origem, destino):
    R = Relacoes(); R.apply_file(origem)
    M = Mapa(R.nos); M.apply_file(origem, locations=True)
    # nó -> [limite, tipo, rumo, troço]; tipo: 0 fixo, 1 início de média, 2 fim de média, 3 semáforo
    rad = {(n, 0): [v, 0, -1, 0] for n, v in M.cam.items()}
    for i, (rid, t, v, m) in enumerate(R.r, 1):
        P = lambda papel: [n for n in m.get(papel, []) if n in M.pos]
        de, ate, ap = P("from"), P("to"), P("device")
        if t == "average_speed" and de and ate:
            r = rumo(M.pos[de[0]], M.pos[ate[0]]) if len(de) == 1 else -1
            # Num troço longo e curvo, o rumo direto pode enganar; só o usamos até 3 km.
            d = 111195 * math.hypot(M.pos[de[0]][0] - M.pos[ate[0]][0], (M.pos[de[0]][1] - M.pos[ate[0]][1]) * .78)
            if d > 3000: r = -1
            for n in de: rad.pop((n, 0), None); rad[(n, rid)] = [v, 1, r, i]
            for n in ate: rad.pop((n, 0), None); rad[(n, rid)] = [v, 2, -1, i]
            for n in ap: rad.pop((n, 0), None)
        else:
            for n in ap:
                x = rad.setdefault((n, 0), [0, 0, -1, 0])
                x[0] = x[0] or v
                if t == "traffic_signals": x[1] = 3
                if len(de) == 1 and de[0] != n and len([1 for q in R.r if n in q[3].get("device", [])]) == 1:
                    x[2] = rumo(M.pos[de[0]], M.pos[n])
    d = pathlib.Path(destino); d.mkdir(parents=True, exist_ok=True)
    for f in d.glob("*.json"): f.unlink()
    l = [[round(M.pos[n][0], 5), round(M.pos[n][1], 5), *x] for (n, _), x in rad.items() if n in M.pos]
    (d / "radares.json").write_text(json.dumps(l, separators=(",", ":")))
    for (a, b), v in M.q.items(): (d / f"v{a}_{b}.json").write_text(json.dumps(v, separators=(",", ":")))
    print(f"{len(l)} radares, {len(M.q)} quadrículas, {sum(f.stat().st_size for f in d.glob('*.json')) / 1e6:.1f} MB")
    return len(l)

if __name__ == "__main__":
    main(*sys.argv[1:3])
