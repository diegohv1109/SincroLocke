import Foundation
import Security
import SincrolockeNucleo

/// Ajustes, Keychain, preparación de la ROM y sesión en directo.
/// Equivalente 1:1 a `cliente/nucleo.py`.
struct Ajustes {
    var servidor: String = ""
    var usuario: String = ""
    var token: String = ""
    var originalBookmark: Data?
    var originalNombre: String = ""
}

enum Almacen {
    private static let kService = "com.sincrolocke.ios"
    private static let kAccount = "token"
    private static let kServidor = "sincrolocke.servidor"
    private static let kUsuario = "sincrolocke.usuario"
    private static let kOrigBookmark = "sincrolocke.original.bookmark"
    private static let kOrigNombre = "sincrolocke.original.nombre"

    static func direccionFija() -> String? {
        guard let url = Bundle.main.url(forResource: "servidor", withExtension: "txt"),
              let txt = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        return try? normalizar(txt)
    }

    static func cargar() -> Ajustes {
        let ud = UserDefaults.standard
        return Ajustes(
            servidor: ud.string(forKey: kServidor) ?? "",
            usuario: ud.string(forKey: kUsuario) ?? "",
            token: leerToken() ?? "",
            originalBookmark: ud.data(forKey: kOrigBookmark),
            originalNombre: ud.string(forKey: kOrigNombre) ?? ""
        )
    }

    static func guardar(_ a: Ajustes) {
        let ud = UserDefaults.standard
        ud.set(a.servidor, forKey: kServidor)
        ud.set(a.usuario, forKey: kUsuario)
        if let bm = a.originalBookmark { ud.set(bm, forKey: kOrigBookmark) }
        ud.set(a.originalNombre, forKey: kOrigNombre)
        if a.token.isEmpty {
            borrarToken()
        } else {
            guardarToken(a.token)
        }
    }

    private static func guardarToken(_ token: String) {
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: kService,
            kSecAttrAccount as String: kAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func leerToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: kService,
            kSecAttrAccount as String: kAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func borrarToken() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: kService,
            kSecAttrAccount as String: kAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func carpetaLocke(_ id: Int) throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = base.appendingPathComponent("Sincrolocke/lockes/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func prepararROM(srv: Servidor, locke: LockeInfo, originalURL: URL) throws -> (rom: URL, sav: URL) {
        let dir = try carpetaLocke(locke.id)
        let destino = dir.appendingPathComponent("locke.nds")
        let sav = dir.appendingPathComponent("locke.sav")
        if FileManager.default.fileExists(atPath: destino.path),
           let existente = try? Data(contentsOf: destino),
           Parche.huella(existente) == locke.finalSha {
            return (destino, sav)
        }
        let acceso = originalURL.startAccessingSecurityScopedResource()
        defer { if acceso { originalURL.stopAccessingSecurityScopedResource() } }
        let base = try Data(contentsOf: originalURL)
        guard base.count <= Parche.maxTam else {
            throw Parche.ParcheMalo("La ROM original es demasiado grande.")
        }
        let parcheData = try srv.pedirDatos(metodo: "GET", ruta: "/api/lockes/\(locke.id)/parche")
        if Parche.huella(parcheData) != locke.parcheSha {
            throw Parche.ParcheMalo("El parche ha llegado dañado. Prueba otra vez.")
        }
        let finalData = try Parche.aplicar(
            base: base,
            parche: parcheData,
            baseSha: locke.baseSha,
            finalSha: locke.finalSha,
            finalTam: locke.finalTam
        )
        try finalData.write(to: destino, options: .atomic)
        return (destino, sav)
    }
}

struct LockeInfo: Identifiable {
    let id: Int
    let nombre: String
    let jugadores: Int
    let baseSha: String
    let parcheSha: String
    let finalSha: String
    let finalTam: Int

    var listo: Bool { !finalSha.isEmpty }

    static func desdeJSON(_ d: [String: Any]) -> LockeInfo? {
        guard let id = d["id"] as? Int,
              let nombre = d["nombre"] as? String else { return nil }
        return LockeInfo(
            id: id,
            nombre: nombre,
            jugadores: d["jugadores"] as? Int ?? 0,
            baseSha: d["base_sha"] as? String ?? "",
            parcheSha: d["parche_sha"] as? String ?? "",
            finalSha: d["final_sha"] as? String ?? "",
            finalTam: d["final_tam"] as? Int ?? 0
        )
    }
}

enum ColorAviso { case ok, error, normal }

/// Vigila la RAM de `MelonCore` cada 50 ms, consulta cajas cada 2 s y envía eventos con backoff exponencial.
final class SesionVigilante {
    private let srv: Servidor
    private let lockeId: Int
    private let core: MelonCore
    private let colaURL: URL
    private let curvas: [Int]?
    private let avisa: (String, ColorAviso) -> Void

    private let cerrojo = NSLock()
    private var cola: [[String: Any]] = []
    private var estado: [String: Any]?
    private var cajas: [[String: Any]]?
    private var seguido = false
    private var acabado = false
    private let hay = DispatchSemaphore(value: 0)
    private var hiloVigilar: Thread?
    private var hiloEnviar: Thread?

