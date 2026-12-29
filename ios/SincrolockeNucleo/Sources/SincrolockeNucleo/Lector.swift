import Foundation

/// Lector de memoria de HeartGold/SoulSilver en tiempo real (equivalente 1:1 a `cliente/lector.py`).
/// Las estructuras proceden de https://github.com/pret/pokeheartgold
public protocol MemoriaDS {
    func leer(_ direccion: UInt32, _ tam: Int) -> Data?
}

public enum Lector {
    public static let ramBase: UInt32 = 0x02000000
    public static let ramTam: Int = 0x400000
    public static let firmas: [Data] = [
        Data([0x50,0x4F,0x4B,0x45,0x4D,0x4F,0x4E,0x20,0x48,0x47,0x00,0x00,0x49,0x50,0x4B]), // POKEMON HG\0\0IPK
        Data([0x50,0x4F,0x4B,0x45,0x4D,0x4F,0x4E,0x20,0x53,0x53,0x00,0x00,0x49,0x50,0x47]), // POKEMON SS\0\0IPG
    ]
    public static let cabecera1: Data = {
        var d = Data(count: 12)
        putU32(&d, 0, 1)
        putU32(&d, 4, 0x30)
        putU32(&d, 8, 0x60)
        return d
    }()
    public static let orden: [[Int]] = [
        [0,1,2,3],[0,1,3,2],[0,2,1,3],[0,3,1,2],[0,2,3,1],[0,3,2,1],[1,0,2,3],[1,0,3,2],
        [2,0,1,3],[3,0,1,2],[2,0,3,1],[3,0,2,1],[1,2,0,3],[1,3,0,2],[2,1,0,3],[3,1,0,2],
        [2,3,0,1],[3,2,0,1],[1,2,3,0],[1,3,2,0],[2,1,3,0],[3,1,2,0],[2,3,1,0],[3,2,1,0],
    ]
    private static let signos: [UInt16: Character] = {
        let chars = Array("¡¿!?,.…·/‘’“”„«»()♂♀+-*#=&~:;")
        var m: [UInt16: Character] = [:]
        for (i, ch) in chars.enumerated() {
            m[UInt16(0x1A9 + i)] = ch
        }
        m[0x1DE] = " "
        m[0x001] = " "
        m[0x1D2] = "%"
        m[0x1A3] = "ª"
        m[0x1A4] = "º"
        return m
    }()

    public static func u16(_ d: Data, _ o: Int) -> UInt16 {
        let a = d.startIndex + o
        return UInt16(d[a]) | (UInt16(d[a + 1]) << 8)
    }

    public static func u32(_ d: Data, _ o: Int) -> UInt32 {
        let a = d.startIndex + o
        return UInt32(d[a]) | (UInt32(d[a + 1]) << 8) | (UInt32(d[a + 2]) << 16) | (UInt32(d[a + 3]) << 24)
    }

    public static func putU16(_ d: inout Data, _ o: Int, _ v: UInt16) {
        let a = d.startIndex + o
        d[a] = UInt8(v & 0xFF)
        d[a + 1] = UInt8((v >> 8) & 0xFF)
    }

    public static func putU32(_ d: inout Data, _ o: Int, _ v: UInt32) {
        let a = d.startIndex + o
        d[a] = UInt8(v & 0xFF)
        d[a + 1] = UInt8((v >> 8) & 0xFF)
        d[a + 2] = UInt8((v >> 16) & 0xFF)
        d[a + 3] = UInt8((v >> 24) & 0xFF)
    }

    private static func letra(_ c: UInt16) -> Character {
        if (0x121...0x12A).contains(c), let s = UnicodeScalar(48 + Int(c - 0x121)) { return Character(s) }
        if (0x12B...0x144).contains(c), let s = UnicodeScalar(65 + Int(c - 0x12B)) { return Character(s) }
        if (0x145...0x15E).contains(c), let s = UnicodeScalar(97 + Int(c - 0x145)) { return Character(s) }
        if (0x15F...0x19E).contains(c), let s = UnicodeScalar(0xC0 + Int(c - 0x15F)) { return Character(s) }
        return signos[c] ?? "?"
    }

