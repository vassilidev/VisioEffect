import AVFoundation
import SwiftUI

/// The website's look (docs/index.html), a bit calmer.
enum Theme {
    static let ink = Color(hex: 0x1A1AB8)
    static let blue = Color(hex: 0x2B2BE8)
    static let pink = Color(hex: 0xFF9EC4)
    static let dot = Color(hex: 0xFF7DB0)
    static let yellow = Color(hex: 0xFFE53B)
    static let green = Color(hex: 0x22D36B)
    static let red = Color(hex: 0xFF3B30)
    static let paper = Color(hex: 0xFFFDF8)
    static let soft = ink.opacity(0.68)

    static func display(_ size: CGFloat) -> Font { .custom("BagelFatOne-Regular", size: size) }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension View {
    /// A paper card with an ink border and a hard shadow.
    func card(_ fill: Color = Theme.paper, radius: CGFloat = 12, shadow: CGFloat = 4) -> some View {
        background(RoundedRectangle(cornerRadius: radius).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.ink, lineWidth: 2))
            .background(RoundedRectangle(cornerRadius: radius).fill(Theme.ink).offset(x: shadow, y: shadow))
    }
}

/// A chunky button that sinks into its shadow when pressed.
struct PopButton: ButtonStyle {
    var fill = Theme.yellow
    var small = false

    func makeBody(configuration: Configuration) -> some View { PopLabel(configuration: configuration, style: self) }

    private struct PopLabel: View {
        let configuration: Configuration
        let style: PopButton
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let down: CGFloat = configuration.isPressed ? 3 : 0
            configuration.label
                .font(.system(style.small ? .callout : .body, design: .rounded).weight(.bold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, style.small ? 10 : 14).padding(.vertical, style.small ? 4 : 7)
                .background(RoundedRectangle(cornerRadius: 9).fill(style.fill))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.ink, lineWidth: 2))
                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.ink).offset(x: 3 - down, y: 3 - down))
                .offset(x: down, y: down)
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.4)
                .animation(.spring(response: 0.16, dampingFraction: 0.55), value: configuration.isPressed)
        }
    }
}

/// Pink with dots, like the website.
struct Dots: View {
    var body: some View {
        SwiftUI.Canvas { context, size in
            for x in stride(from: 11.0, to: size.width, by: 22) {
                for y in stride(from: 11.0, to: size.height, by: 22) {
                    context.fill(Path(ellipseIn: CGRect(x: x - 2.4, y: y - 2.4, width: 4.8, height: 4.8)), with: .color(Theme.dot))
                }
            }
        }
        .background(Theme.pink)
    }
}

struct MainView: View {
    @ObservedObject var engine: Engine
    @ObservedObject var updater: Updater
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("sounds") private var sounds = true
    @State private var offAirOpen = false

