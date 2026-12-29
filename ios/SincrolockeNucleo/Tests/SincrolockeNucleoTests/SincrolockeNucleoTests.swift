import Foundation
import XCTest
import zlib
@testable import SincrolockeNucleo

final class SincrolockeNucleoTests: XCTestCase {
    private func fabricar(pid: UInt32 = 0x12345678, especie: UInt16 = 163, ps: UInt16 = 10) -> Data {
        var b0 = Data(count: 32)
        Lector.putU16(&b0, 0, especie)
        Lector.putU16(&b0, 2, 0)
        Lector.putU32(&b0, 4, 7)
        Lector.putU32(&b0, 8, 8)
        b0[12] = 70; b0[13] = 15; b0[14] = 0; b0[15] = 7

        var b1 = Data(count: 32)
        Lector.putU16(&b1, 0, 33)
        Lector.putU16(&b1, 30, 177)

        var b2 = Data(count: 32)
        Lector.putU16(&b2, 0, 0x132)
        Lector.putU16(&b2, 2, 0x139)
        Lector.putU16(&b2, 4, 0xFFFF)

        let b3 = Data(count: 32)
        let bloques = [b0, b1, b2, b3]
        let o = Lector.orden[Int((pid >> 13) & 31) % 24]
        var c = Data()
        for i in 0..<4 {
            c.append(bloques[o.firstIndex(of: i)!])
        }
        var suma: UInt32 = 0
        for i in stride(from: 0, to: 128, by: 2) { suma += UInt32(Lector.u16(c, i)) }
        let suma16 = UInt16(suma & 0xFFFF)

        var p = Data(count: 100)
        Lector.putU32(&p, 0, 0)
        p[4] = 2
        p[5] = 0
        Lector.putU16(&p, 6, ps)
        Lector.putU16(&p, 8, 14)

        var out = Data(count: 8)
        Lector.putU32(&out, 0, pid)
        Lector.putU16(&out, 4, 0)
        Lector.putU16(&out, 6, suma16)
        out.append(Lector.cifrar(c, UInt32(suma16)))
        out.append(Lector.cifrar(p, pid))
        return out
    }

    func testDescifrar() {
        for pid in stride(from: UInt32(0), to: UInt32(1 << 18), by: UInt32(1 << 13)) {
            guard case .ok(let m) = Lector.pokemon(fabricar(pid: pid)) else {
                return XCTFail("No se pudo descifrar pid \(pid)")
            }
            XCTAssertEqual(m["especie"] as? Int, 163)
            XCTAssertEqual(m["mote"] as? String, "HO")
            XCTAssertEqual(m["nivel"] as? Int, 2)
            XCTAssertEqual(m["ps"] as? Int, 10)
            XCTAssertEqual(m["ps_max"] as? Int, 14)
            XCTAssertEqual(m["lugar"] as? Int, 177)
        }
        var roto = fabricar()
        roto[20] ^= 1
        if case .corrupto = Lector.pokemon(roto) {} else { XCTFail("Debía detectar corrupción") }
        if case .vacio = Lector.pokemon(Data(count: 0xEC)) {} else { XCTFail("Debía detectar hueco vacío") }
    }

    private final class Falsa: FuentePartida {
        var e: [[String: Any]] = []
        var c: Combate?
        var k: [[String: Any]] = []
        var t: Int = 0
        func jugador() -> [String: Any]? { ["nombre": "A", "entrenador": 1, "dinero": 0, "medallas": 0, "tiempo": t] }
        func mapa() -> Int? { 33 }
        func bolas() -> Int? { 5 }
        func equipo(en addr: UInt32?) -> [[String: Any]]? { e }
        func cajas() -> [[String: Any]]? { k }
        func combate() -> Combate? { c }
    }