    public static func texto(_ b: Data) -> String {
        var r = ""
        var i = 0
        while i + 1 < b.count {
            let c = u16(b, i)
            if c == 0xFFFF { break }
            r.append(letra(c))
            i += 2
        }
        return r
    }

    public static func cifrar(_ d: Data, _ semilla: UInt32) -> Data {
        var out = Data(count: d.count)
        var s = semilla
        var i = 0
        while i + 1 < d.count {
            s = s &* 0x41C64E6D &+ 0x6073
            let w = u16(d, i) ^ UInt16(truncatingIfNeeded: s >> 16)
            putU16(&out, i, w)
            i += 2
        }
        return out
    }

    public enum ResultadoPokemon {
        case vacio
        case corrupto
        case ok([String: Any])
    }

    public static func pokemon(_ b: Data, curvas: [Int]? = nil) -> ResultadoPokemon {
        guard b.count >= 0x88 else { return .corrupto }
        let s = b.startIndex
        let pid = u32(b, 0)
        let fl = u16(b, 4)
        let suma = u16(b, 6)
        if b[s..<(s + 0x88)].allSatisfy({ $0 == 0 }) {
            return .vacio
        }
        let crudo = b[(s + 8)..<(s + 0x88)]
        let c = (fl & 2) != 0 ? Data(crudo) : cifrar(crudo, UInt32(suma))
        var check: UInt32 = 0
        for i in stride(from: 0, to: 128, by: 2) {
            check += UInt32(u16(c, i))
        }
        guard UInt16(check & 0xFFFF) == suma else { return .corrupto }

        let o = orden[Int((pid >> 13) & 31) % 24]
        let A = c[(c.startIndex + o[0] * 32)..<(c.startIndex + (o[0] + 1) * 32)]
        let B = c[(c.startIndex + o[1] * 32)..<(c.startIndex + (o[1] + 1) * 32)]
        let N = c[(c.startIndex + o[2] * 32)..<(c.startIndex + (o[2] + 1) * 32)]
        let D = c[(c.startIndex + o[3] * 32)..<(c.startIndex + (o[3] + 1) * 32)]

        let especie = Int(u16(A, 0))
        if especie == 0 { return .vacio }
        if especie > 493 { return .corrupto }
        let objeto = Int(u16(A, 2))
        let ot = u32(A, 4)
        let exp = u32(A, 8)
        let iv = u32(B, 0x10)
        let b18 = B[B.startIndex + 0x18]

        let uid = String(format: "%08x%@", pid, especie == 292 ? "s" : "")
        let movs = (0..<4).map { Int(u16(B, $0 * 2)) }.filter { $0 != 0 }
        let ivs = (0..<6).map { Int((iv >> (5 * $0)) & 31) }
        let evs = (0..<6).map { Int(A[A.startIndex + 0x10 + $0]) }
        let shiny = ((ot >> 16) ^ (ot & 0xFFFF) ^ (pid >> 16) ^ (pid & 0xFFFF)) < 8

        var r: [String: Any] = [
            "uid": uid,
            "especie": especie,
            "mote": texto(N.prefix(22)),
            "objeto": objeto,
            "exp": Int(exp),
            "amistad": Int(A[A.startIndex + 0xC]),
            "habilidad": Int(A[A.startIndex + 0xD]),
            "naturaleza": Int(pid % 25),
            "movs": movs,
            "ivs": ivs,
            "evs": evs,
            "shiny": shiny,
            "huevo": ((iv >> 30) & 1) != 0,
            "genero": Int((b18 >> 1) & 3),
            "forma": Int(b18 >> 3),
            "lugar": Int(u16(B, 0x1E)),
            "nivel_captura": Int(D[D.startIndex + 0x1C] & 127),
        ]

        if b.count >= 0xEC {
            let pCrudo = b[(s + 0x88)..<(s + 0xEC)]
            let p = (fl & 1) != 0 ? Data(pCrudo) : cifrar(pCrudo, pid)
            let estado = Int(u32(p, 0))
            let nivel = Int(p[p.startIndex + 4])
            let ps = Int(u16(p, 6))
            let psMax = Int(u16(p, 8))
            if nivel > 100 || ps > psMax || psMax > 999 {
                return .corrupto
            }
            r["estado"] = estado
            r["nivel"] = nivel
            r["ps"] = ps
            r["ps_max"] = psMax
        } else {
            let curva = (curvas != nil && especie < curvas!.count) ? curvas![especie] : 0
            r["nivel"] = Rom.nivel(curva: curva, exp: exp)
        }
        return .ok(r)
    }
}

