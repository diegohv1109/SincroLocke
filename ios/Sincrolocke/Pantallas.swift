import SwiftUI
import UniformTypeIdentifiers
import SincrolockeNucleo

struct SesionActiva: Identifiable {
    let id = UUID()
    let srv: Servidor
    let locke: LockeInfo
    let romURL: URL
    let savURL: URL
}

@MainActor
final class AppModel: ObservableObject {
    @Published var ajustes: Ajustes
    @Published var servidorInput: String
    @Published var usuarioInput: String
    @Published var claveInput: String = ""
    @Published var lockes: [LockeInfo] = []
    @Published var lockeSeleccionado: LockeInfo?
    @Published var mensaje: String = "Es la misma cuenta que en la web. Solo tendrás que entrar una vez."
    @Published var colorMensaje: Color = Tema.suave
    @Published var ocupado: Bool = false
    @Published var sesionJuego: SesionActiva?
    let direccionFija: String?

    var autenticado: Bool { !ajustes.token.isEmpty && !ajustes.servidor.isEmpty }

    init() {
        let fija = Almacen.direccionFija()
        var a = Almacen.cargar()
        if let fija, a.servidor != fija {
            a.token = ""
            a.servidor = fija
            Almacen.guardar(a)
        }
        self.direccionFija = fija
        self.ajustes = a
        self.servidorInput = fija ?? a.servidor
        self.usuarioInput = a.usuario
        if !a.token.isEmpty && !a.servidor.isEmpty {
            cargarLockes()
        }
    }

    func decir(_ texto: String, _ color: Color = Tema.suave) {
        mensaje = texto
        colorMensaje = color
    }

    func entrar() {
        guard !ocupado else { return }
        let urlRaw = direccionFija ?? servidorInput
        let user = usuarioInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = claveInput
        claveInput = ""
        ocupado = true
        decir("Entrando…")

        Task.detached { [weak self] in
            do {
                let s = try Servidor(url: urlRaw)
                let res = try s.pedirJSON(metodo: "POST", ruta: "/api/cliente/entrar", datos: ["usuario": user, "clave": pass])
                guard let dict = res as? [String: Any],
                      let nombre = dict["nombre"] as? String,
                      let token = dict["token"] as? String else {
                    throw SinRed("Respuesta no válida del servidor")
                }
                await MainActor.run {
                    guard let self else { return }
                    self.ajustes.servidor = s.url
                    self.ajustes.usuario = nombre
                    self.ajustes.token = token
                    Almacen.guardar(self.ajustes)
                    self.ocupado = false
                    self.cargarLockes()
                }
            } catch let e as SinRed {
                await MainActor.run { self?.ocupado = false; self?.decir("No hay conexión con el servidor. \(e.mensaje)", Tema.mal) }
            } catch {
                await MainActor.run { self?.ocupado = false; self?.decir(error.localizedDescription, Tema.mal) }
            }
        }
    }

    func cerrarSesion(_ aviso: String = "") {
        ajustes.token = ""
        Almacen.guardar(ajustes)
        lockes = []
        lockeSeleccionado = nil
        decir(aviso.isEmpty ? "Es la misma cuenta que en la web. Solo tendrás que entrar una vez." : aviso)
    }

    func cargarLockes() {
        guard let srv = try? Servidor(url: ajustes.servidor, token: ajustes.token) else { return }
        ocupado = true
        decir("Cargando…")
        Task.detached { [weak self] in
            do {
                let res = try srv.pedirJSON(metodo: "GET", ruta: "/api/lockes")
                let lista = (res as? [[String: Any]] ?? []).compactMap(LockeInfo.desdeJSON)
                await MainActor.run {
                    guard let self else { return }
                    self.lockes = lista
                    self.ocupado = false
                    self.decir(lista.isEmpty ? "Todavía no estás en ningún locke. Pide al administrador que te añada y pulsa Actualizar." : "")
                }
            } catch let e as Rechazado where e.codigo == 401 {
                await MainActor.run { self?.ocupado = false; self?.cerrarSesion("Tu sesión ha caducado. Entra otra vez.") }
            } catch is SinRed {
                await MainActor.run { self?.ocupado = false; self?.decir("No hay conexión con el servidor.", Tema.mal) }
            } catch {
                await MainActor.run { self?.ocupado = false; self?.decir(error.localizedDescription, Tema.mal) }
            }
        }
    }