    func testVigilante() {
        guard case .ok(let mio) = Lector.pokemon(fabricar(pid: 1, especie: 152)),
              case .ok(let riv) = Lector.pokemon(fabricar(pid: 2, especie: 163)) else {
            return XCTFail()
        }
        let p = Falsa()
        p.e = [mio]
        let v = Vigilante()
        let tipos: () -> [String] = { v.mirar(p).sucesos.compactMap { $0["tipo"] as? String } }
        XCTAssertEqual(tipos(), [])
        p.c = Combate(clase: 0, mio: [mio], rival: [riv], enfrente: 163, activos: [mio])
        XCTAssertEqual([tipos(), tipos(), tipos()], [[], ["encuentro", "activo"], []])
        var mioMuerto = mio
        mioMuerto["ps"] = 0
        p.c = Combate(clase: 0, mio: [mioMuerto], rival: [riv], enfrente: 163, activos: [mioMuerto])
        XCTAssertEqual([tipos(), tipos()], [["muerte"], []])
        p.c = nil
        p.k = [["mons": [riv]]]
        XCTAssertEqual([tipos(), tipos()], [["captura"], []])
        p.t = 50
        XCTAssertEqual(tipos(), [])
        p.t = 49
        XCTAssertEqual([tipos(), tipos()], [["atras"], []])
    }

    private func gzip(_ input: Data) -> Data {
        var stream = z_stream()
        XCTAssertEqual(deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)), Z_OK)
        defer { deflateEnd(&stream) }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 1024)
        input.withUnsafeBytes { rawIn in
            stream.next_in = UnsafeMutablePointer(mutating: rawIn.bindMemory(to: Bytef.self).baseAddress!)
            stream.avail_in = uInt(rawIn.count)
            var status: Int32 = Z_OK
            while status == Z_OK {
                status = buf.withUnsafeMutableBufferPointer { bp in
                    stream.next_out = bp.baseAddress
                    stream.avail_out = uInt(bp.count)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = buf.count - Int(stream.avail_out)
                if produced > 0 { out.append(buf, count: produced) }
            }
        }
        return out
    }

    private func hacerParche(_ ops: [(UInt32, UInt32, UInt32)], lit: Data = Data()) -> Data {
        var payload = Data(count: 4 + ops.count * 12)
        Lector.putU32(&payload, 0, UInt32(ops.count))
        for (i, o) in ops.enumerated() {
            Lector.putU32(&payload, 4 + i * 12, o.0)
            Lector.putU32(&payload, 4 + i * 12 + 4, o.1)
            Lector.putU32(&payload, 4 + i * 12 + 8, o.2)
        }
        payload.append(lit)
        return Parche.magia + gzip(payload)
    }

    func testParcheMalicioso() throws {
        let base = Data(repeating: 0, count: 0) + Data((0..<100).flatMap { _ in Array("abcdefgh".utf8) })
        let bueno = hacerParche([(8, 16, 3)], lit: Data("XYZ".utf8))
        let fin = Data(base[8..<24]) + Data("XYZ".utf8)
        XCTAssertEqual(try Parche.aplicar(base: base, parche: bueno, baseSha: Parche.huella(base), finalSha: Parche.huella(fin), finalTam: fin.count), fin)

        let casos: [(Data, Int)] = [
            (hacerParche([(790, 100, 0)]), 100),
            (hacerParche([(0, 0, 50)], lit: Data("x".utf8)), 50),
            (hacerParche(Array(repeating: (0, 800, 0), count: 50)), 800),
            (Data(bueno.dropLast(9)), 19),
            (Data(), 1),
            (Parche.magia + gzip(Data([0x00, 0x00, 0x00, 0x80])), 10),
        ]
        for (p, t) in casos {
            XCTAssertThrowsError(try Parche.aplicar(base: base, parche: p, baseSha: Parche.huella(base), finalSha: Parche.huella(fin), finalTam: t))
        }
        XCTAssertThrowsError(try Parche.aplicar(base: base + Data("!".utf8), parche: bueno, baseSha: Parche.huella(base), finalSha: Parche.huella(fin), finalTam: fin.count))
    }

    func testDireccion() throws {
        XCTAssertEqual(try normalizar("pi.red.ts.net/"), "https://pi.red.ts.net")
        XCTAssertEqual(try normalizar("http://localhost:8000"), "http://localhost:8000")
        for u in ["http://pi.red.ts.net", "https://a@b.c", "file:///x", "https://a.b/x", ""] {
            XCTAssertThrowsError(try normalizar(u), "Debía fallar: \(u)")
        }
    }

    func testExperiencia() {
        XCTAssertEqual(Rom.tabla.map { $0[100] }, [1000000, 600000, 1640000, 1059860, 800000, 1250000])
        XCTAssertEqual(Rom.nivel(curva: 3, exp: 134), 4)
        XCTAssertEqual(Rom.nivel(curva: 3, exp: 135), 5)
    }
}
