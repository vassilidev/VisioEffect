// Vanishing: every style shares one "are you there?" state, so any vanish gesture brings you back,
// in its own style. A style only describes its two animations; this class runs them.
import AppKit
import CoreImage

class Vanish: Effect {
    static let styles: [Vanish] = [Teleport(), Dust(), Smoke(), Glitch(), Swirl()]

    private enum Phase { case visible, leaving, hidden, coming }
    private static var phase = Phase.visible
    private static var start = 0.0, renderedAt = -1.0
    private static var current: Vanish?
    private static var lastPerson: Person?

    /// Gone, or on the way out or back.
    static var away: Bool { phase != .visible }

    /// Back in sight at once, with no animation: every vanish effect was turned off while you were away.
    static func reappear() {
        phase = .visible
        current = nil
    }

    var leaveDuration: Double { 0.8 }
    var comeDuration: Double { 0.9 }

    /// Called when this style starts making you leave or come back.
    func begin(leaving: Bool, _ ctx: FrameContext, _ target: Person) {}
    /// The frame during the animation, p going from 0 to 1. Start from `ctx.vacant`, the room without you.
    func draw(leaving: Bool, _ p: CGFloat, _ ctx: FrameContext, _ target: Person) -> CIImage { ctx.vacant }
    /// Every frame, after the scene: whatever is still flying around.
    func finish(_ image: CIImage, _ ctx: FrameContext) -> CIImage { image }

    /// The style to run when this effect is triggered.
    func style() -> Vanish { self }

    override func trigger(_ ctx: FrameContext) {
        switch Vanish.phase {
        case .visible: Vanish.phase = .leaving
        case .hidden: Vanish.phase = .coming
        default: return
        }
        let leaving = Vanish.phase == .leaving
        // heard on this Mac only, so you know where you stand (calls cancel it from your microphone)
        if UserDefaults.standard.object(forKey: "sounds") as? Bool ?? true {
            DispatchQueue.main.async { NSSound(named: leaving ? "Pop" : "Glass")?.play() }
        }
        let style = style()
        Vanish.current = style
        Vanish.start = ctx.t
        style.begin(leaving: Vanish.phase == .leaving, ctx, Vanish.target(ctx))
    }

    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        // every enabled vanish effect gets here; only the first one of the frame draws
        guard Vanish.renderedAt != ctx.t, let style = Vanish.current else { return image }
        Vanish.renderedAt = ctx.t
        let target = Vanish.target(ctx)
        var scene = image
        switch Vanish.phase {
        case .leaving, .coming:
            let leaving = Vanish.phase == .leaving
            let p = CGFloat((ctx.t - Vanish.start) / (leaving ? style.leaveDuration : style.comeDuration))
            if p >= 1 {
                Vanish.phase = leaving ? .hidden : .visible
                scene = leaving ? ctx.vacant : image
            } else {
                scene = style.draw(leaving: leaving, max(0, p), ctx, target)
            }
        case .hidden:
            scene = ctx.vacant
        case .visible:
            break
        }
        return style.finish(scene, ctx)
    }

    private static func target(_ ctx: FrameContext) -> Person {
        lastPerson = ctx.person ?? lastPerson
        return lastPerson ?? Person(x: ctx.size.width / 2, y: ctx.size.height / 2, top: ctx.size.height * 0.8, bottom: 0)
    }
}

final class Surprise: Vanish {
    override var name: String { "Disparition surprise" }
    override var summary: String { "Un style de disparition au hasard, à chaque fois." }
    override func style() -> Vanish { Vanish.styles.randomElement()! }
}
