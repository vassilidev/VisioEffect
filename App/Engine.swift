// Webcam -> Vision -> effects -> the "VisioEffect" camera.
// The webcam only runs while a call reads the VisioEffect camera or the app's preview is open.
import AVFoundation
import CoreImage
import ServiceManagement
import Vision

final class EffectSlot: ObservableObject, Identifiable {
    let effect: Effect
    var id: String { effect.name }
    @Published var enabled: Bool {
        didSet {
            isOn = enabled
            UserDefaults.standard.set(enabled, forKey: "effect.\(effect.name)")
        }
    }
    @Published var gesture: Gesture {
        didSet {
            detector = gesture
            UserDefaults.standard.set(gesture.rawValue, forKey: "gesture.\(effect.name)")
        }
    }
    fileprivate var isOn: Bool          // read on the video queue
    fileprivate var detector: Gesture   // read on the video queue
    fileprivate var pendingTrigger = false
    fileprivate var held = 0.0, seen = -9.0, last = -9.0, armed = true
    fileprivate var wasOn: Bool         // video queue: isOn as of the last frame

    init(_ effect: Effect) {
        self.effect = effect
        let saved = UserDefaults.standard.object(forKey: "effect.\(effect.name)") as? Bool ?? true
        enabled = saved
        isOn = saved
        wasOn = saved
        let chosen = UserDefaults.standard.string(forKey: "gesture.\(effect.name)").flatMap(Gesture.init) ?? effect.defaultGesture
        gesture = chosen
        detector = chosen
    }

    func test() { pendingTrigger = true }
}

