// The background without the person, used to make them vanish.
// Shot once while nobody is in frame (saved per webcam), then kept up to date all the time:
// every part of the room the person does not cover is refreshed from the live image, the part behind them
// follows small camera moves (a laptop lid) and the light, zone by zone, and the whole room is shot again
// each time they leave the frame. Someone who cannot leave the frame (laptop on the knees) leans one way, then the
// other: the room is pieced together from what they uncover.
import Accelerate
import CoreImage
import Vision

final class Plate {
    static let settle = 30, average = 15    // calibration: empty frames to wait (auto-exposure), then frames averaged
    static let rate: CGFloat = 0.25          // share of the live image learnt per frame where nobody stands
    private static let cells = (w: 48, h: 27)

    let size: CGSize
    private let url: URL
    private let renderer: CIContext
    private(set) var base: CIImage?          // the last full shot: reference for the camera position and the light
    private(set) var calibrating: Bool
    private(set) var capturing = false
    /// Seconds since the part of the room behind the person was last seen; nil while nobody hides any of it.
    private(set) var behindAge: Double?
    private var room: CIImage?               // the room as last seen, in live image coordinates
    private var person: CIImage?             // where the person is or was a moment ago, quarter size
    private var buffers: [CVPixelBuffer] = [], smallBuffers: [CVPixelBuffer] = [], flip = 0
    private var applied = CGPoint.zero       // camera move already applied to `room`
    private var seenAt: [Double] = []
    private var seenGain: [SIMD3<Float>] = []
    private var empty = 0
    private var count = 0
    private var sum: [Float] = []
    private var scratch: CVPixelBuffer?
    private var shift = CGPoint.zero
    private var gain: [SIMD3<Float>]?
    private var gainImage: CIImage?
    private var frames = 0
    /// Share of the room seen so far while it is pieced together around the person; nil otherwise.
    private(set) var progress: Double?
    private var gathered: CIImage?, seen: CIImage?
    private var gatherBuffers: [CVPixelBuffer] = [], seenBuffers: [CVPixelBuffer] = []
    private var best = (share: 0.0, frame: 0)

    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VisioEffect")

    init(camera: String, size: CGSize, renderer: CIContext) {
        self.size = size
        self.renderer = renderer
        let folder = Plate.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = camera.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
        url = folder.appendingPathComponent("decor-\(safe).bgra")
        var shot = Date().timeIntervalSince1970
        if let data = try? Data(contentsOf: url), data.count == Int(size.width * size.height) * 4 {
            base = CIImage(bitmapData: data, bytesPerRow: Int(size.width) * 4, size: size, format: .BGRA8, colorSpace: nil)
            shot = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? shot
        }
        calibrating = base == nil
        seenAt = [Double](repeating: shot, count: Plate.cells.w * Plate.cells.h)
        seenGain = [SIMD3<Float>](repeating: SIMD3(repeating: 1), count: Plate.cells.w * Plate.cells.h)
        buffers = (0..<2).compactMap { _ in Plate.buffer(Int(size.width), Int(size.height)) }
        smallBuffers = (0..<2).compactMap { _ in Plate.buffer(Int(size.width) / 4, Int(size.height) / 4) }
    }

    func calibrate() {
        calibrating = true
        count = 0
        capturing = false
        stopGathering()
    }

    /// Stops waiting for an empty frame; without a décor yet, it is still shot the next time nobody is in frame.
    func cancel() {
        calibrating = false
        count = 0
        capturing = false
        stopGathering()
    }