    func guardarROMOriginal(_ url: URL) {
        let acceso = url.startAccessingSecurityScopedResource()
        defer { if acceso { url.stopAccessingSecurityScopedResource() } }
        do {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("Sincrolocke", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let copia = dir.appendingPathComponent("original.nds")
            if FileManager.default.fileExists(atPath: copia.path) {
                try FileManager.default.removeItem(at: copia)
            }
            try FileManager.default.copyItem(at: url, to: copia)
            ajustes.originalNombre = url.lastPathComponent
            ajustes.originalBookmark = copia.path.data(using: .utf8)
            Almacen.guardar(ajustes)
            decir("ROM original guardada: \(url.lastPathComponent)", Tema.bien)
        } catch {
            decir("No se pudo guardar la ROM: \(error.localizedDescription)", Tema.mal)
        }
    }

    private func rutaOriginal() -> URL? {
        guard let d = ajustes.originalBookmark, let p = String(data: d, encoding: .utf8) else { return nil }
        let u = URL(fileURLWithPath: p)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func jugar(_ locke: LockeInfo) {
        guard let orig = rutaOriginal() else {
            decir("Elige primero tu HeartGold original.", Tema.oro)
            return
        }
        guard let srv = try? Servidor(url: ajustes.servidor, token: ajustes.token) else { return }
        ocupado = true
        decir("Preparando la ROM del locke…")
        Task.detached { [weak self] in
            do {
                let (rom, sav) = try Almacen.prepararROM(srv: srv, locke: locke, originalURL: orig)
                await MainActor.run {
                    guard let self else { return }
                    self.ocupado = false
                    self.sesionJuego = SesionActiva(srv: srv, locke: locke, romURL: rom, savURL: sav)
                }
            } catch let e as Rechazado where e.codigo == 401 {
                await MainActor.run { self?.ocupado = false; self?.cerrarSesion("Tu sesión ha caducado. Entra otra vez.") }
            } catch is SinRed {
                await MainActor.run { self?.ocupado = false; self?.decir("No hay conexión con el servidor.", Tema.mal) }
            } catch {
                await MainActor.run { self?.ocupado = false; self?.decir(error.localizedDescription, Tema.mal) }
            }
        }
    }

    func cerrarJuego() {
        sesionJuego = nil
        decir("Partida guardada.")
    }
}

struct PokeballIcon: View {
    var body: some View {
        ZStack {
            Circle().trim(from: 0.5, to: 1.0).fill(Tema.oro)
            Circle().trim(from: 0.0, to: 0.5).fill(Tema.tinta)
            Rectangle().fill(Tema.hoja).frame(height: 3)
            Circle().fill(Tema.hoja).frame(width: 9, height: 9)
            Circle().fill(Tema.tinta).frame(width: 5, height: 5)
        }
        .frame(width: 22, height: 22)
    }
}

struct CabeceraView: View {
    @ObservedObject var vm: AppModel
    var body: some View {
        HStack(spacing: 10) {
            PokeballIcon()
            Text("Sincrolocke").font(.headline).foregroundColor(Tema.tinta)
            Spacer()
            if vm.autenticado {
                Text(vm.ajustes.usuario).font(.subheadline).foregroundColor(Tema.suave)
                Button("Cerrar sesión") { vm.cerrarSesion() }
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Tema.hoja)
                    .foregroundColor(Tema.tinta)
                    .overlay(Rectangle().stroke(Tema.linea, lineWidth: 1))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Tema.hoja)
    }
}

struct EntrarView: View {
    @ObservedObject var vm: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Entra en Sincrolocke").font(.title3.bold()).foregroundColor(Tema.tinta)
                    if vm.direccionFija == nil {
                        CampoTexto(titulo: "Dirección de la web", texto: $vm.servidorInput, seguro: false, placeholder: "https://nombre.tu-red.ts.net")
                    }
                    CampoTexto(titulo: "Usuario", texto: $vm.usuarioInput, seguro: false, placeholder: "")
                    CampoTexto(titulo: "Contraseña", texto: $vm.claveInput, seguro: true, placeholder: "")
                    Button(action: { vm.entrar() }) {
                        Text(vm.ocupado ? "Entrando…" : "Entrar")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(vm.ocupado ? Tema.linea : Tema.tinta)
                            .foregroundColor(Tema.papel)
                    }
                    .disabled(vm.ocupado)
                }
                .padding(18)
                .background(Tema.hoja)
                .overlay(Rectangle().stroke(Tema.linea, lineWidth: 1))

                Text(vm.mensaje).font(.footnote).foregroundColor(vm.colorMensaje)
            }
            .padding(20)
        }
    }
}

