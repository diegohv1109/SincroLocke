import SwiftUI

/// Paleta oscura exacta de `cliente/lanzador.py`.
enum Tema {
    static let papel = Color(red: 0x17/255, green: 0x19/255, blue: 0x26/255)
    static let hoja = Color(red: 0x20/255, green: 0x23/255, blue: 0x3a/255)
    static let tinta = Color(red: 0xf0/255, green: 0xea/255, blue: 0xd9/255)
    static let suave = Color(red: 0xa5/255, green: 0xa5/255, blue: 0xb8/255)
    static let linea = Color(red: 0x3a/255, green: 0x3e/255, blue: 0x5a/255)
    static let oro = Color(red: 0xf0/255, green: 0xb9/255, blue: 0x3e/255)
    static let bien = Color(red: 0x58/255, green: 0xc0/255, blue: 0x7a/255)
    static let mal = Color(red: 0xf0/255, green: 0x83/255, blue: 0x7a/255)
}

@main
struct SincrolockeApp: App {
    @StateObject private var vm = AppModel()

    var body: some Scene {
        WindowGroup {
            ZStack {
                Tema.papel.ignoresSafeArea()
                if let sesionJuego = vm.sesionJuego {
                    JuegoView(sesion: sesionJuego) {
                        vm.cerrarJuego()
                    }
                } else {
                    VStack(spacing: 0) {
                        CabeceraView(vm: vm)
                        Rectangle().fill(Tema.linea).frame(height: 1)
                        if vm.autenticado {
                            if let locke = vm.lockeSeleccionado {
                                LockeDetalleView(vm: vm, locke: locke)
                            } else {
                                ListaLockesView(vm: vm)
                            }
                        } else {
                            EntrarView(vm: vm)
                        }
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
