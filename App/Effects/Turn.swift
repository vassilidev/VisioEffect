// Flip and Upside turn the whole picture over: no animation, the next same gesture turns it back.
import CoreImage

/// A quick hand swipe: the picture turns into its mirror image.
final class Flip: Effect {
    override var name: String { "Flip" }
    override var summary: String { "Un balayage rapide de la main : ton image se retourne comme dans un miroir. Refais-le pour la remettre." }
    override var defaultGesture: Gesture { .swipe }
    override var movesCamera: Bool { true }

    private var mirrored = false

    override func trigger(_ ctx: FrameContext) { mirrored.toggle() }

    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        guard mirrored else { return image }
        return image.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -image.extent.width, y: 0))
    }
}

/// Fists rolling around each other: the picture turns upside down.
final class Upside: Effect {
    override var name: String { "Tête en bas" }
    override var summary: String { "Fais tourner tes poings l'un autour de l'autre : ton image se retourne la tête en bas. Refais-le pour la remettre." }
    override var defaultGesture: Gesture { .roll }
    override var movesCamera: Bool { true }

    private var upsideDown = false

    override func trigger(_ ctx: FrameContext) { upsideDown.toggle() }

    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        guard upsideDown else { return image }
        return image.transformed(by: CGAffineTransform(scaleX: -1, y: -1).translatedBy(x: -image.extent.width, y: -image.extent.height))
    }
}
