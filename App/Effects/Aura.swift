// Energy aura: while you hold the gesture, a golden aura crackles around you and keeps growing.
import CoreImage

final class Aura: Effect {
    override var name: String { "Aura d'énergie" }
    override var summary: String { "Une aura dorée crépite autour de toi et grandit tant que tu tiens le geste." }
    override var defaultGesture: Gesture { .fist }

    private static let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
    private var power: CGFloat = 0
    private var on = false
    private var since = 0.0, demoUntil = 0.0
    private let sparks = Particles()
    private var bolts: [(points: [CGPoint], t: Double)] = []
    private var shock: (t: Double, center: CGPoint)?

    override func trigger(_ ctx: FrameContext) {
        on = true
        since = ctx.t
        demoUntil = holding ? 0 : ctx.t + 2.5   // the Tester button: show it for a moment
    }

    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        let center = ctx.person?.center ?? CGPoint(x: ctx.size.width / 2, y: ctx.size.height / 2)
        if on, holding || ctx.t < demoUntil {
            power = min(1, 0.3 + CGFloat(ctx.t - since) / 3)
        } else if on {   // let go: one last shockwave
            on = false
            shock = (ctx.t, center)
            for _ in 0..<90 {
                let a = CGFloat.random(in: 0..<(2 * .pi)), speed = CGFloat.random(in: 200...700)
                sparks.spawn(x: center.x, y: center.y, vx: cos(a) * speed, vy: sin(a) * speed, life: .random(in: 0.3...0.8), radius: .random(in: 2...4))
            }
        } else {
            power = max(0, power - ctx.dt * 2.5)
        }
        if power > 0 { glow(ctx) }

        bolts.removeAll { ctx.t - $0.t > 0.1 }
        for bolt in bolts { ctx.canvas.bolt(bolt.points, alpha: 1) }
        sparks.draw(ctx.canvas, dt: ctx.dt, color: .gold)
        guard let shock else { return image }
        let k = CGFloat((ctx.t - shock.t) / 0.6)
        if k >= 1 {
            self.shock = nil
            return image
        }
        ctx.canvas.ring(shock.center, radius: 40 + 600 * (1 - pow(1 - k, 3)), alpha: 1 - k, thickness: 3 + 18 * (1 - k), color: .gold)
        return k < 0.2 ? ctx.flash(image, 0.4 * (1 - k / 0.2)) : image
    }

    private func glow(_ ctx: FrameContext) {
        let extent = ctx.frame.extent
        let halo = ctx.alpha.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 6 + 30 * power]).blurred(8 + 10 * power)
        let ring = halo.times(ctx.alpha.inverted(0.8))   // mostly outside the body
        // flames: noise stretched upward and scrolling up
        let flames = Aura.noise.transformed(by: CGAffineTransform(scaleX: 5, y: 22))
            .transformed(by: CGAffineTransform(translationX: 0, y: CGFloat(ctx.t) * 380))
            .applyingGaussianBlur(sigma: 3).cropped(to: extent).grayMask(gain: 1.6)
        ctx.canvas.add(ring.times(flames).colored(.gold, 1.2 * power))
        ctx.canvas.add(ring.colored(.gold, 0.3 * power))

        guard let person = ctx.person else { return }
        let height = max(150, person.top - person.bottom)
        if CGFloat.random(in: 0...1) < 0.4 * power { bolts.append((bolt(around: person, height), ctx.t)) }
        for _ in 0..<Int(5 * power) {   // embers rising
            sparks.spawn(x: person.x + .random(in: -0.45...0.45) * height, y: person.bottom + .random(in: 0...0.8) * height,
                         vx: .random(in: -20...20), vy: .random(in: 150...380), life: .random(in: 0.5...1.1), radius: .random(in: 1.5...3.5))
        }
    }

    /// A short zigzag leaving the head or shoulders.
    private func bolt(around person: Person, _ height: CGFloat) -> [CGPoint] {
        let a = CGFloat.random(in: (0.1 * .pi)...(0.9 * .pi))
        var p = CGPoint(x: person.x + cos(a) * height * 0.32, y: person.top - height * 0.35 + sin(a) * height * 0.38)
        var points = [p]
        for _ in 0..<Int.random(in: 4...7) {
            p = CGPoint(x: p.x + cos(a) * .random(in: 10...26) + .random(in: -14...14), y: p.y + sin(a) * .random(in: 10...26) + .random(in: -14...14))
            points.append(p)
        }
        return points
    }
}