    var body: some View {
        if onboarded { main } else { Onboarding(engine: engine) { onboarded = true } }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            if let version = updater.available { updateBox(version) }
            if let problem = problem { problemBox(problem) }
            if let card = engine.shownCard { offAirBox(card) }
            if engine.reactionsOn {
                problemBox(("Les Réactions de macOS sont activées : certains gestes lancent des ballons ou des confettis dans ta vidéo. Désactive-les dans le Centre de contrôle → Effets vidéo.", nil, nil))
            }
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 18) {
                    preview
                    if let decor { decorLine(decor) }
                    if let lesson = engine.lesson {
                        LessonCard(lesson: lesson)
                    } else if engine.pilotLeft != nil {
                        pilotCard
                    } else {
                        controls
                    }
                    footer
                }
                .frame(width: 560)
                Color.clear.frame(width: 440)
            }
            .overlay(alignment: .topTrailing) {   // as tall as the left column: the effects scroll
                ScrollView {
                    effects.padding(.leading, 2).padding(.trailing, 16).padding(.vertical, 4)
                }
                .scrollIndicators(.never)
                .frame(width: 440)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            }
        }
        .padding(24)
        .frame(width: 1080)
        .foregroundStyle(Theme.ink)
        .fontDesign(.rounded)
        .tint(Theme.blue)
        .background(Dots())
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text("VisioEffect").font(Theme.display(38)).fontDesign(nil).foregroundStyle(Theme.blue).rotationEffect(.degrees(-1.5))
                Text("Dans Meet, Zoom ou Teams, choisis la caméra « VisioEffect ».").font(.body.weight(.medium))
            }
            Spacer()
            statusBadge
        }
    }

    private var statusBadge: some View {
        let (text, color): (String, Color) = {
            switch engine.status {
            case .live where engine.shownCard != nil: return ("En visio · hors antenne", Theme.red)
            case .live: return ("En visio · effets actifs", Theme.green)
            case .preview: return ("Aperçu", Theme.blue)
            case .idle: return ("En veille · webcam éteinte", Theme.soft)
            case .starting: return ("Démarrage…", Theme.soft)
            default: return ("Action requise", Theme.red)
            }
        }()
        return HStack(spacing: 7) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(text).font(.callout.weight(.bold))
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .card(radius: 14, shadow: 3)
    }

    private var problem: (String, String?, URL?)? {
        switch engine.status {
        case .needsExtension:
            return ("Autorise la caméra VisioEffect : Réglages Système → Général → Ouverture et extensions → Extensions de caméra, puis active VisioEffect.",
                    "Ouvrir les Réglages", URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"))
        case .needsRestart:
            return ("La caméra VisioEffect a été mise à jour : redémarre ton Mac pour qu’elle marche à nouveau.", nil, nil)
        case .extensionFailed where !Bundle.main.bundlePath.hasPrefix("/Applications/"):
            return ("Cette copie de VisioEffect n’est pas dans le dossier Applications, la caméra ne peut donc pas s’installer. Glisse VisioEffect dans Applications et ouvre-la depuis là.", nil, nil)
        case .extensionFailed(let message):
            return ("La caméra VisioEffect n’a pas pu s’installer : \(message)", nil, nil)
        case .webcamDenied:
            return ("VisioEffect n’a pas accès à ta webcam.", "Autoriser l’accès",
                    URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"))
        case .noWebcam:
            return ("Aucune webcam trouvée.", nil, nil)
        default:
            return nil
        }
    }

    private func problemBox(_ problem: (String, String?, URL?)) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(Theme.red)
            Text(problem.0).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let label = problem.1, let url = problem.2 {
                Button(label) { NSWorkspace.shared.open(url) }.buttonStyle(PopButton(fill: Theme.paper))
            }
        }
        .padding(14)
        .card(Theme.yellow)
    }

    private func offAirBox(_ card: Card) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "tv.fill").font(.title2)
            Text("Tu es hors antenne : l’appel voit « \(card.title) » à la place de ton image.")
                .font(.body.weight(.bold)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Revenir à l’antenne") { engine.goOffAir(nil) }.buttonStyle(PopButton(fill: Theme.paper))
        }
        .foregroundStyle(.white)
        .padding(14)
        .card(Theme.red)
    }

    private func updateBox(_ version: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(Theme.blue)
            Text("VisioEffect \(version) est prête. Elle s’installe toute seule quand tu fermes cette fenêtre, en dehors des visios.")
                .font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Redémarrer maintenant") { updater.install() }.buttonStyle(PopButton(fill: Theme.paper))
        }
        .padding(14)
        .card(Theme.paper)
    }

    /// What VisioEffect knows of the room behind you, while the webcam runs.
    private var decor: (String, Color)? {
        if !engine.decorReady { return ("Pas encore de décor : sors du cadre quelques secondes, VisioEffect le mémorise.", Theme.red) }
        guard [.live, .preview].contains(engine.status), !engine.calibrating else { return nil }
        if let age = engine.decorAge, age >= Engine.decorStale {
            return ("Le décor derrière toi date de \(duration(age)). Sors du cadre 2 secondes avant de disparaître : il se met à jour tout seul.", Theme.yellow)
        }
        return ("Décor à jour. Il se rafraîchit en continu, et en entier dès que tu sors du cadre.", Theme.green)
    }

    private func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes < 48 * 60 ? "\(minutes / 60) h" : "\(minutes / 1440) jours"
    }

    private func decorLine(_ decor: (String, Color)) -> some View {
        HStack(spacing: 9) {
            Circle().fill(decor.1).frame(width: 10, height: 10).overlay(Circle().strokeBorder(Theme.ink, lineWidth: 1.5))
            Text(decor.0).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Over the preview while it is off: the webcam stays off until asked.
    private var previewOff: some View {
        let inCall = engine.status == .live
        return VStack(spacing: 10) {
            Image(systemName: inCall ? "video.fill" : "video.slash.fill").font(.system(size: 30))
            Text(inCall ? "En visio" : "Ta webcam est éteinte").font(Theme.display(26)).fontDesign(nil)
            Text(inCall ? "Ta webcam tourne pour l’appel." : "Elle s’allume toute seule quand une visio utilise la caméra VisioEffect.")
                .font(.callout.weight(.medium)).multilineTextAlignment(.center).opacity(0.8)
            Button { engine.previewOpen = true } label: { Label("Allumer l’aperçu", systemImage: "eye.fill") }
                .buttonStyle(PopButton())
                .padding(.top, 6)
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var busy: Bool { engine.lesson != nil || engine.pilotLeft != nil || engine.calibrating }

    private var preview: some View {
        ZStack(alignment: .topLeading) {
            PreviewView(engine: engine)
            if !engine.previewOpen { previewOff }
            if engine.previewOpen, !busy {
                Button { engine.previewOpen = false } label: { Label("Éteindre", systemImage: "eye.slash.fill") }
                    .buttonStyle(PopButton(fill: Theme.paper, small: true))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else if engine.lesson != nil || engine.calibrating {
                Button { engine.stopCalibrating() } label: { Label("Arrêter", systemImage: "xmark") }
                    .buttonStyle(PopButton(fill: Theme.paper, small: true))
                    .keyboardShortcut(.cancelAction)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if let lesson = engine.lesson {
                Pill(text: lesson.recording ? "● Garde la pose" : "Prépare-toi… \(lesson.left)", recording: lesson.recording)
                if lesson.recording { ProgressBar(value: lesson.progress) }
            } else if let left = engine.pilotLeft {
                Pill(text: "● Enregistrement · \(left) s", recording: true)
            } else if engine.calibrating {
                Pill(text: engine.decorHint)
                if let progress = engine.decorProgress { ProgressBar(value: Double(progress) / 100) }
            }
        }
        .frame(width: 560, height: 315)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .card(.black)
    }

    private var pilotCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Tu es enregistré").font(Theme.display(26)).fontDesign(nil).foregroundStyle(Theme.blue)
            Text("Regarde l’écran comme si quelqu’un te parlait : hoche la tête, cligne des yeux, gratte-toi le nez… mais ne parle pas.")
                .foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button {
                engine.learnGestures()
            } label: {
                Label("Calibrer mes gestes", systemImage: "hand.raised.fill")
            }
            .buttonStyle(PopButton())
            .help("Fais chaque geste à ta façon : VisioEffect l’apprend.")
            Button {
                engine.calibrate()
            } label: {
                Label("Calibrer le décor", systemImage: "camera.viewfinder")
            }
            .buttonStyle(PopButton(fill: Theme.paper))
            .help("À refaire si tu déplaces ta caméra ou si la pièce change.")
            Spacer()
            Button { offAirOpen = true } label: { Label("Régie", systemImage: "tv.fill") }
                .buttonStyle(PopButton(fill: Theme.paper))
                .help("Affiche un écran à la place de ton image.")
                .popover(isPresented: $offAirOpen, arrowEdge: .trailing) { OffAirPanel(engine: engine, slot: engine.offAirSlot) }
        }
    }

    private var effects: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Disparitions").font(Theme.display(30)).fontDesign(nil).foregroundStyle(Theme.blue).rotationEffect(.degrees(-1.5))
            Text("Pour revenir, refais n'importe quel geste de disparition : tu reviens dans son style.")
                .font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            ForEach(engine.slots.filter { $0.effect is Vanish }) { EffectRow(slot: $0, engine: engine) }
            Text("Effets").font(Theme.display(30)).fontDesign(nil).foregroundStyle(Theme.blue).rotationEffect(.degrees(-1.5)).padding(.top, 12)
            ForEach(engine.slots.filter { !($0.effect is Vanish || $0.effect is OffAir) }) { EffectRow(slot: $0, engine: engine) }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 18) {
                Picker("Webcam", selection: $engine.webcamID) {
                    ForEach(engine.webcams, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                }
                .frame(maxWidth: 250)
                .onAppear {
                    if !engine.webcams.contains(where: { $0.uniqueID == engine.webcamID }), let first = engine.webcams.first {
                        engine.webcamID = first.uniqueID
                    }
                }
                Spacer()
                Toggle("Son quand tu disparais", isOn: $sounds)
                Toggle("Lancer au démarrage", isOn: $engine.startsAtLogin)
            }
            .font(.body.weight(.medium))
            Text("Ta webcam ne s’allume que pendant une visio qui utilise la caméra VisioEffect, ou quand tu allumes l’aperçu.")
                .font(.footnote.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            if engine.debug {
                Text(engine.fingers).font(.footnote.monospaced())
            }
        }
    }
}

struct Pill: View {
    let text: String
    var recording = false
    var fill: Color?

    var body: some View {
        Text(text)
            .font(Theme.display(20)).fontDesign(nil)
            .foregroundStyle(recording ? .white : Theme.ink)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(fill ?? (recording ? Theme.red : Theme.yellow), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.ink, lineWidth: 2.5))
            .padding(12)
    }
}

/// Along the bottom of the preview.
struct ProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { box in
            Rectangle().fill(Theme.green).frame(width: box.size.width * value, height: 6)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .animation(.linear(duration: 0.3), value: value)
        }
    }
}

