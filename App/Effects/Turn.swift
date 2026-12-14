// Flip and Upside turn the whole picture over, drawings included: no animation, the next same gesture turns it back.
import CoreGraphics

/// A quick hand swipe: the picture turns into its mirror image.
final class Flip: Effect {
    override var name: String { "Flip" }
    override var summary: String { "Un balayage rapide de la main : ton image se retourne comme dans un miroir. Refais-le pour la remettre." }
    override var defaultGesture: Gesture { .swipe }

    private var mirrored = false

    override func trigger(_ ctx: FrameContext) { mirrored.toggle() }
    override func reset() { mirrored = false }

    override func turn(_ size: CGSize) -> CGAffineTransform? {
        mirrored ? CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -size.width, y: 0) : nil
    }
}

/// Fists rolling around each other: the picture turns upside down.
final class Upside: Effect {
    override var name: String { "Tête en bas" }
    override var summary: String { "Fais tourner tes poings l'un autour de l'autre : ton image se retourne la tête en bas. Refais-le pour la remettre." }
    override var defaultGesture: Gesture { .roll }

    private var upsideDown = false

    override func trigger(_ ctx: FrameContext) { upsideDown.toggle() }
    override func reset() { upsideDown = false }

    override func turn(_ size: CGSize) -> CGAffineTransform? {
        upsideDown ? CGAffineTransform(scaleX: -1, y: -1).translatedBy(x: -size.width, y: -size.height) : nil
    }
}