/// Memoria de 4 MiB de NDS empaquetada en un `Data` (snapshot atómico desde melonDS).
public struct SnapshotRAM: MemoriaDS {
    public let data: Data
    public init(_ data: Data) { self.data = data }
    public func leer(_ direccion: UInt32, _ tam: Int) -> Data? {
        guard direccion >= Lector.ramBase else { return nil }
        let off = Int(direccion - Lector.ramBase)
        guard off >= 0, tam >= 0, off + tam <= data.count else { return nil }
        let s = data.startIndex + off
        return data[s..<(s + tam)]
    }
}

public protocol FuentePartida {
    func jugador() -> [String: Any]?
    func mapa() -> Int?
    func bolas() -> Int?
    func equipo(en addr: UInt32?) -> [[String: Any]]?
    func cajas() -> [[String: Any]]?
    func combate() -> Combate?
}

public struct Combate {
    public let clase: UInt32
    public let mio: [[String: Any]]
    public let rival: [[String: Any]]
    public let enfrente: Int
    public let activos: [[String: Any]]

    public init(clase: UInt32, mio: [[String: Any]], rival: [[String: Any]], enfrente: Int, activos: [[String: Any]]) {
        self.clase = clase
        self.mio = mio
        self.rival = rival
        self.enfrente = enfrente
        self.activos = activos
    }
}

public final class Partida: FuentePartida {
    private let mem: MemoriaDS
    private let curvas: [Int]?
    private var tabla: UInt32 = 0
    private var tablaCruda = Data()
    private var b: [UInt32] = []
    private var cajasCrudas: Data?
    private var cajasCache: [[String: Any]]?

    public init?(mem: MemoriaDS, curvas: [Int]? = nil) {
        self.mem = mem
        self.curvas = curvas
        guard let r = mem.leer(Lector.ramBase, Lector.ramTam) else { return nil }
        let okFirma = Lector.firmas.contains { f in
            let off = 0x3FFE00
            return off + f.count <= r.count && r[(r.startIndex + off)..<(r.startIndex + off + f.count)] == f
        }
        guard okFirma else { return nil }
        guard buscarBloques(r) else { return nil }
    }

    private func buscarBloques(_ r: Data) -> Bool {
        var searchStart = r.startIndex
        while let range = r.range(of: Lector.cabecera1, options: [], in: searchStart..<r.endIndex) {
            let rel = r.distance(from: r.startIndex, to: range.lowerBound)
            searchStart = range.lowerBound + 1
            let i = rel - 16
            if i < 0x23014 || i % 4 != 0 || i + 672 > Lector.ramTam { continue }
            var tablaOk = true
            var bloques: [UInt32] = []
            bloques.reserveCapacity(42)
            for n in 0..<42 {
                let id = Lector.u32(r, i + 16 * n)
                let tam = Lector.u32(r, i + 16 * n + 4)
                let off = Lector.u32(r, i + 16 * n + 8)
                if id != UInt32(n) { tablaOk = false; break }
                if n == 41 && tam != 0x12300 { tablaOk = false; break }
                bloques.append(UInt32(i) &+ Lector.ramBase &- 0x23014 &+ 0x10 &+ off)
            }
            if tablaOk {
                self.tabla = UInt32(i) + Lector.ramBase
                self.tablaCruda = Data(r[(r.startIndex + i)..<(r.startIndex + i + 28)])
                self.b = bloques
                return true
            }
        }
        return false
    }

    public func viva() -> Bool {
        guard let t = mem.leer(tabla, 28) else { return false }
        return t.prefix(12) == tablaCruda.prefix(12) && t.suffix(12) == tablaCruda.suffix(12)
    }

