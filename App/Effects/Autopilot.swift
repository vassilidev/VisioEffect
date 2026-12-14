// Autopilot: record yourself listening before the call; during the call, that recording plays instead of you.
// It never cuts and never visibly loops: it plays on, and now and then turns back in time at a moment when you were
// still (nodding, blinking or scratching your nose look the same both ways), after a random while, so it wanders
// through the recording. Going in and out hides behind a short drop in quality, like any call on a weak connection.
import Accelerate
import CoreImage
import ImageIO
import UniformTypeIdentifiers

final class Autopilot: Effect {
    override var name: String { "Pilote automatique" }
    override var summary: String {
        "Avant l'appel, enregistre-toi 30 s en train d'écouter. Pendant l'appel, cet enregistrement tourne à ta place, sans boucle visible."
    }
    override var defaultGesture: Gesture { .headInHand }

    private struct Recording: Codable { var frames: [Data]; var thumbs: [[Float]] }

    private let file: URL
    private let length: Double
    private let encoder = DispatchQueue(label: "VisioEffect.autopilot")
    private let lock = NSLock()
    private var stored: Recording?

    // recording: video queue, then encoder queue
    private var wantsRecording = false
    private var recordStart: Double?
    private var lastT = 0.0
    private var encoded = Recording(frames: [], thumbs: [])

