// The background without the person, used to make them vanish.
// Shot once while nobody is in frame (saved per webcam), then kept in step with the live image:
// it follows small camera moves (a laptop lid) and the light, zone by zone.
import Accelerate
import CoreImage
import Vision

final class Plate {
    static let settle = 30, average = 15    // calibration: empty frames to wait (auto-exposure), then frames averaged
    private static let cells = (w: 48, h: 27)

    let size: CGSize
    private let url: URL
    private let renderer: CIContext
    private(set) var base: CIImage?
    private(set) var calibrating: Bool
    private(set) var capturing = false
    private var count = 0
    private var sum: [Float] = []
    private var scratch: CVPixelBuffer?
    private var shift = CGPoint.zero
    private var gain: [SIMD3<Float>]?
    private var gainImage: CIImage?
    private var frames = 0

    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VisioEffect")

    init(camera: String, size: CGSize, renderer: CIContext) {
        self.size = size
        self.renderer = renderer
        let folder = Plate.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = camera.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
        url = folder.appendingPathComponent("decor-\(safe).bgra")
        if let data = try? Data(contentsOf: url), data.count == Int(size.width * size.height) * 4 {
            base = CIImage(bitmapData: data, bytesPerRow: Int(size.width) * 4, size: size, format: .BGRA8, colorSpace: nil)
        }
        calibrating = base == nil
    }

    func calibrate() {
        calibrating = true
        count = 0
        capturing = false
    }

    /// The background aligned to the current view, with the current light.
    var current: CIImage? {
        guard let base else { return nil }
        var image = base
        if shift != .zero {
            image = image.clampedToExtent().transformed(by: CGAffineTransform(translationX: shift.x, y: shift.y)).cropped(to: base.extent)
        }
        if let gainImage {
            image = gainImage.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: image])
        }
        return image
    }

    /// Call once per frame. `hole` is the person, dilated (grey mask).
    func update(frame: CIImage, coverage: Double, hole: CIImage?) {
        frames += 1
        if calibrating {
            capture(frame, nobody: coverage < 0.005)
        } else if base != nil, coverage < 0.7 {
            if frames % 15 == 0 { align(frame, hole: hole) }
            if frames % 3 == 0 { matchLight(frame, hole: hole) }
        }
    }

    // MARK: calibration

    private func capture(_ frame: CIImage, nobody: Bool) {
        guard nobody, brightness(frame) > 0.04 else {   // webcams start with black frames
            count = 0
            capturing = false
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
        let data = Data(averaged)
        try? data.write(to: url)
        base = CIImage(bitmapData: data, bytesPerRow: Int(size.width) * 4, size: size, format: .BGRA8, colorSpace: nil)
        shift = .zero
        gain = nil
        gainImage = nil
        calibrating = false
        capturing = false
        sum = []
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
        shift = CGPoint(x: shift.x + (found.x - shift.x) * 0.6, y: shift.y + (found.y - shift.y) * 0.6)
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
        var pixels = [Float](repeating: 1, count: w * h * 4)
        for row in 0..<h {
            for col in 0..<w {
                let g = fresh[row * w + col], p = (row * w + col) * 4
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