    public func jugador() -> [String: Any]? {
        guard let d = mem.leer(b[1], 0x30) else { return nil }
        let s = d.startIndex
        let nombre = Lector.texto(d[(s + 4)..<(s + 20)])
        let ident = Lector.u32(d, 0x14)
        let dinero = Int(Lector.u32(d, 0x18))
        let h = Int(Lector.u16(d, 0x26))
        let m = Int(d[s + 0x28])
        let seg = Int(d[s + 0x29])
        if ident == 0 || nombre.isEmpty || nombre.count > 7 || nombre.contains("?") || m > 59 || seg > 59 || dinero > 999999 || h > 999 {
            return nil
        }
        let medallas = Int(d[s + 0x1E]) | (Int(d[s + 0x23]) << 8)
        return [
            "nombre": nombre,
            "entrenador": Int(ident),
            "dinero": dinero,
            "medallas": medallas,
            "tiempo": h * 3600 + m * 60 + seg,
        ]
    }

    public func mapa() -> Int? {
        guard let d = mem.leer(b[5], 4) else { return nil }
        return Int(Lector.u32(d, 0))
    }

    public func bolas() -> Int? {
        guard let d = mem.leer(b[3] + 432 * 4, 24 * 4) else { return nil }
        var total = 0
        for i in 0..<24 {
            let item = Lector.u16(d, i * 4)
            let n = Int(Lector.u16(d, i * 4 + 2))
            if item != 0 { total += n }
        }
        return total
    }

    public func equipo(en addr: UInt32? = nil) -> [[String: Any]]? {
        guard let r = mem.leer(addr ?? b[2], 8 + 6 * 0xEC) else { return nil }
        let n = Int(Lector.u32(r, 4))
        if n > 6 { return nil }
        var res: [[String: Any]] = []
        res.reserveCapacity(n)
        for i in 0..<n {
            let s = r.startIndex + 8 + i * 0xEC
            switch Lector.pokemon(r[s..<(s + 0xEC)], curvas: curvas) {
            case .ok(let mon): res.append(mon)
            case .vacio, .corrupto: return nil
            }
        }
        return res
    }

    public func cajas() -> [[String: Any]]? {
        guard let r = mem.leer(b[41], 0x12300) else { return cajasCache }
        if r != cajasCrudas {
            var nuevas: [[String: Any]] = []
            nuevas.reserveCapacity(18)
            for i in 0..<18 {
                var mons: [[String: Any]] = []
                for j in 0..<30 {
                    let s = r.startIndex + i * 0x1000 + j * 0x88
                    switch Lector.pokemon(r[s..<(s + 0x88)], curvas: curvas) {
                    case .ok(let mon): mons.append(mon)
                    case .vacio: break
                    case .corrupto: return cajasCache
                    }
                }
                let ns = r.startIndex + 0x12008 + i * 40
                nuevas.append(["nombre": Lector.texto(r[ns..<(ns + 40)]), "mons": mons])
            }
            cajasCrudas = r
            cajasCache = nuevas
        }
        return cajasCache
    }

    public func combate() -> Combate? {
        guard let r = mem.leer(Lector.ramBase, Lector.ramTam) else { return nil }
        var aguja = Data(count: 4)
        Lector.putU32(&aguja, 0, b[41])
        var searchStart = r.startIndex
        while let range = r.range(of: aguja, options: [], in: searchStart..<r.endIndex) {
            let rel = r.distance(from: r.startIndex, to: range.lowerBound)
            searchStart = range.lowerBound + 1
            let i = rel - 0x64
            if i < 0 || i % 4 != 0 || i + 0x78 > Lector.ramTam { continue }
            let clase = Lector.u32(r, i + 0x2C)
            let ctx = Lector.u32(r, i + 0x30)
            let puestos = Int(Lector.u32(r, i + 0x44))
            let mioPtr = Lector.u32(r, i + 0x68)
            let rivalPtr = Lector.u32(r, i + 0x6C)
            let lim = Lector.ramBase + UInt32(Lector.ramTam - 0x4000)
            guard puestos == 2 || puestos == 4,
                  (Lector.ramBase..<lim).contains(ctx),
                  (Lector.ramBase..<lim).contains(mioPtr),
                  (Lector.ramBase..<lim).contains(rivalPtr) else { continue }
            if let mio = equipo(en: mioPtr), let rival = equipo(en: rivalPtr) {
                var activosSet = Set<UInt32>()
                for n in stride(from: 0, to: puestos, by: 2) {
                    let off = Int(ctx - Lector.ramBase) + 0x2D40 + n * 0xC0 + 0x68
                    if off + 4 <= r.count { activosSet.insert(Lector.u32(r, off)) }
                }
                let enfOff = Int(ctx - Lector.ramBase) + 0x2D40 + 0xC0
                let enfrenteRaw = enfOff + 2 <= r.count ? Int(Lector.u16(r, enfOff)) : 0
                let enfrente = enfrenteRaw <= 493 ? enfrenteRaw : 0
                let activos = mio.filter { mon in
                    guard let uid = mon["uid"] as? String,
                          let val = UInt32(uid.prefix(8), radix: 16) else { return false }
                    return activosSet.contains(val)
                }
                return Combate(clase: clase, mio: mio, rival: rival, enfrente: enfrente, activos: activos)
            }
        }
        return nil
    }
}

