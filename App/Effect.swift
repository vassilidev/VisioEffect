// What an effect is, and what it can read each frame.
//
// To add an effect: subclass Effect in App/Effects/, then list it in `Effect.all`.
import CoreImage

class Effect {
    /// Every effect of the app, in menu and render order. Autopilot and Freeze replace the whole image: they stay last.
    static let all: [Effect] = Vanish.styles + [Surprise(), Aura(), Mudra(), FingerGun(), Autopilot(), Freeze(), Flip(), Upside(), OffAir()]

    /// For effects that need pixels on the CPU.
    static let renderer = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])

    var name: String { "" }
    var summary: String { "" }
    /// The gesture it starts with; the user can pick another one in the app.
    var defaultGesture: Gesture { .none }

    /// 0...1 while the gesture is being held, and where.
    var charge: CGFloat = 0
    var chargePoint: CGPoint?
    /// True as long as the user keeps making the gesture.
    var holding = false
    /// How the whole picture is turned (mirrored, upside down), after every effect has drawn; nil: not at all.
    func turn(_ size: CGSize) -> CGAffineTransform? { nil }

    func trigger(_ ctx: FrameContext) {}

    /// The effect was turned off: it ends what it was doing (frozen picture, recording, mirror…), so it starts afresh.
    func reset() {}

    /// Returns the image with the effect applied. Glowing things go into `ctx.canvas`.
    func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage { image }
}

final class FrameContext {
    let frame: CIImage
    let size: CGSize
    let t: Double                   // seconds, monotonic
    let dt: CGFloat                 // seconds since the previous frame
    let hands: [Hand]
    let face: Face?
    let person: Person?
    let canvas: Canvas
    private let observation: Observation
    private let plate: Plate

    init(frame: CIImage, observation: Observation, plate: Plate, canvas: Canvas, t: Double, dt: CGFloat) {
        self.frame = frame
        size = frame.extent.size
        self.observation = observation
        self.plate = plate
        self.canvas = canvas
        self.t = t
        self.dt = dt
        hands = observation.hands
        face = observation.face
        person = observation.person
    }

    /// Person probability as a grey mask.
    lazy var mask: CIImage = observation.mask?.grayMask() ?? CIImage(color: .black).cropped(to: frame.extent)

    /// Firmer matte: soft edges pushed to opaque, so moving the person leaves no ghost outline.
    lazy var alpha: CIImage = observation.mask?.grayMask(gain: 2.5) ?? mask

    /// The room without the person: the stored background over the whole frame, so nothing of the person
    /// can leak through (raised arm, halo, shadow). The live frame until the background is calibrated.
    lazy var vacant: CIImage = plate.current?.cropped(to: frame.extent) ?? frame

    static func hole(_ mask: CIImage?, extent: CGRect) -> CIImage {
        guard let mask else { return CIImage(color: .black).cropped(to: extent) }
        return mask.grayMask(gain: 10)
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 20])   // margin for a mask a frame late
            .blurred(6)
            .cropped(to: extent)
    }

    /// The person over `image`, through the matte.
    func person(over image: CIImage, layer: CIImage? = nil, matte: CIImage? = nil) -> CIImage {
        (layer ?? frame).blended(over: image, mask: matte ?? alpha).cropped(to: frame.extent)
    }

    /// Draws the person over `image`, scaled around `center`, tinted white, with an aura.
    func pastePerson(on image: CIImage, center: CGPoint, sx: CGFloat = 1, sy: CGFloat = 1,
                     white: CGFloat = 0, glow: CGFloat = 0, opacity: CGFloat = 1) -> CIImage {
        var layer = frame, matte = opacity < 1 ? alpha.multiplied(opacity) : alpha
        if sx != 1 || sy != 1 {
            layer = layer.scaled(x: sx, y: sy, around: center)
            matte = matte.scaled(x: sx, y: sy, around: center).cropped(to: frame.extent)
        }
        if white > 0 { layer = layer.whitened(white) }
        if glow > 0 { canvas.add(matte.colored(.aura, 0.5 * glow)) }
        return layer.blended(over: image, mask: matte).cropped(to: frame.extent)
    }

    /// Adds white over the whole image.
    func flash(_ image: CIImage, _ amount: CGFloat) -> CIImage {
        guard amount > 0 else { return image }
        return CIImage(color: CIColor(red: amount, green: amount, blue: amount, alpha: 0)).cropped(to: frame.extent).adding(image)
    }
}

/// A few copies per second of the last two seconds, for effects that show the past (the camera reuses its buffers).
final class Snapshots {
    private var shots: [(t: Double, image: CIImage)] = []

    func keep(_ image: CIImage, at t: Double) {
        guard t - (shots.last?.t ?? -9) >= 0.25,
              let still = Effect.renderer.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        else { return }
        shots.append((t, CIImage(cgImage: still, options: [.colorSpace: NSNull()])))
        shots.removeAll { t - $0.t > 2 }
    }

    /// The latest copy at least `seconds` older than t.
    func before(_ t: Double, by seconds: Double) -> CIImage? {
        shots.last(where: { t - $0.t >= seconds })?.image ?? shots.first?.image
    }
}

func smooth(_ k: CGFloat) -> CGFloat { k * k * (3 - 2 * k) }
func backOut(_ k: CGFloat) -> CGFloat { 1 + 2.7 * pow(k - 1, 3) + 1.7 * pow(k - 1, 2) }
