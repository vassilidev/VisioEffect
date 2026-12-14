// Ninja smoke: pouf, a cloud, and nobody there when it clears.
import CoreImage

final class Smoke: Vanish {
    override var name: String { "Fumée de ninja" }
    override var summary: String { "Pouf : un nuage de fumée, et plus personne quand il se dissipe." }
    override var defaultGesture: Gesture { .hush }
    override var leaveDuration: Double { 1.2 }
    override var comeDuration: Double { 1.2 }

    private let smoke = Puffs()

    override func begin(leaving: Bool, _ ctx: FrameContext, _ target: Person) {
        let height = max(150, target.top - target.bottom), width = height * 0.8
        for _ in 0..<48 {
            let x = target.x + .random(in: -0.5...0.5) * width, y = target.bottom + .random(in: 0.05...1.05) * height
            smoke.spawn(x: x, y: y, vx: (x - target.x) * 0.8 + .random(in: -30...30), vy: .random(in: 10...60),
                        radius: .random(in: 0.12...0.24) * height, grow: .random(in: 0.08...0.18) * height,
                        life: .random(in: 1.0...1.5), gray: .random(in: 0.78...0.96))
        }
    }

    override func draw(leaving: Bool, _ p: CGFloat, _ ctx: FrameContext, _ target: Person) -> CIImage {
        // the swap happens while the cloud is at its thickest
        let shown = leaving ? 1 - smooth(min(1, max(0, (p - 0.08) / 0.12))) : smooth(min(1, max(0, (p - 0.12) / 0.12)))
        return shown > 0 ? ctx.pastePerson(on: ctx.vacant, center: target.center, opacity: shown) : ctx.vacant
    }

    override func finish(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        smoke.draw(ctx.canvas, dt: ctx.dt)
        return image
    }
}