struct CampoTexto: View {
    let titulo: String
    @Binding var texto: String
    let seguro: Bool
    let placeholder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(titulo).font(.subheadline.weight(.semibold)).foregroundColor(Tema.tinta)
            Group {
                if seguro {
                    SecureField(placeholder, text: $texto)
                } else {
                    TextField(placeholder, text: $texto)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .padding(10)
            .background(Tema.papel)
            .foregroundColor(Tema.tinta)
            .overlay(Rectangle().stroke(Tema.linea, lineWidth: 1))
        }
    }
}

struct ListaLockesView: View {
    @ObservedObject var vm: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Tus lockes").font(.title3.bold()).foregroundColor(Tema.tinta)
                    Spacer()
                    Button("Actualizar") { vm.cargarLockes() }
                        .font(.subheadline)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Tema.hoja).foregroundColor(Tema.tinta)
                        .overlay(Rectangle().stroke(Tema.linea, lineWidth: 1))
                }
                ForEach(vm.lockes) { l in
                    Button {
                        if l.listo { vm.lockeSeleccionado = l }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(l.nombre).font(.headline).foregroundColor(Tema.tinta)
                                Text(l.listo ? (l.jugadores == 1 ? "1 jugador" : "\(l.jugadores) jugadores") : "El administrador aún no ha subido la ROM")
                                    .font(.subheadline).foregroundColor(Tema.suave)
                            }
                            Spacer()
                            if l.listo { Text("›").font(.title2).foregroundColor(Tema.oro) }
                        }
                        .padding(16)
                        .background(Tema.hoja)
                        .overlay(Rectangle().stroke(Tema.linea, lineWidth: 1))
                    }
                    .disabled(!l.listo)
                }
                if !vm.mensaje.isEmpty {
                    Text(vm.mensaje).font(.footnote).foregroundColor(vm.colorMensaje)
                }
            }
            .padding(20)
        }
    }
}

struct LockeDetalleView: View {
    @ObservedObject var vm: AppModel
    let locke: LockeInfo
    @State private var eligiendoROM = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button("‹ Tus lockes") { vm.lockeSeleccionado = nil }
                        .font(.subheadline)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Tema.hoja).foregroundColor(Tema.tinta)
                        .overlay(Rectangle().stroke(Tema.linea, lineWidth: 1))
                    Spacer()
                    if let url = URL(string: "\(vm.ajustes.servidor)/#locke=\(locke.id)") {
                        Link("Ver en la web", destination: url)
                            .font(.subheadline)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Tema.hoja).foregroundColor(Tema.tinta)
                            .overlay(Rectangle().stroke(Tema.linea, lineWidth: 1))
                    }
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text(locke.nombre).font(.title3.bold()).foregroundColor(Tema.tinta)
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Tu HeartGold original").font(.subheadline.weight(.semibold)).foregroundColor(Tema.tinta)
                            Text(vm.ajustes.originalNombre.isEmpty ? "Sin elegir" : vm.ajustes.originalNombre)
                                .font(.footnote).foregroundColor(vm.ajustes.originalNombre.isEmpty ? Tema.oro : Tema.suave)
                        }
                        Spacer()
                        Button("Elegir…") { eligiendoROM = true }
                            .font(.subheadline)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Tema.papel).foregroundColor(Tema.tinta)
                            .overlay(Rectangle().stroke(Tema.linea, lineWidth: 1))
                    }
                    Button(action: { vm.jugar(locke) }) {
                        Text(vm.ocupado ? "Preparando…" : "Jugar")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(vm.ocupado ? Tema.linea : Tema.tinta)
                            .foregroundColor(Tema.papel)
                    }
                    .disabled(vm.ocupado)
                }
                .padding(18)
                .background(Tema.hoja)
                .overlay(Rectangle().stroke(Tema.linea, lineWidth: 1))
                Text(vm.mensaje).font(.footnote).foregroundColor(vm.colorMensaje)
            }
            .padding(20)
        }
        .fileImporter(isPresented: $eligiendoROM, allowedContentTypes: [UTType.data], allowsMultipleSelection: false) { res in
            if case .success(let urls) = res, let u = urls.first {
                vm.guardarROMOriginal(u)
            }
        }
    }
}
