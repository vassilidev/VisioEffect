// Drawing toolbox for effects.
// The Canvas has two half-resolution layers, both composited once per frame:
// light (orb, ring, beam, bolt: added and bloomed) and paint (dot, puff, text: drawn over the image).
// Coordinates are output pixels, origin bottom-left.
import CoreGraphics
import CoreImage
import CoreText

struct RGB {
    let r: CGFloat, g: CGFloat, b: CGFloat
    static let aura = RGB(r: 0.43, g: 0.78, b: 1.0)
    static let spark = RGB(r: 0.84, g: 0.94, b: 1.0)
    static let gold = RGB(r: 1.0, g: 0.78, b: 0.25)
}

final class Canvas {
    let size: CGSize
    private let context: CGContext
    private let paintContext: CGContext
    private var glow: CIImage?
    private var drawn = false, painted = false

    init(size: CGSize) {
        self.size = size
        func layer() -> CGContext {
            let c = CGContext(data: nil, width: Int(size.width / 2), height: Int(size.height / 2), bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.scaleBy(x: 0.5, y: 0.5)
            c.setShouldAntialias(true)
            return c
        }
        context = layer()
        context.setBlendMode(.plusLighter)
        paintContext = layer()
    }

    func clear() {
        if drawn { context.clear(CGRect(origin: .zero, size: size)) }
        if painted { paintContext.clear(CGRect(origin: .zero, size: size)) }
        glow = nil
        drawn = false
        painted = false
    }

    /// Adds a Core Image layer of light (e.g. an aura shaped like the person).
    func add(_ light: CIImage) {
        glow = glow.map { light.adding($0) } ?? light
    }

    func orb(_ center: CGPoint, radius: CGFloat, alpha: CGFloat, color: RGB = .spark) {
        fill(color, alpha) { $0.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)) }
    }

    func ring(_ center: CGPoint, radius: CGFloat, alpha: CGFloat, thickness: CGFloat, color: RGB = .aura) {
        guard radius > 0, alpha > 0 else { return }
        fill(color, alpha) {
            $0.setStrokeColor(red: color.r * alpha, green: color.g * alpha, blue: color.b * alpha, alpha: alpha)
            $0.setLineWidth(max(1, thickness))
            $0.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        }
    }

    /// Vertical spindle of light from `bottom` to `top`.
    func beam(x: CGFloat, top: CGFloat, bottom: CGFloat, alpha: CGFloat) {
        guard alpha > 0 else { return }
        let mid = (top + bottom) / 2, half = abs(top - bottom) * 0.75 / 2
        let outer = 3 + 20 * alpha, inner = 1 + 6 * alpha
        fill(.aura, 0.8 * alpha) { $0.fillEllipse(in: CGRect(x: x - outer, y: mid - half, width: 2 * outer, height: 2 * half)) }
        fill(.spark, alpha) { $0.fillEllipse(in: CGRect(x: x - inner, y: mid - half * 0.8, width: 2 * inner, height: 1.6 * half)) }
    }

    /// Zigzag of light through `points`.
    func bolt(_ points: [CGPoint], alpha: CGFloat, width: CGFloat = 3) {
        guard points.count > 1, alpha > 0 else { return }
        for (color, w, a) in [(RGB.aura, width * 3, alpha * 0.5), (RGB.spark, width, alpha)] {
            fill(color, a) {
                $0.setStrokeColor(red: color.r * a, green: color.g * a, blue: color.b * a, alpha: a)
                $0.setLineWidth(w)
                $0.setLineJoin(.round)
                $0.addLines(between: points)
                $0.strokePath()
            }
        }
    }

    // MARK: paint

    func dot(_ center: CGPoint, radius: CGFloat, color: RGB, alpha: CGFloat) {
        let a = min(max(alpha, 0), 1)
        guard a > 0 else { return }
        paintContext.setFillColor(red: color.r, green: color.g, blue: color.b, alpha: a)
        paintContext.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        painted = true
    }

    /// A plain line through the points.
    func line(_ points: [CGPoint], width: CGFloat, color: RGB, alpha: CGFloat) {
        guard points.count > 1 else { return }
        paintContext.setStrokeColor(red: color.r, green: color.g, blue: color.b, alpha: alpha)
        paintContext.setLineWidth(width)
        paintContext.setLineCap(.round)
        paintContext.setLineJoin(.round)
        paintContext.addLines(between: points)
        paintContext.strokePath()
        painted = true
    }

    /// A soft round cloud.
    func puff(_ center: CGPoint, radius: CGFloat, alpha: CGFloat, gray: CGFloat) {
        let a = min(max(alpha, 0), 1)
        guard radius > 0, a > 0.01,
              let gradient = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(),
                                        colorComponents: [gray, gray, gray, a, gray, gray, gray, a * 0.75, gray, gray, gray, 0],
                                        locations: [0, 0.55, 1], count: 3) else { return }
        paintContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        painted = true
    }

    /// Comic-style text centred on `center`.
    func text(_ string: String, at center: CGPoint, size: CGFloat, angle: CGFloat = 0, alpha: CGFloat) {
        guard alpha > 0.01 else { return }
        let font = CTFontCreateWithName("ChalkboardSE-Bold" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 0.88, blue: 0.2, alpha: 1),
            NSAttributedString.Key(kCTStrokeColorAttributeName as String): CGColor(red: 0.1, green: 0.05, blue: 0.3, alpha: 1),
            NSAttributedString.Key(kCTStrokeWidthAttributeName as String): -6,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        let bounds = CTLineGetBoundsWithOptions(line, [])
        paintContext.saveGState()
        paintContext.setAlpha(min(alpha, 1))
        paintContext.translateBy(x: center.x, y: center.y)
        paintContext.rotate(by: angle)
        paintContext.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, paintContext)
        paintContext.restoreGState()
        painted = true
    }

    private func fill(_ color: RGB, _ alpha: CGFloat, _ draw: (CGContext) -> Void) {
        let a = min(max(alpha, 0), 1)
        guard a > 0 else { return }
        context.setFillColor(red: color.r * a, green: color.g * a, blue: color.b * a, alpha: a)
        draw(context)
        drawn = true
    }

    /// Image + paint + light + bloom.
    func composite(over image: CIImage) -> CIImage {
        var image = image
        if painted, let cg = paintContext.makeImage() {
            image = CIImage(cgImage: cg, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(scaleX: 2, y: 2))
                .composited(over: image).cropped(to: image.extent)
        }
        var light = glow
        if drawn, let cg = context.makeImage() {
            let layer = CIImage(cgImage: cg, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(scaleX: 2, y: 2))
            light = light.map { layer.adding($0) } ?? layer
        }
        guard let light else { return image }
        let extent = image.extent
        let bloom = light.blurred(20).multiplied(1.6)
        return light.adding(bloom).cropped(to: extent).adding(image).cropped(to: extent)
    }
}