    // playback: video queue
    private let snapshots = Snapshots()
    private var playing = false, stopping = false
    private var position = 0.0, direction = 1.0
    private var turnAfter = 0.0, turnAt: Int?
    private var motion: [Float] = [], still: Float = 0
    private var entry: Double?, exit: Double?
    static let hiccup = 0.5   // seconds of low quality when going in or out

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VisioEffect/autopilot.plist"), length: Double = 30) {
        self.file = file
        self.length = length
        super.init()
        encoder.async { [self] in
            guard let data = try? Data(contentsOf: file), let saved = try? PropertyListDecoder().decode(Recording.self, from: data) else { return }
            lock.withLock { if stored == nil { stored = saved } }
        }
    }

    /// Seconds of recording left, while recording.
    var recordingLeft: Double? { wantsRecording ? length - (recordStart.map { lastT - $0 } ?? 0) : nil }
    var isReady: Bool { lock.withLock { stored != nil } }

    /// Starts recording on the next frame. Video queue.
    func record() {
        playing = false
        wantsRecording = true
        recordStart = nil
        encoder.async { self.encoded = Recording(frames: [], thumbs: []) }
    }

    /// Drops the recording in progress; the last one is kept. Video queue.
    func cancelRecording() {
        wantsRecording = false
        recordStart = nil
    }

    /// Waits until the last recording is encoded and saved.
    func flush() { encoder.sync {} }

    override func reset() {
        cancelRecording()
        playing = false
        stopping = false
        entry = nil
        exit = nil
    }

    override func trigger(_ ctx: FrameContext) {
        guard !wantsRecording else { return }
        if playing {
            stopping = true   // leaves once the hands are down
            return
        }
        guard let recording = lock.withLock({ stored }), recording.frames.count > 90 else { return }
        let thumbs = recording.thumbs
        motion = zip(thumbs, thumbs.dropFirst()).map { vDSP.meanMagnitude(vDSP.subtract($0, $1)) }
        still = motion.sorted()[motion.count / 4]
        let before = snapshots.before(ctx.t, by: 1.2) ?? ctx.frame   // you, before the hands came up
        position = Double(Autopilot.closest(to: Autopilot.thumbnail(before), in: thumbs))
        direction = Bool.random() ? 1 : -1
        turnAfter = ctx.t + .random(in: 4...10)
        turnAt = nil
        entry = ctx.t
        exit = nil
        stopping = false
        playing = true
    }

    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        lastT = ctx.t
        if wantsRecording {
            capture(ctx)
            return image
        }
        guard playing, let recording = lock.withLock({ stored }) else {
            snapshots.keep(image, at: ctx.t)
            return image
        }
        ctx.canvas.clear()   // no live effect shows over the recording
        if stopping, !holding, exit == nil { exit = ctx.t }

        advance(ctx)
        let out = Autopilot.frame(Int(position.rounded()), recording)
        if let entry {
            let u = (ctx.t - entry) / Autopilot.hiccup
            if u >= 1 { self.entry = nil } else { return Autopilot.lowQuality(u < 0.5 ? image : out, u) }
        }
        if let exit {
            let u = (ctx.t - exit) / Autopilot.hiccup
            if u >= 1 {
                playing = false
                self.exit = nil
                return image
            }
            return Autopilot.lowQuality(u < 0.5 ? out : image, u)
        }
        return out
    }

    /// Plays on, turning back in time only at still moments.
    private func advance(_ ctx: FrameContext) {
        let last = motion.count   // index of the last frame
        position = min(Double(last), max(0, position + direction * Double(ctx.dt) * 30))
        let i = Int(position.rounded())
        func stillness(_ i: Int) -> Float { (motion[max(0, i - 1)] + motion[min(last - 1, i)]) / 2 }
        // near the end of the recording: turn at the stillest moment left
        let ahead = direction > 0 ? Array(i...last) : Array((0...i).reversed())
        if turnAt == nil, ahead.count <= 60 { turnAt = ahead.min { stillness($0) < stillness($1) } }
        let reached = turnAt.map { direction > 0 ? i >= $0 : i <= $0 } ?? false
        if reached || (ctx.t > turnAfter && stillness(i) <= still) {
            direction = -direction
            turnAt = nil
            turnAfter = ctx.t + .random(in: 4...12)
        }
    }

    private func capture(_ ctx: FrameContext) {
        let start = recordStart ?? ctx.t
        recordStart = start
        guard ctx.t - start < length else {
            wantsRecording = false
            encoder.async { [self] in
                let recording = encoded
                lock.withLock { stored = recording }
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                let plist = PropertyListEncoder()
                plist.outputFormat = .binary
                try? plist.encode(recording).write(to: file)
            }
            return
        }
        guard let still = Effect.renderer.createCGImage(ctx.frame, from: ctx.frame.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        else { return }
        let thumb = Autopilot.thumbnail(ctx.frame)
        encoder.async { [self] in
            guard let jpeg = Autopilot.jpeg(still) else { return }
            encoded.frames.append(jpeg)
            encoded.thumbs.append(thumb)
        }
    }

    // MARK: frames

    private static func frame(_ i: Int, _ recording: Recording) -> CIImage {
        CIImage(data: recording.frames[max(0, min(i, recording.frames.count - 1))], options: [.colorSpace: NSNull()]) ?? CIImage.empty()
    }

    /// The blocky blur of a call whose connection drops for a moment; u goes 0 → 1, worst in the middle.
    private static func lowQuality(_ image: CIImage, _ u: Double) -> CIImage {
        let k = CGFloat(sin(.pi * min(1, max(0, u))))
        guard k > 0.02 else { return image }
        return image.clampedToExtent()
            .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: 1 + 30 * k, kCIInputCenterKey: CIVector(x: 0, y: 0)])
            .applyingGaussianBlur(sigma: 2 * k)
            .cropped(to: image.extent)
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The frame as 32×18 grey levels, to compare moments.
    private static func thumbnail(_ image: CIImage) -> [Float] {
        let w = 32, h = 18
        let small = image.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: CGFloat(h) / image.extent.height,
            kCIInputAspectRatioKey: (CGFloat(w) / image.extent.width) / (CGFloat(h) / image.extent.height)])
        var px = [Float](repeating: 0, count: w * h * 4)
        Effect.renderer.render(small, toBitmap: &px, rowBytes: w * 16, bounds: CGRect(x: small.extent.minX, y: small.extent.minY, width: CGFloat(w), height: CGFloat(h)),
                               format: .RGBAf, colorSpace: nil)
        return stride(from: 0, to: px.count, by: 4).map { i -> Float in 0.3 * px[i] + 0.59 * px[i + 1] + 0.11 * px[i + 2] }
    }

    /// A frame that looks like `thumb`, among the best few so it is not always the same one.
    private static func closest(to thumb: [Float], in thumbs: [[Float]]) -> Int {
        let scored = thumbs.indices.map { (vDSP.distanceSquared(thumb, thumbs[$0]), $0) }.sorted { $0.0 < $1.0 }
        return scored.prefix(5).randomElement()?.1 ?? 0
    }
}