public final class Vigilante {
    private var muertos = Set<String>()
    private var rival: (String, UInt32)?
    private var previo: (String, UInt32)?
    private var pendiente: (String, Int)?
    private var usados = Set<String>()
    private var tiempo: Int?

    public init() {}

    public func mirar(_ p: FuentePartida) -> (estado: [String: Any]?, sucesos: [[String: Any]]) {
        var sucesos: [[String: Any]] = []
        guard let j = p.jugador(),
              let mapa = p.mapa(), mapa <= 539,
              let equipo = p.equipo(en: nil),
              let bolas = p.bolas() else {
            return (nil, [])
        }
        let c = p.combate()
        let t = (j["tiempo"] as? Int) ?? 0
        if let prevT = tiempo, t < prevT {
            sucesos.append(["tipo": "atras", "mapa": mapa, "de": prevT, "a": t])
        }
        tiempo = t
        let propios = Set(equipo.compactMap { $0["uid"] as? String })

        if let c, let r = c.rival.first, let rUid = r["uid"] as? String {
            let visto = (rUid, c.clase)
            if let pv = previo, pv == visto, rival == nil || rival! != visto {
                rival = visto
                usados.removeAll()
                pendiente = (c.clase & 1) == 0 ? (rUid, mapa) : nil
                sucesos.append(["tipo": "encuentro", "mapa": mapa, "mon": r, "bolas": bolas, "clase": Int(c.clase)])
            }
            previo = visto
            if let rv = rival, rv == visto, (c.clase & 0x2684) == 0 {
                for m in c.mio {
                    guard let uid = m["uid"] as? String, propios.contains(uid),
                          !(m["huevo"] as? Bool ?? false),
                          (m["ps_max"] as? Int ?? 0) > 0 else { continue }
                    let ps = m["ps"] as? Int ?? 0
                    if ps == 0 && !muertos.contains(uid) {
                        muertos.insert(uid)
                        sucesos.append(["tipo": "muerte", "mapa": mapa, "mon": m, "rival": c.enfrente])
                    } else if ps > 0 {
                        muertos.remove(uid)
                    }
                }
                for m in c.activos {
                    guard let uid = m["uid"] as? String,
                          (m["ps"] as? Int ?? 0) > 0,
                          propios.contains(uid),
                          !usados.contains(uid) else { continue }
                    usados.insert(uid)
                    sucesos.append(["tipo": "activo", "mapa": mapa, "uid": uid])
                }
            }
        }

        if let (u, donde) = pendiente {
            let enCajas = (p.cajas() ?? []).contains { caja in
                (caja["mons"] as? [[String: Any]] ?? []).contains { ($0["uid"] as? String) == u }
            }
            if propios.contains(u) || enCajas {
                pendiente = nil
                sucesos.append(["tipo": "captura", "mapa": donde, "uid": u])
            }
        }

        var estado = j
        estado["mapa"] = mapa
        estado["bolas"] = bolas
        estado["en_combate"] = (c != nil)
        if let c, Set(c.mio.compactMap { $0["uid"] as? String }) == propios {
            estado["equipo"] = c.mio
        } else {
            estado["equipo"] = equipo
        }
        return (estado, sucesos)
    }
}