/// Sparks (light) or grains (paint, each with its own colour): spawned in bursts, they move, slow down, age and fade.
final class Particles {
    private struct Spark { var x, y, vx, vy, gravity, life, maxLife, radius: CGFloat; var drag: Bool; var color: RGB? }
    private var sparks: [Spark] = []
    private let paint: Bool

    init(paint: Bool = false) { self.paint = paint }

    var isEmpty: Bool { sparks.isEmpty }

    func spawn(x: CGFloat, y: CGFloat, vx: CGFloat, vy: CGFloat, life: CGFloat, gravity: CGFloat = 0, radius: CGFloat = 2,
               drag: Bool = true, color: RGB? = nil) {
        sparks.append(Spark(x: x, y: y, vx: vx, vy: vy, gravity: gravity, life: life, maxLife: life, radius: radius, drag: drag, color: color))
    }

    func draw(_ canvas: Canvas, dt: CGFloat, color: RGB = .spark) {
        let damping = pow(0.98, dt * 30)
        sparks = sparks.compactMap { s in
            var s = s
            s.life -= dt
            guard s.life > 0 else { return nil }
            s.x += s.vx * dt
            s.y += s.vy * dt
            s.vy += s.gravity * dt
            if s.drag {
                s.vx *= damping
                s.vy *= damping
            }
            let alpha = min(1, s.life / s.maxLife * 3)
            if paint {
                canvas.dot(CGPoint(x: s.x, y: s.y), radius: s.radius, color: s.color ?? color, alpha: alpha)
            } else {
                canvas.orb(CGPoint(x: s.x, y: s.y), radius: s.radius, alpha: alpha, color: s.color ?? color)
            }
            return s
        }
    }
}

