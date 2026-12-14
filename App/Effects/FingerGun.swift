// Finger gun: "PAN !", a muzzle flash and a wisp of smoke at the fingertip.
import CoreImage

final class FingerGun: Effect {
    override var name: String { "Pan !" }
    override var summary: String { "Un éclair, un « PAN ! » et un filet de fumée au bout du doigt." }
    override var defaultGesture: Gesture { .gun }

    private var shots: [(t: Double, tip: CGPoint, dir: CGVector, tilt: CGFloat)] = []
    private let sparks = Particles()
    private let smoke = Puffs()

    override func trigger(_ ctx: FrameContext) {
        let tip = chargePoint ?? ctx.face.map { CGPoint(x: $0.eyes.x - 3 * $0.eyeDistance, y: $0.eyes.y) }
            ?? CGPoint(x: ctx.size.width * 0.3, y: ctx.size.height * 0.5)
        var dir = CGVector(dx: -1, dy: 0.15)
        let hand = ctx.hands.min { Gestures.distance($0[.indexTip] ?? .zero, tip) < Gestures.distance($1[.indexTip] ?? .zero, tip) }
        if let a = hand?[.indexPIP], let b = hand?[.indexTip], Gestures.distance(a, b) > 1 {
            let d = Gestures.distance(a, b)
            dir = CGVector(dx: (b.x - a.x) / d, dy: (b.y - a.y) / d)
        }
        shots.append((ctx.t, tip, dir, .random(in: -0.25...0.25)))
        let angle = atan2(dir.dy, dir.dx)
        for _ in 0..<26 {
            let a = angle + .random(in: -0.35...0.35), speed = CGFloat.random(in: 300...900)
            sparks.spawn(x: tip.x, y: tip.y, vx: cos(a) * speed, vy: sin(a) * speed, life: .random(in: 0.15...0.4), radius: .random(in: 1.5...3.5))
        }
        for _ in 0..<6 {
            smoke.spawn(x: tip.x + .random(in: -6...6), y: tip.y + .random(in: -6...6), vx: dir.dx * 30 + .random(in: -10...10),
                        vy: .random(in: 30...70), radius: .random(in: 8...14), grow: .random(in: 18...32), life: .random(in: 1.0...1.6),
                        gray: 0.85, alpha: 0.7)
        }
    }

    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        shots.removeAll { ctx.t - $0.t > 1.0 }
        for shot in shots {
            let age = CGFloat(ctx.t - shot.t)
            if age < 0.12 {   // muzzle flash
                let k = 1 - age / 0.12, angle = atan2(shot.dir.dy, shot.dir.dx)
                let mouth = CGPoint(x: shot.tip.x + shot.dir.dx * 14, y: shot.tip.y + shot.dir.dy * 14)
                ctx.canvas.orb(mouth, radius: 16 + 44 * k, alpha: k, color: .gold)
                ctx.canvas.orb(mouth, radius: 6 + 18 * k, alpha: k)
                for i in -3...3 {
                    let a = angle + CGFloat(i) * 0.35, length = 50 + 80 * k
                    ctx.canvas.bolt([mouth, CGPoint(x: mouth.x + cos(a) * length, y: mouth.y + sin(a) * length)], alpha: k, width: 2)
                }
            }
            // the word pops, settles and fades
            let pop = age < 0.1 ? 0.4 + 7 * age : 1.1 - 0.1 * min(1, (age - 0.1) / 0.1)
            let fade = 1 - smooth(min(1, max(0, (age - 0.55) / 0.35)))
            let at = CGPoint(x: shot.tip.x + shot.dir.dx * 130, y: shot.tip.y + shot.dir.dy * 130 + 70)
            ctx.canvas.text("PAN !", at: at, size: 110 * pop, angle: shot.tilt, alpha: fade)
        }
        sparks.draw(ctx.canvas, dt: ctx.dt, color: .gold)
        smoke.draw(ctx.canvas, dt: ctx.dt)
        return image
    }
}