    init(srv: Servidor, lockeId: Int, core: MelonCore, rutaROM: URL, avisa: @escaping (String, ColorAviso) -> Void) {
        self.srv = srv
        self.lockeId = lockeId
        self.core = core
        self.colaURL = rutaROM.deletingLastPathComponent().appendingPathComponent("pendiente.json")
        self.curvas = (try? Data(contentsOf: rutaROM)).flatMap { try? Rom.curvas($0) }
        self.avisa = avisa
        if let d = try? Data(contentsOf: colaURL),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            self.cola = Array(arr.prefix(2000))
        }
    }

    func iniciar() {
        acabado = false
        let tv = Thread { [weak self] in self?.vigilar() }
        let te = Thread { [weak self] in self?.enviar() }
        hiloVigilar = tv
        hiloEnviar = te
        tv.start()
        te.start()
    }

    func detener() {
        acabado = true
        hay.signal()
    }

    private func guardarColaLocked() {
        if let d = try? JSONSerialization.data(withJSONObject: cola, options: []) {
            try? d.write(to: colaURL, options: .atomic)
        }
    }

    private func vigilar() {
        var partida: Partida?
        var vigilante = Vigilante()
        var tCajas: TimeInterval = 0
        avisa("Juego abierto. Esperando a que cargue la partida…", .normal)

        while !acabado && core.ejecutando {
            guard let ram = core.copiarRAM() else {
                Thread.sleep(forTimeInterval: 0.2)
                continue
            }
            let snap = SnapshotRAM(ram)
            if partida == nil || !(partida!.viva()) {
                if let nueva = Partida(mem: snap, curvas: curvas) {
                    partida = nueva
                    vigilante = Vigilante()
                    cerrojo.lock(); seguido = false; cerrojo.unlock()
                } else {
                    Thread.sleep(forTimeInterval: 0.5)
                    continue
                }
            }
            // Reconstruimos vista de memoria sobre el snapshot actual manteniendo offsets de partida
            guard let activa = Partida(mem: snap, curvas: curvas) else {
                partida = nil
                Thread.sleep(forTimeInterval: 0.5)
                continue
            }
            let (nuevoEstado, sucesos) = vigilante.mirar(activa)
            let ahora = Date().timeIntervalSinceReferenceDate
            var nuevasCajas: [[String: Any]]?
            if nuevoEstado != nil && ahora - tCajas > 2.0 {
                nuevasCajas = activa.cajas()
                tCajas = ahora
            }
            if let est = nuevoEstado {
                cerrojo.lock()
                estado = est
                if let nc = nuevasCajas { cajas = nc }
                if !sucesos.isEmpty {
                    cola.append(contentsOf: sucesos)
                    guardarColaLocked()
                }
                cerrojo.unlock()
                if !sucesos.isEmpty { hay.signal() }
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    private func enviar() {
        var ultimo: Data?
        var ultimasCajas: Data?
        var ultimoEnvio: TimeInterval = 0
        var espera: TimeInterval = 2

        while true {
            _ = hay.wait(timeout: .now() + espera)
            cerrojo.lock()
            let est = estado
            let caj = cajas
            let n = min(cola.count, 100)
            let sucesos = Array(cola.prefix(n))
            let seg = seguido
            let fin = acabado
            cerrojo.unlock()

            if let est {
                var fijoDict = est
                fijoDict.removeValue(forKey: "tiempo")
                let fijoData = try? JSONSerialization.data(withJSONObject: fijoDict, options: [.sortedKeys])
                let cajasData = caj.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
                let ahora = Date().timeIntervalSinceReferenceDate
                if !sucesos.isEmpty || fijoData != ultimo || cajasData != ultimasCajas || ahora - ultimoEnvio > 10 || fin {
                    var payload: [String: Any] = [
                        "seguido": seg,
                        "trucos": false,
                        "estado": est,
                        "sucesos": sucesos,
                    ]
                    if let caj, cajasData != ultimasCajas {
                        payload["cajas"] = caj
                    }
                    do {
                        _ = try srv.pedirJSON(metodo: "POST", ruta: "/api/cliente/lockes/\(lockeId)/datos", datos: payload)
                        espera = 2
                        ultimoEnvio = ahora
                        ultimo = fijoData
                        ultimasCajas = cajasData
                        cerrojo.lock()
                        seguido = true
                        cola.removeFirst(min(n, cola.count))
                        guardarColaLocked()
                        let eq = (est["equipo"] as? [[String: Any]])?.count ?? 0
                        let nom = (est["nombre"] as? String) ?? ""
                        cerrojo.unlock()
                        let fmt = DateFormatter()
                        fmt.dateFormat = "HH:mm:ss"
                        avisa("En directo: \(nom), \(eq) en el equipo. Último envío \(fmt.string(from: Date()))", .ok)
                    } catch is SinRed {
                        avisa("Sin conexión con el servidor. Sigo guardando y reintentando…", .error)
                        if fin { return }
                        espera = min(espera * 2, 30)
                        continue
                    } catch let e as Rechazado {
                        avisa("El servidor no acepta los datos: \(e.mensaje)", .error)
                        if fin || e.codigo == 401 { return }
                        espera = 30
                        continue
                    } catch {
                        if fin { return }
                        espera = min(espera * 2, 30)
                        continue
                    }
                }
            }

            cerrojo.lock()
            let vacia = cola.isEmpty
            let terminado = acabado
            cerrojo.unlock()
            if terminado && vacia { return }
        }
    }
}
