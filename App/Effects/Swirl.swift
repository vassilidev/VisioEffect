// Black hole: you spin and get sucked into a point; you come back out the same way.
import CoreImage

final class Swirl: Vanish {
    override var name: String { "Aspiré en spirale" }
    override var summary: String { "Tu tournoies et tu es aspiré vers un point, comme dans un trou noir." }
    override var leaveDuration: Double { 1.1 }
    override var comeDuration: Double { 1.1 }

    private var popTime = -Double.infinity, popAt = CGPoint.zero, popped = false

    override func begin(leaving: Bool, _ ctx: FrameContext, _ target: Person) {
        popped = false
        if !leaving { pop(ctx, target) }
    }

    override func draw(leaving: Bool, _ p: CGFloat, _ ctx: FrameContext, _ target: Person) -> CIImage {
        let s = leaving ? smooth(p) : 1 - smooth(p)   // 0: you, 1: a point
        let center = target.center, radius = max(240, (target.top - target.bottom) * 0.9), scale = max(0.01, 1 - s)
        func warp(_ image: CIImage) -> CIImage {
            image.applyingFilter("CITwirlDistortion", parameters: [kCIInputCenterKey: CIVector(cgPoint: center), kCIInputRadiusKey: radius,
                                                                  kCIInputAngleKey: 7 * .pi * s * s])
                .scaled(x: scale, y: scale, around: center)
        }
        let strength = sin(.pi * p)
        vortex(ctx, center: center, radius: radius * 0.8, strength: strength)
        ctx.canvas.puff(center, radius: 25 + 70 * strength, alpha: 0.65 * strength, gray: 0.03)   // the dark core
        if leaving, p > 0.9, !popped { pop(ctx, target) }
        return s < 0.99 ? ctx.person(over: ctx.vacant, layer: warp(ctx.frame), matte: warp(ctx.alpha)) : ctx.vacant
    }

    override func finish(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        let since = ctx.t - popTime
        guard since < 0.4 else { return image }
        let k = CGFloat(since / 0.4)
        ctx.canvas.ring(popAt, radius: 10 + 220 * (1 - pow(1 - k, 3)), alpha: 1 - k, thickness: 2 + 10 * (1 - k))
        return since < 0.15 ? ctx.flash(image, 0.35 * (1 - CGFloat(since / 0.15))) : image
    }

    private func pop(_ ctx: FrameContext, _ target: Person) {
        popped = true
        popTime = ctx.t
        popAt = target.center
    }

    /// Specks of light spiralling into the centre.
    private func vortex(_ ctx: FrameContext, center: CGPoint, radius: CGFloat, strength: CGFloat) {
        guard strength > 0.01 else { return }
        let t = CGFloat(ctx.t)
        for i in 0..<80 {
            let f = (CGFloat(i) / 80 + t * 0.9).truncatingRemainder(dividingBy: 1)   // 0 at the rim, 1 at the centre
            let angle = CGFloat(i) * 2.4 + f * 6 + t * 4, r = radius * (1 - f)
            ctx.canvas.orb(CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r), radius: 2 + 3 * (1 - f),
                           alpha: strength * 4 * f * (1 - f), color: i % 3 == 0 ? .aura : .spark)
        }
    }
}
