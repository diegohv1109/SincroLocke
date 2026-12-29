import CryptoKit
import Foundation
import zlib

/// Aplica un parche SLKP1: MAGIA + gzip(n:u32, n×(copiar_desde, copiar_n, nuevos_n):u32, bytes nuevos).
/// Equivalente 1:1 a `cliente/parche.py`.
public enum Parche {
    public static let magia = Data("SLKP1\n".utf8)
    public static let maxTam = 512 * 1024 * 1024

    public struct ParcheMalo: Error, LocalizedError {
        public let mensaje: String
        public var errorDescription: String? { mensaje }
        public init(_ mensaje: String) { self.mensaje = mensaje }
    }

    public static func huella(_ d: Data) -> String {
        SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    private static func gunzip(_ input: Data, maxOutput: Int) throws -> Data {
        guard !input.isEmpty else {
            throw ParcheMalo("El parche del locke está dañado.")
        }
        var stream = z_stream()
        let initRc = inflateInit2_(&stream, 15 + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initRc == Z_OK else {
            throw ParcheMalo("El parche del locke está dañado.")
        }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 64 * 1024
        var chunk = [UInt8](repeating: 0, count: chunkSize)

        let rc: Int32 = input.withUnsafeBytes { rawIn in
            guard let baseIn = rawIn.bindMemory(to: Bytef.self).baseAddress else {
                return Z_DATA_ERROR
            }
            stream.next_in = UnsafeMutablePointer(mutating: baseIn)
            stream.avail_in = uInt(rawIn.count)

            while true {
                let status: Int32 = chunk.withUnsafeMutableBufferPointer { buf in
                    stream.next_out = buf.baseAddress
                    stream.avail_out = uInt(buf.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    if output.count + produced > maxOutput {
                        return Z_BUF_ERROR
                    }
                    output.append(chunk, count: produced)
                }
                if status == Z_STREAM_END {
                    return Z_OK
                }
                if status != Z_OK {
                    return status
                }
            }
        }
        guard rc == Z_OK else {
            throw ParcheMalo("El parche del locke está dañado.")
        }
        return output
    }

    private static func readU32LE(_ d: Data, _ offset: Int) -> Int {
        let a = d.startIndex + offset
        let v = UInt32(d[a])
            | (UInt32(d[a + 1]) << 8)
            | (UInt32(d[a + 2]) << 16)
            | (UInt32(d[a + 3]) << 24)
        return Int(v)
    }

    public static func aplicar(base: Data, parche: Data, baseSha: String, finalSha: String, finalTam: Int) throws -> Data {
        if huella(base) != baseSha {
            throw ParcheMalo("Tu ROM original no es la misma que la del administrador (tiene que ser la misma edición e idioma, sin modificar).")
        }
        guard parche.count >= 6, parche.prefix(6) == magia, finalTam > 0, finalTam <= maxTam else {
            throw ParcheMalo("El parche del locke está dañado.")
        }
        let d = try gunzip(parche.dropFirst(6), maxOutput: finalTam + 64 * 1024 * 1024)
        guard d.count >= 4 else {
            throw ParcheMalo("El parche del locke está dañado.")
        }
        let n = readU32LE(d, 0)
        // Evita desbordamiento en 12 * n
        guard n >= 0, n <= (d.count - 4) / 12 else {
            throw ParcheMalo("El parche del locke está dañado.")
        }
        var lit = 4 + 12 * n
        guard lit <= d.count else {
            throw ParcheMalo("El parche del locke está dañado.")
        }

        var salida = Data()
        salida.reserveCapacity(finalTam)
        var total = 0
        for i in 0..<n {
            let opOffset = 4 + 12 * i
            let desde = readU32LE(d, opOffset)
            let copiar = readU32LE(d, opOffset + 4)
            let nuevos = readU32LE(d, opOffset + 8)
            if copiar > finalTam - total || nuevos > finalTam - total - copiar {
                throw ParcheMalo("El parche del locke está dañado.")
            }
            total += copiar + nuevos
            if desde > base.count || copiar > base.count - desde || lit > d.count || nuevos > d.count - lit {
                throw ParcheMalo("El parche del locke está dañado.")
            }
            if copiar > 0 {
                let s = base.startIndex + desde
                salida.append(base[s..<(s + copiar)])
            }
            if nuevos > 0 {
                let s = d.startIndex + lit
                salida.append(d[s..<(s + nuevos)])
            }
            lit += nuevos
        }
        guard salida.count == finalTam, huella(salida) == finalSha else {
            throw ParcheMalo("La ROM resultante no coincide con la del locke.")
        }
        return salida
    }
}
