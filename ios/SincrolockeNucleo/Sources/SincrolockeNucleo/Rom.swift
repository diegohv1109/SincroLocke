import Foundation

/// Lectura mínima de una ROM de NDS: solo la curva de experiencia de cada especie.
/// Equivalente 1:1 a `cliente/rom.py`.
public enum Rom {
    public struct ErrorRom: Error, LocalizedError {
        public let mensaje: String
        public var errorDescription: String? { mensaje }
        public init(_ mensaje: String) { self.mensaje = mensaje }
    }

    private static func u16(_ d: Data, _ o: Int) -> Int {
        let a = d.startIndex + o
        return Int(d[a]) | (Int(d[a + 1]) << 8)
    }

    private static func u32(_ d: Data, _ o: Int) -> Int {
        let a = d.startIndex + o
        return Int(UInt32(d[a]) | (UInt32(d[a + 1]) << 8) | (UInt32(d[a + 2]) << 16) | (UInt32(d[a + 3]) << 24))
    }

    private static func fichero(_ d: Data, _ ruta: String) throws -> Data {
        guard d.count >= 0x50 else { throw ErrorRom("ROM no válida") }
        let fnt = u32(d, 0x40)
        let fat = u32(d, 0x48)
        var carpeta = 0xF000
        let partes = ruta.split(separator: "/").map(String.init)

        for (n, parte) in partes.enumerated() {
            let entry = fnt + 8 * (carpeta & 0xFFF)
            guard entry + 8 <= d.count else { throw ErrorRom("Archivo no encontrado: \(ruta)") }
            var p = fnt + u32(d, entry)
            var i = u16(d, entry + 4)
            var encontrada = false
            while p < d.count {
                let t = Int(d[d.startIndex + p])
                if t == 0 { break }
                let len = t & 127
                guard p + 1 + len <= d.count else { throw ErrorRom("FNT corrupta") }
                let nombreData = d[(d.startIndex + p + 1)..<(d.startIndex + p + 1 + len)]
                let nombre = String(bytes: nombreData, encoding: .isoLatin1) ?? ""
                p += 1 + len
                if (t & 128) != 0 {
                    guard p + 2 <= d.count else { throw ErrorRom("FNT corrupta") }
                    if nombre == parte {
                        carpeta = u16(d, p)
                        encontrada = true
                        break
                    }
                    p += 2
                } else {
                    if nombre == parte && n == partes.count - 1 {
                        let f = fat + 8 * i
                        guard f + 8 <= d.count else { throw ErrorRom("FAT corrupta") }
                        let a = u32(d, f)
                        let b = u32(d, f + 4)
                        guard a <= b, b <= d.count else { throw ErrorRom("FAT corrupta") }
                        return d[(d.startIndex + a)..<(d.startIndex + b)]
                    }
                    i += 1
                }
            }
            if !encontrada {
                throw ErrorRom("Archivo no encontrado: \(ruta)")
            }
        }
        throw ErrorRom("Archivo no encontrado: \(ruta)")
    }

    /// Tipo de curva de experiencia (0-5) por especie.
    public static func curvas(_ rom: Data) throws -> [Int] {
        let d = try fichero(rom, "a/0/0/2")
        guard d.count >= 0x20 else { throw ErrorRom("Tabla personal no válida") }
        let n = min(u16(d, 0x18), 494)
        var base = 0x10 + u32(d, 0x14)
        guard base + 8 <= d.count else { throw ErrorRom("Tabla personal no válida") }
        base += u32(d, base + 4) + 8
        var out: [Int] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let off = base + u32(d, 0x1C + 8 * i) + 0x13
            guard off < d.count else { throw ErrorRom("Tabla personal no válida") }
            out.append(Int(d[d.startIndex + off]))
        }
        return out
    }

    private static func exp(_ c: Int, _ n: Int) -> Int {
        if n < 2 { return 0 }
        let k = n * n * n
        if c == 1 { // errática
            if n <= 50 { return k * (100 - n) / 50 }
            if n <= 68 { return k * (150 - n) / 100 }
            if n <= 98 { return k * ((1911 - 10 * n) / 3) / 500 }
            return k * (160 - n) / 100
        }
        if c == 2 { // fluctuante
            if n <= 15 { return k * ((n + 1) / 3 + 24) / 50 }
            if n <= 36 { return k * (n + 14) / 50 }
            return k * (n / 2 + 32) / 50
        }
        if c == 3 { // parabólica
            return 6 * k / 5 - 15 * n * n + 100 * n - 140
        }
        if c == 4 { return 4 * k / 5 }
        if c == 5 { return 5 * k / 4 }
        return k
    }

    public static let tabla: [[Int]] = (0..<6).map { c in
        (0...100).map { n in exp(c, n) }
    }

    public static func nivel(curva: Int, exp: UInt32) -> Int {
        let t = tabla[curva >= 0 && curva < 6 ? curva : 0]
        let e = Int(exp)
        var res = 1
        for n in 1...100 {
            if t[n] <= e { res = n }
        }
        return res
    }
}