    /// The room as it looks now, with the current light, the part behind the person included.
    var current: CIImage? {
        guard let image = room ?? base else { return nil }
        guard let gainImage else { return image }
        return gainImage.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: image])
    }

    /// Call once per frame. `hole` is the person, dilated (grey mask); `handsSeen` keeps an arm alone in frame out of the room.
    func update(frame: CIImage, coverage: Double, hole: CIImage?, handsSeen: Bool = false) {
        frames += 1
        let nobody = coverage < 0.005 && !handsSeen
        if calibrating || base == nil {
            capture(frame, nobody: nobody, hole: hole)
        } else if base != nil, coverage < 0.7 {
            if frames % 6 == 1 { align(frame, hole: hole) }   // never on matchLight's frames: one CPU read per frame at most
            if frames % 3 == 0 { matchLight(frame, hole: hole) }
            learn(frame, hole: hole)
            empty = nobody ? empty + 1 : 0
            if empty == Plate.settle + Plate.average, let room { rebase(room) }   // the room is empty: shoot it again
        }
    }

    // MARK: learning the room continuously

    /// Blends the live image into the room wherever nobody stands, nor stood a third of a second ago:
    /// a frame where the segmentation misses the person cannot print them into the room.
    private func learn(_ frame: CIImage, hole: CIImage?) {
        guard buffers.count == 2, smallBuffers.count == 2 else { return }
        let extent = CGRect(origin: .zero, size: size)
        flip = 1 - flip
        var near = (hole ?? CIImage(color: .black).cropped(to: extent)).transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25))
        if let person {   // fades out over ten frames
            let fading = person.applyingFilter("CIColorMatrix", parameters: ["inputBiasVector": CIVector(x: -0.1, y: -0.1, z: -0.1, w: 0)])
            near = near.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: fading])
        }
        person = draw(near, into: smallBuffers[flip])
        // the camera moved: move what was learnt behind the person with it, by whole pixels so it stays sharp
        var old = room ?? base!
        let move = CGPoint(x: shift.x.rounded() - applied.x, y: shift.y.rounded() - applied.y)
        if move != .zero {
            old = old.clampedToExtent().transformed(by: CGAffineTransform(translationX: move.x, y: move.y)).cropped(to: extent)
            applied = CGPoint(x: applied.x + move.x, y: applied.y + move.y)
        }
        let r = Plate.rate
        let weight = person!.transformed(by: CGAffineTransform(scaleX: 4, y: 4)).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: -r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: -r, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: -r, w: 0), "inputBiasVector": CIVector(x: r, y: r, z: r, w: 0)])
        room = draw(frame.blended(over: old, mask: weight).cropped(to: extent), into: buffers[flip])
    }

    /// Nobody in frame for a while: what was learnt becomes the new reference, and is kept for next time.
    private func rebase(_ image: CIImage) {
        guard let bytes = render(image) else { return }
        setBase(Data(bytes))
    }

    private func setBase(_ data: Data) {
        try? data.write(to: url)
        base = CIImage(bitmapData: data, bytesPerRow: Int(size.width) * 4, size: size, format: .BGRA8, colorSpace: nil)
        room = nil
        shift = .zero
        applied = .zero
        gain = nil
        gainImage = nil
        behindAge = nil
        seenAt = seenAt.map { _ in Date().timeIntervalSince1970 }
        seenGain = seenGain.map { _ in SIMD3(repeating: 1) }
    }

    private func draw(_ image: CIImage, into buffer: CVPixelBuffer) -> CIImage {
        renderer.render(image, to: buffer, bounds: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)),
                        colorSpace: nil)
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
    }

    private static func buffer(_ width: Int, _ height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        return buffer
    }

    // MARK: calibration

    private func capture(_ frame: CIImage, nobody: Bool, hole: CIImage?) {
        guard brightness(frame) > 0.04 else {   // webcams start with black frames
            count = 0
            capturing = false
            return
        }
        guard nobody else {
            count = 0
            capturing = false
            if calibrating, let hole { gather(frame, hole: hole) }
            return
        }
        count += 1
        capturing = true
        guard count > Plate.settle else { return }
        guard let bytes = render(frame) else { return }
        if count == Plate.settle + 1 { sum = [Float](repeating: 0, count: bytes.count) }
        var floats = [Float](repeating: 0, count: bytes.count)
        vDSP.convertElements(of: bytes, to: &floats)
        vDSP.add(sum, floats, result: &sum)
        guard count == Plate.settle + Plate.average else { return }
        vDSP.divide(sum, Float(Plate.average), result: &sum)
        var averaged = [UInt8](repeating: 0, count: sum.count)
        vDSP.convertElements(of: sum, to: &averaged, rounding: .towardNearestInteger)
        setBase(Data(averaged))
        calibrating = false
        capturing = false
        sum = []
        stopGathering()
    }

    /// Someone in frame: keeps every part of the room they leave uncovered, until nearly all of it has been seen,
    /// or they stop uncovering more.
    private func gather(_ frame: CIImage, hole: CIImage) {
        let extent = CGRect(origin: .zero, size: size)
        if gatherBuffers.isEmpty {
            gatherBuffers = (0..<2).compactMap { _ in Plate.buffer(Int(size.width), Int(size.height)) }
            seenBuffers = (0..<2).compactMap { _ in Plate.buffer(Int(size.width) / 4, Int(size.height) / 4) }
        }
        guard gatherBuffers.count == 2, seenBuffers.count == 2 else { return }
        flip = 1 - flip
        let clear = hole.inverted()
        gathered = draw(frame.blended(over: gathered ?? CIImage(color: .black).cropped(to: extent), mask: clear).cropped(to: extent),
                        into: gatherBuffers[flip])
        let small = clear.transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25))
        seen = draw(seen.map { small.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? small,
                    into: seenBuffers[flip])
        guard frames % 5 == 0, let seen else { return }
        let share = Double(brightness(seen))
        progress = share
        if share > best.share + 0.01 { best = (share, frames) }
        if share > 0.985 || (share > 0.8 && frames - best.frame > 90) { finishGathering() }
    }

    /// The room as pieced together; what was never uncovered is filled in from around it.
    private func finishGathering() {
        guard let gathered, let seen else { return }
        let extent = CGRect(origin: .zero, size: size)
        let mask = seen.samplingLinear().transformed(by: CGAffineTransform(scaleX: 4, y: 4)).cropped(to: extent)
        // normalised blur: the colours seen, spread over what was not
        let known = gathered.blended(over: CIImage(color: .clear).cropped(to: extent), mask: mask)
        let filled = known.clampedToExtent().applyingGaussianBlur(sigma: 80).unpremultiplyingAlpha().settingAlphaOne(in: extent)
        guard let bytes = render(gathered.blended(over: filled, mask: mask).cropped(to: extent)) else { return }
        setBase(Data(bytes))
        calibrating = false
        stopGathering()
    }

    private func stopGathering() {
        gathered = nil
        seen = nil
        progress = nil
        best = (0, 0)
        gatherBuffers = []
        seenBuffers = []
    }

    private func brightness(_ frame: CIImage) -> Float {
        var pixel = [Float](repeating: 0, count: 4)
        let average = frame.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: frame.extent)])
        renderer.render(average, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return (pixel[0] + pixel[1] + pixel[2]) / 3
    }

    /// The frame as tightly packed BGRA bytes.
    private func render(_ frame: CIImage) -> [UInt8]? {
        let w = Int(size.width), h = Int(size.height)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        renderer.render(frame, toBitmap: &bytes, rowBytes: w * 4, bounds: CGRect(origin: .zero, size: size), format: .BGRA8, colorSpace: nil)
        return bytes
    }

    // MARK: following the camera and the light

    /// Registers the background onto the frame at quarter size; the person is painted flat grey in both.
    private func align(_ frame: CIImage, hole: CIImage?) {
        guard let base else { return }
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: base.extent)
        let quarter = CGAffineTransform(scaleX: 0.25, y: 0.25)
        var target = base, reference = frame
        if let hole {
            target = grey.blended(over: base, mask: hole)
            reference = grey.blended(over: frame, mask: hole)
        }
        let request = VNTranslationalImageRegistrationRequest(targetedCIImage: target.transformed(by: quarter), options: [:])
        guard (try? VNImageRequestHandler(ciImage: reference.transformed(by: quarter), options: [:]).perform([request])) != nil,
              let t = request.results?.first?.alignmentTransform else { return }
        let found = CGPoint(x: t.tx * 4, y: t.ty * 4)
        guard abs(found.x) < size.width * 0.15, abs(found.y) < size.height * 0.15 else { return }
        // ease toward the new position: registration jitters by a pixel or so
        shift = CGPoint(x: shift.x + (found.x - shift.x) * 0.5, y: shift.y + (found.y - shift.y) * 0.5)
    }

    /// Per-zone colour gain between the live background and the plate, spread under the person and smoothed in time.
    private func matchLight(_ frame: CIImage, hole: CIImage?) {
        guard let base else { return }
        let (w, h) = Plate.cells
        let aligned = shift == .zero ? base : base.clampedToExtent().transformed(by: CGAffineTransform(translationX: shift.x, y: shift.y)).cropped(to: base.extent)
        let live = cells(frame), plate = cells(aligned)
        let free = hole.map(cells) ?? [SIMD4<Float>](repeating: .zero, count: w * h)
        var weight = [Float](repeating: 0, count: w * h)
        var ratio = [SIMD3<Float>](repeating: .zero, count: w * h)
        var global = SIMD3<Float>(repeating: 0), globalCount: Float = 0
        for i in 0..<(w * h) where free[i].x < 0.02 {
            let r = (SIMD3(live[i].x, live[i].y, live[i].z) + 0.02) / (SIMD3(plate[i].x, plate[i].y, plate[i].z) + 0.02)
            ratio[i] = r
            weight[i] = 1
            global += r
            globalCount += 1
        }
        guard globalCount > Float(w * h) * 0.1 else { return }   // keep the last gain rather than jump
        global /= globalCount
        let spreadRatio = spread(ratio, w: w, h: h, weight: weight), spreadWeight = spread(weight.map { SIMD3(repeating: $0) }, w: w, h: h, weight: nil)
        var fresh = [SIMD3<Float>](repeating: .zero, count: w * h)
        for i in 0..<(w * h) {
            let known = spreadWeight[i].x
            let local = known > 1e-3 ? spreadRatio[i] / known : global
            let mixed = known > 0.2 ? local : (local * known + global * (0.2 - known)) / 0.2
            fresh[i] = simd_clamp(mixed, SIMD3(repeating: 0.6), SIMD3(repeating: 1.6))
        }
        if let old = gain {
            fresh = zip(old, fresh).map { $0 + ($1 - $0) * 0.35 }
        }
        gain = fresh
        // the room is up to date where it is seen; behind the person, it only needs the light change since it was last seen there
        let now = Date().timeIntervalSince1970
        var oldest: Double?
        for i in 0..<(w * h) {
            if free[i].x < 0.02 {
                seenGain[i] = fresh[i]
                seenAt[i] = now
            } else if free[i].x > 0.5 {
                oldest = max(oldest ?? 0, now - seenAt[i])
            }
        }
        behindAge = oldest
        var pixels = [Float](repeating: 1, count: w * h * 4)
        for row in 0..<h {
            for col in 0..<w {
                let g = simd_clamp(fresh[row * w + col] / seenGain[row * w + col], SIMD3(repeating: 0.6), SIMD3(repeating: 1.6))
                let p = (row * w + col) * 4
                (pixels[p], pixels[p + 1], pixels[p + 2]) = (g.x, g.y, g.z)
            }
        }
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        gainImage = CIImage(bitmapData: data, bytesPerRow: w * 16, size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: nil)
            .samplingLinear()
            .transformed(by: CGAffineTransform(scaleX: size.width / CGFloat(w), y: size.height / CGFloat(h)))
            .clampedToExtent().cropped(to: CGRect(origin: .zero, size: size))
    }

    /// The image averaged down to the cell grid, top row first.
    private func cells(_ image: CIImage) -> [SIMD4<Float>] {
        let (w, h) = Plate.cells
        let small = image.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: CGFloat(h) / size.height,
                                                                     kCIInputAspectRatioKey: (CGFloat(w) / size.width) / (CGFloat(h) / size.height)])
        var out = [SIMD4<Float>](repeating: .zero, count: w * h)
        out.withUnsafeMutableBytes { raw in
            renderer.render(small, toBitmap: raw.baseAddress!, rowBytes: w * 16, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: nil)
        }
        return out
    }

    /// Normalised box blur, three passes: fills the cells hidden by the person from their neighbours.
    private func spread(_ values: [SIMD3<Float>], w: Int, h: Int, weight: [Float]?) -> [SIMD3<Float>] {
        var v = weight.map { zip(values, $0).map { $0 * $1 } } ?? values
        let r = 4
        for _ in 0..<3 {
            var horizontal = v
            for row in 0..<h {
                for col in 0..<w {
                    var s = SIMD3<Float>(repeating: 0)
                    for k in max(0, col - r)...min(w - 1, col + r) { s += v[row * w + k] }
                    horizontal[row * w + col] = s / Float(2 * r + 1)
                }
            }
            for row in 0..<h {
                for col in 0..<w {
                    var s = SIMD3<Float>(repeating: 0)
                    for k in max(0, row - r)...min(h - 1, row + r) { s += horizontal[k * w + col] }
                    v[row * w + col] = s / Float(2 * r + 1)
                }
            }
        }
        return v
    }
}