final class Engine: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Status: Equatable { case starting, needsExtension, needsRestart, extensionFailed(String), noWebcam, webcamDenied, idle, live, preview }

    static let size = CGSize(width: 1280, height: 720)
    static let hold = 0.4, cooldown = 1.0   // seconds a gesture must be held / minimum gap between two triggers

    @Published private(set) var status = Status.starting
    @Published private(set) var webcams: [AVCaptureDevice] = []
    @Published var webcamID: String = UserDefaults.standard.string(forKey: "webcam") ?? "" {
        didSet {
            guard webcamID != oldValue else { return }
            UserDefaults.standard.set(webcamID, forKey: "webcam")
            if running { restartCapture() }
        }
    }
    @Published var previewOpen = false { didSet { tick() } }
    @Published var debug = false { didSet { let on = debug; video.async { self.debugOn = on } } }
    @Published private(set) var calibrating = false
    /// Minutes since the part of the room behind you was last seen; nil while you hide none of it.
    @Published private(set) var decorAge: Int?
    static let decorStale = 15
    @Published private(set) var capturing = false
    /// Percentage of the room seen while it is pieced together around you; nil otherwise.
    @Published private(set) var decorProgress: Int?
    @Published private(set) var fingers = ""
    @Published private(set) var reactionsOn = false
    @Published private(set) var pilotLeft: Int?          // seconds left while recording the autopilot
    @Published private(set) var pilotReady = false
    @Published private(set) var lesson: Lesson?          // the gesture being calibrated
    @Published private(set) var decorReady = (try? FileManager.default.contentsOfDirectory(atPath: Plate.folder.path))?
        .contains { $0.hasPrefix("decor-") } ?? false
    @Published private(set) var gesturesLearned = !GestureMemory.shared.isEmpty
    @Published private(set) var usedInCall = UserDefaults.standard.bool(forKey: "usedInCall")
    @Published private(set) var firedOnce = UserDefaults.standard.bool(forKey: "firedOnce")
    @Published var startsAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard startsAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            try? startsAtLogin ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            startsAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    let slots = Effect.all.map(EffectSlot.init)
    private let pilot = Effect.all.compactMap { $0 as? Autopilot }.first

    // MARK: off-air screens

    private let offAir = Effect.all.compactMap { $0 as? OffAir }.first!
    var offAirSlot: EffectSlot { slots.first { $0.effect is OffAir }! }
    @Published private(set) var shownCard: Card?         // nil: on air
    @Published var cards = Card.decode(UserDefaults.standard.string(forKey: "cards") ?? "") ?? Card.defaults {
        didSet {
            UserDefaults.standard.set(Card.encode(cards), forKey: "cards")
            readyOffAir()
        }
    }
    /// The screen picked in the window, which the gesture shows.
    @Published var pickedCard = UserDefaults.standard.integer(forKey: "card") {
        didSet {
            UserDefaults.standard.set(pickedCard, forKey: "card")
            readyOffAir()
        }
    }
    private var givenCards = ""                          // the ones the camera has

    var picked: Card { cards.first { $0.id == pickedCard } ?? cards[0] }

    private func readyOffAir() {
        let card = picked
        video.async { self.offAir.ready = card }
    }

    /// Shows this screen instead of your picture, nil to come back. Kept between calls, so you can join one off air.
    func goOffAir(_ card: Card?) {
        video.async {
            self.offAir.show(card, size: Engine.size)
            self.publishOffAir()
        }
    }

    func recordAutopilot() {
        if !running { previewOpen = true }
        video.async { self.pilot?.record() }
    }

    struct Lesson: Equatable {
        let gesture: Gesture       // .none: ordinary moves
        let step: Int, steps: Int
        let left: Int              // seconds before recording starts
        let progress: Double       // of the recording, by tenths
        let handSeen: Bool
        var recording: Bool { left == 0 }
    }
    static let ready = 3.0, showing = 3.0, ordinary = 7.0

    /// Shows each gesture in use (or just `only`), then ordinary moves, and learns how the user does them.
    func learnGestures(only: Gesture? = nil) {
        var seen = Set<Gesture>()
        let gestures = only.map { [$0] } ?? slots.filter(\.enabled).map(\.gesture).filter { $0 != .none && !$0.moves && seen.insert($0).inserted }
        let ordinary = only == nil || GestureMemory.shared.examples[.none] == nil
        if !running { previewOpen = true }
        video.async {
            self.lessons = gestures + (ordinary ? [.none] : [])
            self.lessonStep = 0
            self.lessonStart = nil
            self.learned = [:]
            self.retried = []
        }
    }

    /// Stops calibrating the décor or the gestures, and recording the autopilot. Gestures already shown are kept.
    /// The window shows it at once, even with the webcam off.
    func stopCalibrating() {
        video.async {
            self.pilot?.cancelRecording()
            self.publishPilot()
            if let plate = self.plate {
                plate.cancel()
                self.publishCalibration(plate)
            }
            guard !self.lessons.isEmpty else { return }
            self.saveLessons()
            self.publishedLesson = nil
            DispatchQueue.main.async { self.lesson = nil }
        }
    }

    /// One gesture, one effect: taking a gesture frees it from the effect that had it.
    func assign(_ gesture: Gesture, to slot: EffectSlot) {
        if gesture != .none {
            for other in slots where other !== slot && other.gesture == gesture { other.gesture = .none }
        }
        slot.gesture = gesture
        if gesture.isMine, GestureMemory.shared.examples[gesture] == nil { learnGestures(only: gesture) }
    }
    let installer = ExtensionInstaller()
    private let watcher = VirtualCamera()              // main thread: is a call watching?
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "VisioEffect.session")
    private var timer: Timer?
    private var running = false
    private var capturedID = ""                         // the webcam running
    private var installState = ExtensionInstaller.State.unknown
    private var lastWatched = -Double.infinity

    // video queue only
    private let video = DispatchQueue(label: "VisioEffect.video", qos: .userInteractive)
    private let sink = VirtualCamera()
    private let renderer = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                               .cacheIntermediates: false, .name: "VisioEffect"])
    private let tracker = Tracker()
    private let tracking = DispatchQueue(label: "VisioEffect.tracking", qos: .userInteractive)
    private var observation = Observation(mask: nil, coverage: 0, person: nil, hands: [], face: nil)
    private var trackingBusy = false
    private let canvas = Canvas(size: Engine.size)
    private var plate: Plate?
    private var plateCamera = ""
    private var pool: CVPixelBufferPool?
    private var previewPool: CVPixelBufferPool?
    private var start = CACurrentMediaTime(), previous = CACurrentMediaTime()
    private var debugOn = false, previewing = false
    private var published: (calibrating: Bool, capturing: Bool, progress: Int?) = (false, false, nil)
    private var publishedAge: Int? = -1
    private var publishedPilot: (left: Int?, ready: Bool) = (nil, false)
    private var lessons: [Gesture] = [], lessonStep = 0, lessonStart: Double?, retried = Set<Gesture>()
    private var learned: [Gesture: [[Float]]] = [:]
    private var publishedLesson: Lesson?
    private var publishedCard: Card?
    private var frameCount = 0
    private var previewLayer: AVSampleBufferDisplayLayer?

    /// Where the preview goes from now on (the UI makes a new one for each preview it shows).
    func showPreview(on layer: AVSampleBufferDisplayLayer) { video.async { self.previewLayer = layer } }

    override init() {
        super.init()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: video)
        pool = Engine.makePool(Engine.size)
        previewPool = Engine.makePool(Engine.size)
        readyOffAir()
        installer.onChange = { [weak self] state in
            self?.installState = state
            self?.tick()
            if case .ready = state {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.relaunchIfCameraUnseen() }
            }
        }
    }

    /// macOS never shows a running app a camera allowed after it started (first install, update): start afresh.
    /// Still unseen right after that: the new camera only runs once the Mac restarts.
    private func relaunchIfCameraUnseen() {
        guard !watcher.isInstalled else { return }
        let now = Date().timeIntervalSince1970
        if now - UserDefaults.standard.double(forKey: "cameraRelaunch") < 300 {
            installState = .needsRestart
            tick()
            return
        }
        UserDefaults.standard.set(now, forKey: "cameraRelaunch")
        Updater.relaunch()
    }

    func begin() {
        if #available(macOS 12.3, *) {   // a re-framing webcam would shift the image against the saved background
            AVCaptureDevice.centerStageControlMode = .app
            AVCaptureDevice.isCenterStageEnabled = false
        }
        installer.install()
        // asked once, up front: the webcam stays off, but a call must find it allowed when it starts
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async { self.tick() } }
        }
        refreshWebcams()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    func end() {
        timer?.invalidate()
        stopCapture()
        sessionQueue.sync {}
        video.sync { self.sink.stop() }
    }

    func calibrate() {
        if !running { previewOpen = true }   // first: the décor to calibrate is loaded when the webcam starts
        video.async { self.plate?.calibrate() }
    }

    // MARK: control (main thread)

    private func tick() {
        let watched = watcher.isWatched
        if watched { lastWatched = CACurrentMediaTime() }
        if watched, !usedInCall {
            usedInCall = true
            UserDefaults.standard.set(true, forKey: "usedInCall")
        }
        if Int(CACurrentMediaTime()) % 3 == 0 { refreshWebcams() }
        let cards = Card.encode(cards)
        if cards != givenCards, watcher.setCards(cards) { givenCards = cards }
        let want = previewOpen || CACurrentMediaTime() - lastWatched < 3   // a short grace: calls briefly reopen the camera
        if want, !running { startCapture() }
        if !want, running { stopCapture() }
        // the webcam was unplugged (an iPhone out of reach), or the chosen one is back: switch, even mid-call
        if running, !webcams.contains(where: { $0.uniqueID == capturedID }) { capturedID = "" }   // gone: take the next one, even itself plugged back
        if running, let id = webcam?.uniqueID, id != capturedID, id == webcamID || capturedID.isEmpty { restartCapture() }
        let previewing = previewOpen
        video.async { self.previewing = previewing }
        if running, AVCaptureDevice.reactionEffectGesturesEnabled != reactionsOn { reactionsOn = AVCaptureDevice.reactionEffectGesturesEnabled }

        switch installState {
        case .needsApproval: status = .needsExtension
        case .needsRestart: status = .needsRestart
        case .failed(let message) where !watcher.isInstalled: status = .extensionFailed(message)
        default:
            if webcams.isEmpty { status = .noWebcam }
            else if AVCaptureDevice.authorizationStatus(for: .video) == .denied { status = .webcamDenied }
            else if !watcher.isInstalled { status = .starting }
            else { status = watched ? .live : running ? .preview : .idle }
        }
    }

    private func refreshWebcams() {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                                     mediaType: .video, position: .unspecified).devices
            .filter { !["VisioEffect", "OBS Virtual Camera"].contains($0.localizedName) && $0.modelID != "VisioEffect" }
            .sorted { ($0.deviceType == .builtInWideAngleCamera ? 0 : 1) < ($1.deviceType == .builtInWideAngleCamera ? 0 : 1) }
        if found.map(\.uniqueID) != webcams.map(\.uniqueID) { webcams = found }
    }

    private var webcam: AVCaptureDevice? {
        webcams.first { $0.uniqueID == webcamID } ?? webcams.first   // the chosen one, else the built-in one
    }

    private func startCapture() {
        guard let device = webcam else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async { self.tick() } }
            return
        case .authorized: break
        default: return
        }
        running = true
        let id = device.uniqueID
        capturedID = id
        video.async {
            if self.plate == nil || self.plateCamera != id {
                self.plate = Plate(camera: id, size: Engine.size, renderer: self.renderer)
                self.plateCamera = id
            }
            _ = self.sink.start()
        }
        sessionQueue.async {
            self.configure(device)
            self.session.startRunning()
        }
    }

    private func stopCapture() {
        running = false
        sessionQueue.async { self.session.stopRunning() }
        video.async {
            self.sink.stop()
            self.previewLayer?.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        }
    }

    private func restartCapture() {
        stopCapture()
        startCapture()
    }

    private func configure(_ device: AVCaptureDevice) {
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) { session.addInput(input) }
        if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        session.commitConfiguration()
    }

    // MARK: frames (video queue)

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        autoreleasepool { process(pixelBuffer) }
    }

    private func process(_ pixelBuffer: CVPixelBuffer) {
        guard let plate, let out = Engine.buffer(from: pool) else { return }
        let size = Engine.size
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(now - previous, 0.1))
        previous = now
        var frame = CIImage(cvPixelBuffer: pixelBuffer, options: [.colorSpace: NSNull()])
        if frame.extent.size != size {
            frame = frame.transformed(by: CGAffineTransform(scaleX: size.width / frame.extent.width, y: size.height / frame.extent.height))
        }
        // Vision runs beside the video, and each frame uses its latest result (a frame old at most):
        // a slow detection never holds the image back
        if !trackingBusy {
            trackingBusy = true
            let time = now - start
            tracking.async {
                let found = self.tracker.track(pixelBuffer, size: size, time: time)
                self.video.async {
                    Motion.shared.add(found.hands, at: time)
                    self.observation = found
                    self.trackingBusy = false
                }
            }
        }
        let observation = self.observation
        plate.update(frame: frame, coverage: observation.coverage,
                     hole: observation.mask.map { FrameContext.hole($0, extent: frame.extent) }, handsSeen: !observation.hands.isEmpty)
        publishCalibration(plate)

        // an effect turned off ends what it was doing; with every vanish effect off, you are back in sight
        for slot in slots where slot.wasOn != slot.isOn {
            slot.wasOn.toggle()
            if !slot.wasOn { slot.effect.reset() }
        }
        if Vanish.away, !slots.contains(where: { $0.isOn && $0.effect is Vanish }) { Vanish.reappear() }

        canvas.clear()
        let ctx = FrameContext(frame: frame, observation: observation, plate: plate, canvas: canvas, t: now - start, dt: dt)
        if lessons.isEmpty { detectGestures(ctx) } else { learn(ctx) }
        var image = frame
        for slot in slots where slot.isOn && (!Vanish.away || slot.effect is Vanish) {   // once gone, nothing draws around you
            image = slot.effect.render(image, ctx)
        }
        // the camera turns (mirror, upside down) last, so what effects drew at the hands turns with the picture
        let turn = slots.filter(\.isOn).compactMap { $0.effect.turn(size) }.reduce(CGAffineTransform.identity) { $0.concatenating($1) }
        image = canvas.composite(over: image).transformed(by: turn)
        publishPilot()
        publishOffAir()
        let card = offAir.picture(at: ctx.t)
        renderer.render(card ?? image, to: out, bounds: CGRect(origin: .zero, size: size), colorSpace: nil)
        if frameCount % 30 == 0 { _ = sink.start() }   // the camera may have been approved since
        sink.send(out)

        if previewing, let layer = previewLayer, let shown = Engine.buffer(from: previewPool) {
            // mirrored, like the self-view of a call; an off-air screen is not, and gives way while you need to see yourself
            let view = debugOn || !lessons.isEmpty ? overlay(ctx).transformed(by: turn).composited(over: image) : image
            let mirrored = view.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -size.width, y: 0))
            let calibrating = !lessons.isEmpty || plate.calibrating || pilot?.recordingLeft != nil
            renderer.render(calibrating ? mirrored : card ?? mirrored, to: shown, bounds: CGRect(origin: .zero, size: size), colorSpace: nil)
            Engine.enqueue(shown, on: layer)
        }
        frameCount += 1
        if debugOn, frameCount % 6 == 0 { publishFingers(ctx) }
    }

    private func detectGestures(_ ctx: FrameContext) {
        for slot in slots where slot.isOn {
            let effect = slot.effect
            if !(effect is OffAir) {
                if offAir.shown != nil {   // only coming back works, and nothing waits for it to go off
                    slot.pendingTrigger = false
                    continue
                }
                if Vanish.away, !(effect is Vanish) { continue }   // gone: only coming back works
            }
            effect.charge = 0
            effect.chargePoint = nil
            if slot.pendingTrigger {
                slot.pendingTrigger = false
                fire(slot, ctx)
                continue
            }
            guard let point = slot.detector.detect(ctx) else {
                if ctx.t - slot.seen > 0.15 {   // tolerate a few frames of tracking dropout
                    slot.held = 0
                    slot.armed = true
                    effect.holding = false
                }
                continue
            }
            slot.seen = ctx.t
            effect.holding = true
            guard slot.armed, ctx.t - slot.last >= Engine.cooldown else { continue }
            if slot.detector.moves {
                fire(slot, ctx)
                continue
            }
            if slot.held == 0 { slot.held = ctx.t }
            effect.charge = min(1, CGFloat((ctx.t - slot.held) / Engine.hold))
            effect.chargePoint = point
            ctx.canvas.orb(point, radius: 10 + 40 * effect.charge, alpha: effect.charge)   // "keep it up…"
            if effect.charge >= 1 { fire(slot, ctx) }
        }
    }

    private func learn(_ ctx: FrameContext) {
        let gesture = lessons[lessonStep]
        let start = lessonStart ?? ctx.t
        lessonStart = start
        let elapsed = ctx.t - start, length = gesture == .none ? Engine.ordinary : Engine.showing
        if elapsed > Engine.ready, frameCount % 3 == 0 {
            var hands = ctx.hands.compactMap { hand in Gestures.palmCenter(hand).map { (hand, $0) } }
            if gesture != .none { hands = Array(hands.sorted { $0.1.y > $1.1.y }.prefix(gesture.isMine ? 2 : gesture.hands)) }   // the raised hand(s)
            if hands.count >= gesture.hands {
                learned[gesture, default: []] += hands.compactMap { Gestures.describe($0.0, ctx.face) }
            }
        }
        if elapsed >= Engine.ready + length {
            if learned[gesture, default: []].count < 5, !retried.contains(gesture) {   // hand not seen: once more
                retried.insert(gesture)
                lessons.append(gesture)
            }
            lessonStep += 1
            lessonStart = nil
            if lessonStep == lessons.count { saveLessons() }
        }
        let now = lessons.isEmpty ? nil : Lesson(gesture: gesture, step: min(lessonStep, lessons.count - 1) + 1, steps: lessons.count,
                                                 left: Int(max(0, Engine.ready - elapsed).rounded(.up)),
                                                 progress: (max(0, min(1, (elapsed - Engine.ready) / length)) * 10).rounded() / 10,
                                                 handSeen: ctx.hands.count >= gesture.hands)
        if now != publishedLesson {
            publishedLesson = now
            DispatchQueue.main.async { self.lesson = now }
        }
    }

    private func saveLessons() {
        // gestures not shown this time (their effect was off, or calibration was stopped) keep what was learned before
        GestureMemory.shared.save(GestureMemory.shared.examples.merging(learned.filter { $0.value.count >= 5 }) { $1 })
        lessons = []
        let learned = !GestureMemory.shared.isEmpty
        DispatchQueue.main.async { self.gesturesLearned = learned }
    }

    private func fire(_ slot: EffectSlot, _ ctx: FrameContext) {
        DispatchQueue.main.async { self.markFired() }
        slot.armed = false
        slot.held = 0
        slot.last = ctx.t
        slot.effect.trigger(ctx)
    }

    private func markFired() {
        guard !firedOnce else { return }
        firedOnce = true
        UserDefaults.standard.set(true, forKey: "firedOnce")
    }

    private func publishCalibration(_ plate: Plate) {
        let age = plate.behindAge.map { Int($0 / 60) }
        if age != publishedAge {
            publishedAge = age
            DispatchQueue.main.async { self.decorAge = age }
        }
        let now = (plate.calibrating, plate.capturing, plate.progress.map { Int($0 * 100) })
        guard now != published else { return }
        published = now
        let ready = plate.base != nil
        DispatchQueue.main.async {
            self.calibrating = now.0
            self.capturing = now.1
            self.decorProgress = now.2
            self.decorReady = ready
        }
    }

    private func publishPilot() {
        guard let pilot else { return }
        let now = (left: pilot.recordingLeft.map { Int($0.rounded(.up)) }, ready: pilot.isReady)
        guard now != publishedPilot else { return }
        publishedPilot = now
        DispatchQueue.main.async { (self.pilotLeft, self.pilotReady) = now }
    }

    private func publishOffAir() {
        let now = offAir.shown
        guard now != publishedCard else { return }
        publishedCard = now
        DispatchQueue.main.async { self.shownCard = now }
    }

    private func publishFingers(_ ctx: FrameContext) {
        var text = "Aucune main détectée"
        if let hand = ctx.hands.first, let r = Gestures.fingerRatios(hand) {
            text = "Doigts (index, majeur, annulaire, auriculaire) : " + r.map { String(format: "%.2f", $0) }.joined(separator: "  ")
            if let face = ctx.face, let palm = Gestures.palmLength(hand) {
                text += String(format: "  ·  taille de la main %.1f", palm / face.eyeDistance)
            } else {
                text += "  ·  visage non vu"
            }
            let seen = Gesture.allCases.filter { $0 != .none && $0.detect(ctx) != nil }
            if !seen.isEmpty { text += "\nGeste reconnu : " + seen.map(\.label).joined(separator: ", ") }
        }
        DispatchQueue.main.async { self.fingers = text }
    }

    private static let bones: [[VNHumanHandPoseObservation.JointName]] = [
        [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip],
        [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
        [.wrist, .middleMCP, .middlePIP, .middleDIP, .middleTip],
        [.wrist, .ringMCP, .ringPIP, .ringDIP, .ringTip],
        [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip],
        [.indexMCP, .middleMCP, .ringMCP, .littleMCP],
    ]

    /// The hands as VisioEffect sees them (and the forehead zone in debug mode), drawn on the preview only.
    private func overlay(_ ctx: FrameContext) -> CIImage {
        let canvas = Canvas(size: Engine.size)
        let color = lessons.isEmpty || lessonStart.map({ ctx.t - $0 < Engine.ready }) ?? true ? RGB(r: 1, g: 1, b: 1) : RGB(r: 0.3, g: 0.9, b: 0.45)
        for hand in ctx.hands {
            for bone in Engine.bones {
                let points = bone.compactMap { hand[$0] }
                canvas.line(points, width: 7, color: RGB(r: 0, g: 0, b: 0), alpha: 0.35)
                canvas.line(points, width: 4, color: color, alpha: 0.9)
            }
            for point in hand.joints.values {
                canvas.dot(point, radius: 7, color: RGB(r: 0, g: 0, b: 0), alpha: 0.35)
                canvas.dot(point, radius: 5, color: color, alpha: 1)
            }
        }
        if debugOn, let face = ctx.face {
            let zone = Gestures.forehead(face)
            canvas.ring(zone.center, radius: zone.radius, alpha: 1, thickness: 3, color: RGB(r: 0.2, g: 1, b: 0.4))
        }
        return canvas.composite(over: CIImage(color: .clear).cropped(to: ctx.frame.extent))
    }

    // MARK: buffers

    private static func makePool(_ size: CGSize) -> CVPixelBufferPool? {
        var pool: CVPixelBufferPool?
        let attributes: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                         kCVPixelBufferWidthKey as String: Int(size.width),
                                         kCVPixelBufferHeightKey as String: Int(size.height),
                                         kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
        return pool
    }

    private static func buffer(from pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        return buffer
    }

    private static func enqueue(_ buffer: CVPixelBuffer, on layer: AVSampleBufferDisplayLayer) {
        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        if layer.sampleBufferRenderer.status == .failed { layer.sampleBufferRenderer.flush() }
        layer.sampleBufferRenderer.enqueue(sample)
    }
}
