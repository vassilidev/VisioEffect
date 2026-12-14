import SwiftUI

/// The first launch, one thing at a time: each step moves on by itself once it is done.
struct Onboarding: View {
    @ObservedObject var engine: Engine
    let finish: () -> Void
    @State private var step = 0
    @State private var learning = false

    private static let titles = ["Autorise la caméra", "Montre-moi ta pièce", "Montre-moi tes gestes", "Choisis VisioEffect dans ta visio"]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                Text("VisioEffect").font(Theme.display(30)).fontDesign(nil).foregroundStyle(Theme.blue).rotationEffect(.degrees(-1.5))
                Spacer()
                progress
            }
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Étape \(step + 1) sur 4").font(.callout.weight(.bold)).foregroundStyle(Theme.soft)
                    Text(Self.titles[step]).font(Theme.display(34)).fontDesign(nil).foregroundStyle(Theme.blue)
                }
                switch step {
                case 0: camera
                case 1: decor
                case 2: gestures
                default: call
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        .padding(28)
        .frame(width: 680)
        .foregroundStyle(Theme.ink)
        .fontDesign(.rounded)
        .tint(Theme.blue)
        .background(Dots())
        .task(id: step) { enter() }
        .onChange(of: cameraReady) { _, ready in if ready, step == 0 { next() } }
        .onChange(of: engine.calibrating) { was, now in
            if step == 1, was, !now, engine.decorReady { next(after: 1.2) }
        }
        .onChange(of: engine.lesson == nil) { _, over in
            if step == 2, learning, over { learning = false; next(after: 0.6) }
        }
    }

    private func enter() {
        switch step {
        case 0:
            if cameraReady { next(after: 0.8) }
        case 1:
            engine.previewOpen = true
            engine.calibrate()
        case 3:
            engine.previewOpen = false
        default:
            break
        }
    }

    private func next(after delay: Double = 0) {
        let from = step
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard step == from else { return }
            if step == 3 { finish() } else { step += 1 }
        }
    }

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(0..<4) { index in
                Capsule()
                    .fill(index < step ? Theme.green : index == step ? Theme.yellow : Theme.paper)
                    .overlay(Capsule().strokeBorder(Theme.ink, lineWidth: 2))
                    .frame(width: index == step ? 34 : 14, height: 14)
            }
        }
    }

    private func text(_ string: String) -> some View {
        Text(string).font(.system(size: 16, weight: .medium)).fixedSize(horizontal: false, vertical: true)
    }

    private func skip(_ title: String = "Passer", action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.soft)
            .underline()
    }

    private func waiting(_ string: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(string).font(.callout.weight(.semibold)).foregroundStyle(Theme.soft)
        }
    }

    // MARK: 1. the camera

    private var cameraReady: Bool { [.idle, .preview, .live].contains(engine.status) }

    private var camera: some View {
        VStack(alignment: .leading, spacing: 18) {
            text("VisioEffect ajoute une caméra « VisioEffect » à ton Mac. macOS te demande ton accord une seule fois.")
            settingsSketch
            switch engine.status {
            case .needsExtension:
                text("Dans les Réglages, ouvre Général → Ouverture et extensions → Extensions de caméra, puis active VisioEffect. Reviens ici ensuite : la suite démarre toute seule.")
                HStack(spacing: 18) {
                    Button { open("x-apple.systempreferences:com.apple.LoginItems-Settings.extension") } label: {
                        Label("Ouvrir les Réglages", systemImage: "gearshape.fill")
                    }
                    .buttonStyle(PopButton())
                    waiting("En attente de ton accord…")
                }
            case .needsRestart:
                problem("macOS finit d’installer la caméra au redémarrage : redémarre ton Mac, VisioEffect reprendra ici.")
            case .extensionFailed(let message):
                problem(Bundle.main.bundlePath.hasPrefix("/Applications/")
                        ? "La caméra n’a pas pu s’installer : \(message)"
                        : "Cette copie de VisioEffect n’est pas dans le dossier Applications. Glisse-la dans Applications, puis ouvre-la depuis là.")
            case .webcamDenied:
                problem("VisioEffect a besoin de ta webcam pour fabriquer la sienne.")
                Button("Autoriser l’accès à la webcam") { open("x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") }
                    .buttonStyle(PopButton())
            case .noWebcam:
                problem("Aucune webcam trouvée : branche-en une, la suite démarre toute seule.")
            default:
                waiting("Installation de la caméra…")
            }
            skip("Plus tard") { step = 1 }
        }
    }

    /// What to look for in System Settings, drawn.
    private var settingsSketch: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Extensions de caméra").font(.callout.weight(.bold)).foregroundStyle(Theme.soft)
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30)
                Text("VisioEffect").font(.body.weight(.bold))
                Spacer()
                Capsule().fill(cameraReady ? Theme.green : Theme.paper)
                    .overlay(alignment: cameraReady ? .trailing : .leading) {
                        Circle().fill(.white).overlay(Circle().strokeBorder(Theme.ink, lineWidth: 2)).padding(3)
                    }
                    .overlay(Capsule().strokeBorder(Theme.ink, lineWidth: 2))
                    .frame(width: 46, height: 26)
                    .animation(.snappy, value: cameraReady)
            }
            .padding(12)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.ink.opacity(0.25), lineWidth: 1.5))
        }
        .frame(maxWidth: 380)
    }

    private func problem(_ string: String) -> some View {
        Label { text(string) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.red) }
    }

    private func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }

    // MARK: 2. the room

    private var decor: some View {
        VStack(alignment: .leading, spacing: 18) {
            text("Pour te faire disparaître, VisioEffect doit connaître ta pièce sans toi. Sors du cadre quelques secondes. Ordi sur les genoux ? Reste là et penche-toi lentement à gauche, puis à droite.")
            preview {
                if engine.calibrating {
                    Pill(text: engine.decorHint)
                    if let progress = engine.decorProgress { ProgressBar(value: Double(progress) / 100) }
                } else if engine.decorReady {
                    Pill(text: "✓ Décor mémorisé", fill: Theme.green)
                }
            }
            HStack(spacing: 18) {
                if engine.decorReady, !engine.calibrating {
                    Button("Continuer") { next() }.buttonStyle(PopButton())
                }
                skip {
                    engine.stopCalibrating()
                    next()
                }
            }
        }
    }

    private func preview(@ViewBuilder overlay: () -> some View) -> some View {
        ZStack(alignment: .topLeading) {
            PreviewView(engine: engine)
            overlay()
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .card(.black)
    }

    // MARK: 3. the gestures

    /// The gestures the calibration will ask for (a swipe or a roll is not shown: it is a movement, not a pose).
    private var shownGestures: [Gesture] {
        var seen = Set<Gesture>()
        return engine.slots.filter(\.enabled).map(\.gesture).filter { $0 != .none && !$0.moves && seen.insert($0).inserted }
    }

    private var gestures: some View {
        VStack(alignment: .leading, spacing: 18) {
            if learning, let lesson = engine.lesson {
                preview {
                    Pill(text: lesson.recording ? "● Garde la pose" : "Prépare-toi… \(lesson.left)", recording: lesson.recording)
                }
                LessonCard(lesson: lesson)
                skip("Arrêter") {
                    engine.stopCalibrating()
                    learning = false
                    next()
                }
            } else {
                text("Chaque effet se lance d’un geste. Montre-les une fois à VisioEffect : il les reconnaîtra à ta façon. Une minute, pas plus.")
                HStack(spacing: 10) {
                    ForEach(shownGestures) { Sketch(gesture: $0, size: 64) }
                }
                HStack(spacing: 18) {
                    Button {
                        learning = true
                        engine.previewOpen = true
                        engine.learnGestures()
                    } label: {
                        Label("C’est parti", systemImage: "hand.raised.fill")
                    }
                    .buttonStyle(PopButton())
                    skip { next() }
                }
            }
        }
    }

    // MARK: 4. the call

    private var call: some View {
        VStack(alignment: .leading, spacing: 18) {
            text("Dans Meet, Zoom ou Teams, ouvre les réglages vidéo et choisis la caméra « VisioEffect ». Ta webcam s’allume toute seule pendant l’appel.")
            cameraMenuSketch
            if engine.usedInCall {
                Label("Ça marche : une visio utilise VisioEffect.", systemImage: "checkmark.circle.fill")
                    .font(.body.weight(.bold)).foregroundStyle(Color(hex: 0x12A150))
            } else {
                waiting("Tu peux le faire maintenant, ou au début de ta prochaine visio.")
            }
            text("Pour disparaître, fais un geste. Pour revenir, refais n’importe quel geste de disparition.")
                .foregroundStyle(Theme.soft)
            Button("Terminer") {
                engine.previewOpen = false
                finish()
            }
            .buttonStyle(PopButton())
        }
    }

    /// The camera menu of a call, drawn: your webcams, and VisioEffect picked.
    private var cameraMenuSketch: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Caméra").font(.callout.weight(.bold)).foregroundStyle(Theme.soft).padding(.horizontal, 10).padding(.bottom, 4)
            ForEach(engine.webcams.prefix(2), id: \.uniqueID) { webcam in
                Text(webcam.localizedName).padding(.horizontal, 10).padding(.vertical, 6).foregroundStyle(Theme.soft)
            }
            HStack {
                Text("VisioEffect").font(.body.weight(.bold))
                Spacer()
                Image(systemName: "checkmark").font(.body.weight(.black))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.ink, lineWidth: 2))
        }
        .padding(10)
        .frame(maxWidth: 320, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.ink.opacity(0.25), lineWidth: 1.5))
    }
}
