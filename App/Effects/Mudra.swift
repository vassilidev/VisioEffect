// Thousand arms: palms joined in front of the chest, a golden sun rises behind your head and golden copies of you
// open like a fan, as many arms as a deity's. They fold back when you let go.
import CoreImage

final class Mudra: Effect {
    override var name: String { "Mille bras" }
    override var summary: String { "Mains jointes : un soleil doré se lève derrière ta tête et tes bras se multiplient en éventail." }
    override var defaultGesture: Gesture { .prayer }

    private var power: CGFloat = 0
    private var on = false
    private var demoUntil = 0.0

    override func trigger(_ ctx: FrameContext) {
        on = true
        demoUntil = holding ? 0 : ctx.t + 3   // the Tester button or the menu: show it for a moment
    }

    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        if on, holding || ctx.t < demoUntil {
            power = min(1, power + ctx.dt * 1.4)
        } else {
            on = false
            power = max(0, power - ctx.dt * 2)
        }
        guard power > 0, let person = ctx.person else { return image }
        let k = smooth(power), extent = ctx.frame.extent
        let height = max(150, person.top - person.bottom)
        let head = ctx.face?.eyes ?? CGPoint(x: person.x, y: person.top - height * 0.2)
        // the sun behind the head, turning slowly
        let sun = CIFilter(name: "CISunbeamsGenerator", parameters: [
            kCIInputCenterKey: CIVector(x: head.x, y: head.y),
            kCIInputColorKey: CIColor(red: 1, green: 0.8, blue: 0.35),
            "inputSunRadius": (0.1 + 0.15 * k) * height, "inputMaxStriationRadius": 3,
            "inputStriationStrength": 0.8, "inputStriationContrast": 1.6, kCIInputTimeKey: ctx.t * 0.15,
        ])!.outputImage!.cropped(to: extent).multiplied(k)
        var scene = sun.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: image])
        // golden copies, the outermost first, turning around the bottom of the body
        let body = Mudra.gold(ctx.frame).blended(over: CIImage(color: .clear).cropped(to: extent), mask: ctx.alpha)
        let pivot = CGPoint(x: person.x, y: person.bottom)
        for step in [3, 2, 1] {
            let opacity = k * (0.85 - 0.18 * CGFloat(step))
            for side in [-1, 1] {
                let angle = CGFloat(side * step) * 0.27 * k
                let copy = body.multiplied(opacity).transformed(by: CGAffineTransform(translationX: pivot.x, y: pivot.y)
                    .rotated(by: angle).translatedBy(x: -pivot.x, y: -pivot.y))
                scene = copy.composited(over: scene)
            }
        }
        return ctx.person(over: scene.cropped(to: extent))
    }

    /// The image as polished gold: its brightness, lifted so that dark clothes still shine.
    private static func gold(_ image: CIImage) -> CIImage {
        func channel(_ gain: CGFloat) -> CIVector { CIVector(x: 0.3 * gain, y: 0.59 * gain, z: 0.11 * gain, w: 0) }
        return image.applyingFilter("CIColorMatrix", parameters: ["inputRVector": channel(1.25), "inputGVector": channel(0.95),
                                                                  "inputBVector": channel(0.35), "inputBiasVector": CIVector(x: 0.3, y: 0.2, z: 0.03, w: 0)])
    }
}
