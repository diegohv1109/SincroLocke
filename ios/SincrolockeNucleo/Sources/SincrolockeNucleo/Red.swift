import Foundation

/// Errores de conversación con el servidor (equivalente a `cliente/red.py`).
public struct SinRed: Error, LocalizedError {
    public let mensaje: String
    public var errorDescription: String? { mensaje }
    public init(_ mensaje: String) { self.mensaje = mensaje }
}

public struct Rechazado: Error, LocalizedError {
    public let codigo: Int
    public let mensaje: String
    public var errorDescription: String? { mensaje }
    public init(codigo: Int, mensaje: String) {
        self.codigo = codigo
        self.mensaje = mensaje
    }
}

public struct DireccionInvalida: Error, LocalizedError {
    public let mensaje: String
    public var errorDescription: String? { mensaje }
    public init(_ mensaje: String) { self.mensaje = mensaje }
}

private let maxRespuesta = 200 * 1024 * 1024

/// Solo HTTPS con certificado válido (o `http://localhost` / `127.0.0.1` para pruebas), sin path, query ni credenciales.
public func normalizar(_ raw: String) throws -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
    guard !trimmed.isEmpty else {
        throw DireccionInvalida("La dirección tiene que ser del tipo https://nombre.tu-red.ts.net")
    }
    let conEsquema = trimmed.contains("://") ? trimmed : "https://" + trimmed
    guard let comps = URLComponents(string: conEsquema),
          let scheme = comps.scheme?.lowercased(),
          let host = comps.host, !host.isEmpty else {
        throw DireccionInvalida("La dirección tiene que ser del tipo https://nombre.tu-red.ts.net")
    }
    let local = (host == "localhost" || host == "127.0.0.1")
    let sinCamino = comps.path.isEmpty
    let sinQuery = comps.query == nil && !conEsquema.contains("?")
    let sinCreds = comps.user == nil && comps.password == nil
    let sinFrag = comps.fragment == nil
    guard sinCamino, sinQuery, sinCreds, sinFrag,
          (scheme == "https" || (scheme == "http" && local)) else {
        throw DireccionInvalida("La dirección tiene que ser del tipo https://nombre.tu-red.ts.net")
    }
    if let port = comps.port {
        return "\(scheme)://\(host):\(port)"
    }
    return "\(scheme)://\(host)"
}

private final class SinRedirecciones: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public final class Servidor: @unchecked Sendable {
    public let url: String
    public let token: String?
    private let session: URLSession

    public init(url: String, token: String? = nil) throws {
        self.url = try normalizar(url)
        self.token = token
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 60
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        self.session = URLSession(configuration: cfg, delegate: SinRedirecciones(), delegateQueue: nil)
    }

    public func pedirDatos(metodo: String, ruta: String, datos: Any? = nil) throws -> Data {
        guard let target = URL(string: url + ruta) else {
            throw DireccionInvalida("Ruta no válida")
        }
        var req = URLRequest(url: target)
        req.httpMethod = metodo
        req.setValue("1", forHTTPHeaderField: "X-Sincrolocke")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty {
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if let datos {
            req.httpBody = try JSONSerialization.data(withJSONObject: datos, options: [])
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let sem = DispatchSemaphore(value: 0)
        var resData: Data?
        var resResp: URLResponse?
        var resErr: Error?
        let task = session.dataTask(with: req) { d, r, e in
            resData = d
            resResp = r
            resErr = e
            sem.signal()
        }
        task.resume()
        sem.wait()

        if let e = resErr {
            throw SinRed(e.localizedDescription)
        }
        guard let http = resResp as? HTTPURLResponse else {
            throw SinRed("Respuesta no válida del servidor")
        }
        let body = resData ?? Data()
        if body.count > maxRespuesta {
            throw SinRed("Respuesta demasiado grande del servidor")
        }
        if http.statusCode != 200 {
            let mensaje: String
            if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let err = obj["error"] as? String {
                mensaje = String(err.prefix(300))
            } else {
                mensaje = "El servidor ha respondido \(http.statusCode)"
            }
            if http.statusCode >= 500 {
                throw SinRed(mensaje)
            }
            throw Rechazado(codigo: http.statusCode, mensaje: mensaje)
        }
        return body
    }

    public func pedirJSON(metodo: String, ruta: String, datos: Any? = nil) throws -> Any {
        let d = try pedirDatos(metodo: metodo, ruta: ruta, datos: datos)
        do {
            return try JSONSerialization.jsonObject(with: d, options: [])
        } catch {
            throw SinRed("Respuesta no válida del servidor")
        }
    }
}
