import SwiftUI
import GameController
import UIKit

/// Bits de botones DS (activos en 0, según hardware NDS y `melonDS::NDS::SetKeyMask`).
private enum DSKey {
    static let a: UInt32 = 1 << 0
    static let b: UInt32 = 1 << 1
    static let select: UInt32 = 1 << 2
    static let start: UInt32 = 1 << 3
    static let right: UInt32 = 1 << 4
    static let left: UInt32 = 1 << 5
    static let up: UInt32 = 1 << 6
    static let down: UInt32 = 1 << 7
    static let r: UInt32 = 1 << 8
    static let l: UInt32 = 1 << 9
    static let x: UInt32 = 1 << 10
    static let y: UInt32 = 1 << 11
}

@MainActor
final class JuegoController: ObservableObject {
    @Published var topImage: CGImage?
    @Published var bottomImage: CGImage?
    @Published var estadoTexto: String = "Iniciando melonDS…"
    @Published var estadoColor: Color = Tema.suave
    @Published var errorInicio: String?
    @Published var confirmandoSalida = false

    let core = MelonCore()
    private var vigilante: SesionVigilante?
    private var displayTimer: Timer?
    private var touchMask: UInt32 = 0
    private var padMask: UInt32 = 0
    private let haptics = UIImpactFeedbackGenerator(style: .light)

    func arrancar(sesion: SesionActiva) {
        var err: NSError?
        guard core.iniciarConROM(sesion.romURL.path, rutaSav: sesion.savURL.path, error: &err) else {
            errorInicio = err?.localizedDescription ?? "No se pudo iniciar el emulador."
            return
        }
        let v = SesionVigilante(srv: sesion.srv, lockeId: sesion.locke.id, core: core, rutaROM: sesion.romURL) { [weak self] txt, color in
            DispatchQueue.main.async {
                self?.estadoTexto = txt
                switch color {
                case .ok: self?.estadoColor = Tema.bien
                case .error: self?.estadoColor = Tema.mal
                case .normal: self?.estadoColor = Tema.suave
                }
            }
        }
        vigilante = v
        v.iniciar()

        displayTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.topImage = self.core.copiarPantallaSuperior()
            self.bottomImage = self.core.copiarPantallaInferior()
            self.pollGamepad()
        }
    }

    func detener() {
        displayTimer?.invalidate()
        displayTimer = nil
        vigilante?.detener()
        vigilante = nil
        core.detener()
    }

    func pausar(_ si: Bool) {
        core.pausar(si)
        if si { core.guardarPartida() }
    }

    func presionar(_ bit: UInt32, si: Bool) {
        if si {
            if (touchMask & bit) == 0 { haptics.impactOccurred() }
            touchMask |= bit
        } else {
            touchMask &= ~bit
        }
        actualizarMask()
    }

    private func pollGamepad() {
        guard let gp = GCController.controllers().first?.extendedGamepad else {
            if padMask != 0 { padMask = 0; actualizarMask() }
            return
        }
        var m: UInt32 = 0
        if gp.buttonB.isPressed { m |= DSKey.a } // A físico Nintendo suele estar a la derecha
        if gp.buttonA.isPressed { m |= DSKey.b }
        if gp.buttonY.isPressed { m |= DSKey.x }
        if gp.buttonX.isPressed { m |= DSKey.y }
        if gp.leftShoulder.isPressed { m |= DSKey.l }
        if gp.rightShoulder.isPressed { m |= DSKey.r }
        if gp.buttonMenu.isPressed { m |= DSKey.start }
        if gp.buttonOptions?.isPressed == true { m |= DSKey.select }
        if gp.dpad.up.isPressed || gp.leftThumbstick.yAxis.value > 0.5 { m |= DSKey.up }
        if gp.dpad.down.isPressed || gp.leftThumbstick.yAxis.value < -0.5 { m |= DSKey.down }
        if gp.dpad.left.isPressed || gp.leftThumbstick.xAxis.value < -0.5 { m |= DSKey.left }
        if gp.dpad.right.isPressed || gp.leftThumbstick.xAxis.value > 0.5 { m |= DSKey.right }
        if m != padMask {
            padMask = m
            actualizarMask()
        }
    }

    private func actualizarMask() {
        let active = touchMask | padMask
        core.setKeyMask((~active) & 0xFFF)
    }

    func tocarInferior(en p: CGPoint, tam: CGSize) {
        guard tam.width > 0, tam.height > 0 else { return }
        let x = max(0, min(255, Int(p.x / tam.width * 256)))
        let y = max(0, min(191, Int(p.y / tam.height * 192)))
        core.touchScreenX(UInt16(x), y: UInt16(y))
    }

    func soltarInferior() {
        core.releaseScreen()
    }
}

