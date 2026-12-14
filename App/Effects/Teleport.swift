// Teleport: squeezed into a beam of light, gone in a burst of sparks; back the same way.
import CoreImage

final class Teleport: Vanish {
    override var name: String { "Téléportation" }
    override var summary: String { "Tu deviens un rayon de lumière, puis tu disparais dans une gerbe d'étincelles." }
    override var defaultGesture: Gesture { .twoFingers }

    private var fired = false
    private var rings: [(t: Double, center: CGPoint)] = []
    private var flashTime = -Double.infinity
    private let sparks = Particles()

    override func begin(leaving: Bool, _ ctx: FrameContext, _ target: Person) {
        fired = false
        if !leaving { converge(toward: target) }
    }

    override func draw(leaving: Bool, _ p: CGFloat, _ ctx: FrameContext, _ target: Person) -> CIImage {
        let mid = target.center, room = ctx.vacant
        if leaving {
            switch p {
            case ..<0.35:   // energy builds up, flickering
                let k = p / 0.35
                return ctx.pastePerson(on: room, center: mid, white: 0.75 * k, glow: k,
                                       opacity: CGFloat.random(in: 0...1) < 0.35 * k ? 0.3 : 1)
            case ..<0.6:    // squeezed into a vertical line of light
                let k = smooth((p - 0.35) / 0.25)
                ctx.canvas.beam(x: target.x, top: target.top, bottom: target.bottom, alpha: 0.6 * k)
                return ctx.pastePerson(on: room, center: mid, sx: 1 - 0.97 * k, sy: 1 + 0.15 * k, white: 0.75 + 0.25 * k, glow: 1)
            default:        // gone in a burst
                burst(ctx, target, count: 140)
                ctx.canvas.beam(x: target.x, top: target.top, bottom: target.bottom, alpha: 1 - (p - 0.6) / 0.4)
                return room
            }
        }
        switch p {
        case ..<0.3:        // sparks converge into a beam
            ctx.canvas.beam(x: target.x, top: target.top, bottom: target.bottom, alpha: p / 0.3)
            return room
        case ..<0.6:        // the beam opens up into the person
            burst(ctx, target, count: 50)
            let k = (p - 0.3) / 0.3
            ctx.canvas.beam(x: target.x, top: target.top, bottom: target.bottom, alpha: 1 - k)
            return ctx.pastePerson(on: room, center: mid, sx: 0.03 + 0.97 * backOut(k), sy: 1.15 - 0.15 * k, white: 1 - 0.4 * k, glow: 1)
        default:            // the aura fades out
            let k = (p - 0.6) / 0.4
            return ctx.pastePerson(on: room, center: mid, white: 0.6 * (1 - k), glow: 1 - k)
        }
    }

    override func finish(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        sparks.draw(ctx.canvas, dt: ctx.dt)
        rings.removeAll { ctx.t - $0.t >= 0.6 }
        for ring in rings {
            let k = CGFloat((ctx.t - ring.t) / 0.6)
            ctx.canvas.ring(ring.center, radius: 30 + 520 * (1 - pow(1 - k, 3)), alpha: 1 - k, thickness: 2 + 14 * (1 - k))
        }
        let sinceFlash = ctx.t - flashTime
        return sinceFlash < 0.18 ? ctx.flash(image, 0.5 * (1 - CGFloat(sinceFlash / 0.18))) : image
    }

    private func burst(_ ctx: FrameContext, _ target: Person, count: Int) {
        guard !fired else { return }
        fired = true
        flashTime = ctx.t
        rings.append((ctx.t, target.center))
        for _ in 0..<count {
            let a = CGFloat.random(in: 0..<(2 * .pi)), speed = CGFloat.random(in: 80...460)
            sparks.spawn(x: target.x + .random(in: -10...10), y: .random(in: min(target.bottom, target.top)...max(target.bottom, target.top)),
                         vx: cos(a) * speed, vy: sin(a) * speed * 0.6 + 120, life: .random(in: 0.4...1.1),
                         gravity: 60, radius: .random(in: 2...6))
        }
    }

    private func converge(toward target: Person, count: Int = 120) {
        let t = CGFloat(comeDuration * 0.3), mid = target.center
        for _ in 0..<count {
            let a = CGFloat.random(in: 0..<(2 * .pi)), d = CGFloat.random(in: 150...500)
            let x = mid.x + cos(a) * d, y = mid.y + sin(a) * d
            let endY = CGFloat.random(in: min(target.bottom, target.top)...max(target.bottom, target.top))
            sparks.spawn(x: x, y: y, vx: (target.x - x) / t, vy: (endY - y) / t, life: t, radius: .random(in: 2...5), drag: false)
        }
    }
}