/// Smoke: soft clouds that drift, swell and fade.
final class Puffs {
    private struct Puff { var x, y, vx, vy, radius, grow, age, life, gray, alpha: CGFloat }
    private var puffs: [Puff] = []

    var isEmpty: Bool { puffs.isEmpty }

    func spawn(x: CGFloat, y: CGFloat, vx: CGFloat, vy: CGFloat, radius: CGFloat, grow: CGFloat, life: CGFloat,
               gray: CGFloat = 0.9, alpha: CGFloat = 0.95) {
        puffs.append(Puff(x: x, y: y, vx: vx, vy: vy, radius: radius, grow: grow, age: 0, life: life, gray: gray, alpha: alpha))
    }

    func draw(_ canvas: Canvas, dt: CGFloat) {
        let damping = pow(0.96, dt * 30)
        puffs = puffs.compactMap { p in
            var p = p
            p.age += dt
            guard p.age < p.life else { return nil }
            p.x += p.vx * dt
            p.y += p.vy * dt
            p.vx *= damping
            p.vy *= damping
            p.radius += p.grow * dt
            let fadeIn = min(1, p.age / 0.08), fadeOut = 1 - smooth(min(1, max(0, (p.age - p.life * 0.35) / (p.life * 0.65))))
            canvas.puff(CGPoint(x: p.x, y: p.y), radius: p.radius, alpha: p.alpha * fadeIn * fadeOut, gray: p.gray)
            return p
        }
    }
}

// MARK: Core Image shortcuts (the pipeline works on raw camera values: no colour management)

extension CIImage {
    /// self where mask is 1, background where it is 0.
    func blended(over background: CIImage, mask: CIImage) -> CIImage {
        applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask])
    }

    func adding(_ other: CIImage) -> CIImage {
        applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: other])
    }

    /// Multiplies colour (and alpha) by k.
    func multiplied(_ k: CGFloat) -> CIImage {
        applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                                         "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: k)])
    }

    /// Mixes the colours toward near-white: 0 = unchanged, 1 = white.
    func whitened(_ k: CGFloat) -> CIImage {
        let s = 1 - k, b = 0.98 * k
        return applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: s, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: s, z: 0, w: 0),
                                                "inputBVector": CIVector(x: 0, y: 0, z: s, w: 0), "inputBiasVector": CIVector(x: b, y: b, z: b, w: 0)])
    }

    /// A grey mask (red channel copied everywhere, opaque) multiplied by `gain` and clamped to 0...1.
    func grayMask(gain: CGFloat = 1) -> CIImage {
        applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                                         "inputBVector": CIVector(x: gain, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                         "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            .applyingFilter("CIColorClamp")
    }

    /// Light of `color` shaped like this grey mask.
    func colored(_ color: RGB, _ k: CGFloat) -> CIImage {
        applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: color.r * k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: color.g * k, y: 0, z: 0, w: 0),
                                         "inputBVector": CIVector(x: color.b * k, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: k, y: 0, z: 0, w: 0)])
    }

    /// Multiplies by another image, channel by channel (e.g. a mask by a mask).
    func times(_ other: CIImage) -> CIImage {
        applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: other])
    }

    /// 1 - k × self, for grey masks.
    func inverted(_ k: CGFloat = 1) -> CIImage {
        applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: -k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: -k, z: 0, w: 0),
                                         "inputBVector": CIVector(x: 0, y: 0, z: -k, w: 0), "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0)])
    }

    func blurred(_ radius: CGFloat) -> CIImage {
        clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: extent)
    }

    /// Scales around `center`.
    func scaled(x sx: CGFloat, y sy: CGFloat, around center: CGPoint) -> CIImage {
        transformed(by: CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: sx, y: sy).translatedBy(x: -center.x, y: -center.y))
    }
}