struct JuegoView: View {
    let sesion: SesionActiva
    let alSalir: () -> Void
    @StateObject private var ctrl = JuegoController()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 6) {
            // Barra superior discreta de sincronización
            HStack(spacing: 8) {
                Circle().fill(ctrl.estadoColor).frame(width: 8, height: 8)
                Text(ctrl.estadoTexto)
                    .font(.caption2)
                    .foregroundColor(Tema.suave)
                    .lineLimit(1)
                Spacer()
                Button("Salir") { ctrl.confirmandoSalida = true }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Tema.hoja).foregroundColor(Tema.tinta)
                    .overlay(Rectangle().stroke(Tema.linea, lineWidth: 1))
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)

            if let err = ctrl.errorInicio {
                Spacer()
                Text(err).foregroundColor(Tema.mal).padding()
                Button("Volver") { alSalir() }
                    .padding(12).background(Tema.hoja).foregroundColor(Tema.tinta)
                Spacer()
            } else {
                // Pantalla superior (256x192)
                PantallaDS(imagen: ctrl.topImage)
                    .aspectRatio(256.0 / 192.0, contentMode: .fit)
                    .padding(.horizontal, 4)

                // Pantalla inferior táctil (256x192)
                GeometryReader { geo in
                    PantallaDS(imagen: ctrl.bottomImage)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in ctrl.tocarInferior(en: val.location, tam: geo.size) }
                                .onEnded { _ in ctrl.soltarInferior() }
                        )
                }
                .aspectRatio(256.0 / 192.0, contentMode: .fit)
                .padding(.horizontal, 4)

                // Controles virtuales
                HStack(spacing: 12) {
                    VStack(spacing: 6) {
                        HStack {
                            BotonDS("L", bit: DSKey.l, ctrl: ctrl, w: 58, h: 30)
                            Spacer()
                        }
                        DPadView(ctrl: ctrl)
                    }
                    Spacer()
                    VStack(spacing: 6) {
                        HStack {
                            Spacer()
                            BotonDS("R", bit: DSKey.r, ctrl: ctrl, w: 58, h: 30)
                        }
                        BotonesABXYView(ctrl: ctrl)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)

                HStack(spacing: 28) {
                    BotonDS("SELECT", bit: DSKey.select, ctrl: ctrl, w: 72, h: 28)
                    BotonDS("START", bit: DSKey.start, ctrl: ctrl, w: 72, h: 28)
                }
                .padding(.bottom, 8)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear { ctrl.arrancar(sesion: sesion) }
        .onDisappear { ctrl.detener() }
        .onChange(of: scenePhase) { phase in
            ctrl.pausar(phase != .active)
        }
        .alert("Cerrar partida", isPresented: $ctrl.confirmandoSalida) {
            Button("Cancelar", role: .cancel) {}
            Button("Guardar y salir", role: .destructive) {
                ctrl.detener()
                alSalir()
            }
        } message: {
            Text("Se guardará tu partida y se intentarán enviar los últimos datos antes de salir.")
        }
    }
}

private struct PantallaDS: View {
    let imagen: CGImage?
    var body: some View {
        ZStack {
            Color.black
            if let imagen {
                Image(decorative: imagen, scale: 1.0)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            }
        }
        .overlay(Rectangle().stroke(Tema.linea.opacity(0.4), lineWidth: 1))
    }
}

private struct BotonDS: View {
    let etiqueta: String
    let bit: UInt32
    let ctrl: JuegoController
    let w: CGFloat
    let h: CGFloat
    @State private var pulsado = false

    init(_ etiqueta: String, bit: UInt32, ctrl: JuegoController, w: CGFloat = 46, h: CGFloat = 46) {
        self.etiqueta = etiqueta
        self.bit = bit
        self.ctrl = ctrl
        self.w = w
        self.h = h
    }

    var body: some View {
        Text(etiqueta)
            .font(.caption.bold())
            .foregroundColor(pulsado ? Tema.papel : Tema.tinta)
            .frame(width: w, height: h)
            .background(pulsado ? Tema.oro : Tema.hoja.opacity(0.9))
            .cornerRadius(w == h ? w / 2 : 8)
            .overlay(RoundedRectangle(cornerRadius: w == h ? w / 2 : 8).stroke(Tema.linea, lineWidth: 1))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !pulsado { pulsado = true; ctrl.presionar(bit, si: true) }
                    }
                    .onEnded { _ in
                        pulsado = false; ctrl.presionar(bit, si: false)
                    }
            )
    }
}

private struct DPadView: View {
    let ctrl: JuegoController
    var body: some View {
        VStack(spacing: 4) {
            BotonDS("▲", bit: DSKey.up, ctrl: ctrl, w: 46, h: 42)
            HStack(spacing: 4) {
                BotonDS("◀", bit: DSKey.left, ctrl: ctrl, w: 42, h: 46)
                Color.clear.frame(width: 40, height: 40)
                BotonDS("▶", bit: DSKey.right, ctrl: ctrl, w: 42, h: 46)
            }
            BotonDS("▼", bit: DSKey.down, ctrl: ctrl, w: 46, h: 42)
        }
    }
}

private struct BotonesABXYView: View {
    let ctrl: JuegoController
    var body: some View {
        VStack(spacing: 4) {
            BotonDS("X", bit: DSKey.x, ctrl: ctrl)
            HStack(spacing: 34) {
                BotonDS("Y", bit: DSKey.y, ctrl: ctrl)
                BotonDS("A", bit: DSKey.a, ctrl: ctrl)
            }
            BotonDS("B", bit: DSKey.b, ctrl: ctrl)
        }
    }
}
