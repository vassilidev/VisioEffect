// Fake freeze: the picture stops like a call on a bad connection, so you can slip away. Same gesture to come back.
import CoreImage

final class Freeze: Effect {
    override var name: String { "Faux freeze" }
    override var summary: String { "Ton image se fige comme une visio qui rame : tu peux t'éclipser. Refais le geste pour revenir." }
    override var defaultGesture: Gesture { .palm }

    private let snapshots = Snapshots()
    private var frozen: CIImage?

    override func trigger(_ ctx: FrameContext) {
        if frozen != nil {
            frozen = nil
            return
        }
        frozen = snapshots.before(ctx.t, by: 1.2)   // a picture from before the hand came up
    }

    override func reset() { frozen = nil }

    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        if let frozen {
            ctx.canvas.clear()   // nothing moves, not even the light
            return frozen
        }
        snapshots.keep(image, at: ctx.t)
        return image
    }
}