extension Engine {
    /// What to do while the room is being learnt.
    var decorHint: String {
        if capturing { return "Ne bouge rien…" }
        if let progress = decorProgress { return "Penche-toi à gauche, puis à droite · \(progress) %" }
        return "Sors du cadre, ou penche-toi d’un côté puis de l’autre"
    }
}

/// Under the preview while a gesture is being calibrated: what to do, drawn.
struct LessonCard: View {
    let lesson: Engine.Lesson

    var body: some View {
        HStack(spacing: 16) {
            Sketch(gesture: lesson.gesture, size: 120)
            VStack(alignment: .leading, spacing: 7) {
                Text("Geste \(lesson.step) sur \(lesson.steps)").font(.callout.weight(.bold)).foregroundStyle(Theme.soft)
                Text(lesson.gesture == .none ? "Maintenant, bouge normalement" : lesson.gesture.label)
                    .font(Theme.display(26)).fontDesign(nil).foregroundStyle(Theme.blue).fixedSize(horizontal: false, vertical: true)
                Text(lesson.gesture == .none
                     ? "Gratte-toi le nez, touche ton visage, parle avec les mains : VisioEffect apprend ce qui n’est pas un geste."
                     : lesson.gesture.isMine
                     ? "Invente ton geste, avec une main ou les deux, et garde-le jusqu’au bout de la barre verte. Ton visage doit rester dans le cadre."
                     : "Fais ce geste comme tu le feras en visio, et garde-le jusqu’au bout de la barre verte.")
                    .foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                Label(lesson.handSeen ? "Je vois ta main" : "Je ne vois pas ta main : lève-la bien dans le cadre",
                      systemImage: lesson.handSeen ? "checkmark.circle.fill" : "hand.raised.slash")
                    .font(.body.weight(.bold))
                    .foregroundStyle(lesson.handSeen ? Color(hex: 0x12A150) : Theme.red)
                    .opacity(lesson.gesture == .none ? 0 : 1)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct EffectRow: View {
    @ObservedObject var slot: EffectSlot
    let engine: Engine

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(slot.effect.name).font(.system(size: 16, weight: .heavy, design: .rounded))
                    Text(slot.effect.summary).font(.callout).foregroundStyle(Theme.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Toggle(slot.effect.name, isOn: $slot.enabled).labelsHidden().toggleStyle(.switch)
                Button("Tester") {
                    engine.previewOpen = true
                    slot.test()
                }.buttonStyle(PopButton(small: true)).disabled(!slot.enabled)
            }
            GesturePicker(slot: slot, engine: engine).disabled(!slot.enabled)
            if slot.effect is Autopilot { PilotRecorder(engine: engine, enabled: slot.enabled) }
        }
        .padding(14)
        .opacity(slot.enabled ? 1 : 0.6)
        .card(radius: 12, shadow: slot.enabled ? 4 : 2)
    }
}

struct GesturePicker: View {
    @ObservedObject var slot: EffectSlot
    let engine: Engine

    var body: some View {
        HStack(spacing: 12) {
            Sketch(gesture: slot.gesture, size: 76)
            Picker("Geste", selection: Binding(get: { slot.gesture }, set: { engine.assign($0, to: slot) })) {
                ForEach(Gesture.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            if slot.gesture.isMine {
                Button("Refaire") { engine.learnGestures(only: slot.gesture) }.buttonStyle(PopButton(small: true))
            }
        }
    }
}

/// The drawing of a gesture (Resources/Gestures.xcassets, same files as docs/gestures).
struct Sketch: View {
    let gesture: Gesture
    let size: CGFloat

    var body: some View {
        Group {
            if gesture == .none {
                Image(systemName: "hand.tap").font(.system(size: size * 0.4)).foregroundStyle(.gray)
            } else if gesture.isMine {
                Image(systemName: "hand.wave.fill").font(.system(size: size * 0.42)).foregroundStyle(Theme.blue)
                    .overlay(alignment: .bottomTrailing) {
                        Text(gesture.label.suffix(1)).font(.system(size: size * 0.22, weight: .heavy, design: .rounded)).foregroundStyle(Theme.ink)
                    }
            } else {
                Image(gesture.rawValue).resizable().scaledToFit().padding(size * 0.04)
            }
        }
        .frame(width: size, height: size)
        .background(Color.white, in: RoundedRectangle(cornerRadius: size * 0.2))
        .overlay(RoundedRectangle(cornerRadius: size * 0.2).strokeBorder(Theme.ink, lineWidth: 2))
    }
}

private struct PilotRecorder: View {
    @ObservedObject var engine: Engine
    let enabled: Bool

    var body: some View {
        HStack {
            Button(engine.pilotReady ? "Refaire l’enregistrement" : "M’enregistrer (30 s)") { engine.recordAutopilot() }
                .buttonStyle(PopButton(small: true))
                .disabled(!enabled || engine.pilotLeft != nil)
            Text(engine.pilotReady ? "Enregistrement prêt." : "À faire avant l’appel, fenêtre ouverte.")
                .font(.callout).foregroundStyle(Theme.soft)
        }
    }
}

struct PreviewView: NSViewRepresentable {
    let engine: Engine

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        view.layer = layer
        view.wantsLayer = true
        engine.showPreview(on: layer)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
