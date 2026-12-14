// Flip and Cube turn the whole picture in 3D, faked with perspective: a point `z` behind the screen shrinks toward
// the middle of the frame by D / (D + z), D being how far the viewer sits.
import CoreImage

/// A quick hand swipe: the picture shrinks into a card and spins twice, toward where the hand went.
final class Flip: Effect {
    override var name: String { "Flip" }
    override var summary: String { "Un balayage rapide de la main : ton image devient une carte qui tourne deux fois sur elle-même, dans le sens du geste." }
    override var defaultGesture: Gesture { .swipe }
    override var movesCamera: Bool { true }

    private var start = -9.0, direction: CGFloat = 1

    override func trigger(_ ctx: FrameContext) {
        start = ctx.t
        direction = Motion.shared.lastSwipe
    }

    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        let k = CGFloat((ctx.t - start) / 1.3)
        guard k < 1 else { return image }
        let spin = 1 - pow(1 - k, 3)   // flicked: fast, then slowing down
        let angle = 4 * .pi * spin * direction, size = 1 - 0.35 * sin(.pi * k)
        let extent = image.extent, half = extent.width / 2 * size, c = cos(angle), s = sin(angle)
        let backdrop = image.blurred(30).multiplied(0.35).composited(over: Turn.black(extent))
        guard abs(c) > 0.01 else { return backdrop }
        // the card's left and right edges turned around the vertical middle line; its back shows the picture mirrored
        let card = image.transformed(by: CGAffineTransform(translationX: extent.midX, y: extent.midY).scaledBy(x: size, y: size)
            .translatedBy(x: -extent.midX, y: -extent.midY))
        return Turn.face(card, extent, left: (-half * c, half * s), right: (half * c, -half * s), shade: abs(c)).composited(over: backdrop)
    }
}

/// Fists rolling around each other: the picture turns like a Rubik's cube, its three layers one after the other.
final class Cube: Effect {
    override var name: String { "Rubik's cube" }
    override var summary: String { "Fais tourner tes poings l'un autour de l'autre : ton image pivote par étages, comme un Rubik's cube." }
    override var defaultGesture: Gesture { .roll }
    override var movesCamera: Bool { true }

    private var start = -9.0

    override func trigger(_ ctx: FrameContext) { start = ctx.t }

    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        let elapsed = ctx.t - start
        guard elapsed < 1.1 else { return image }
        let extent = image.extent, half = extent.width / 2, layer = extent.height / 3
        var scene = Turn.black(extent)
        for row in 0..<3 {
            let k = smooth(CGFloat(max(0, min(1, (elapsed - 0.15 * Double(row)) / 0.7))))
            let a = .pi / 2 * k * (row == 1 ? -1 : 1)   // the middle layer turns the other way
            let (c, s) = (cos(a), sin(a))
            let band = image.cropped(to: CGRect(x: 0, y: CGFloat(row) * layer + 3, width: extent.width, height: layer - 6))
            // corners of the cube's front face and of the side face coming round, the cube's center `half` behind the screen
            func turned(_ x: CGFloat, _ z: CGFloat) -> (CGFloat, CGFloat) { (x * c + z * s, -x * s + z * c + half) }
            let side: CGFloat = a >= 0 ? 1 : -1
            if c > 0.01 {
                scene = Turn.face(band, extent, left: turned(-half, -half), right: turned(half, -half), shade: c).composited(over: scene)
            }
            if abs(s) > 0.01 {
                let near = turned(side * half, -half), far = turned(side * half, half)
                scene = Turn.face(band, extent, left: side > 0 ? near : far, right: side > 0 ? far : near, shade: abs(s)).composited(over: scene)
            }
        }
        return scene.cropped(to: extent)
    }
}

enum Turn {
    static func black(_ extent: CGRect) -> CIImage { CIImage(color: .black).cropped(to: extent) }

    /// `image` (or a horizontal band of it) drawn on a vertical plane whose left and right edges are at (x, depth)
    /// from the middle of the frame, darker as it turns away.
    static func face(_ image: CIImage, _ extent: CGRect, left: (x: CGFloat, z: CGFloat), right: (x: CGFloat, z: CGFloat), shade: CGFloat) -> CIImage {
        let viewer = extent.width * 2.2, center = CGPoint(x: extent.midX, y: extent.midY), band = image.extent
        func point(_ edge: (x: CGFloat, z: CGFloat), _ y: CGFloat) -> CIVector {
            let k = viewer / (viewer + edge.z)
            return CIVector(x: center.x + edge.x * k, y: center.y + (y - center.y) * k)
        }
        return image.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": point(left, band.maxY), "inputTopRight": point(right, band.maxY),
            "inputBottomRight": point(right, band.minY), "inputBottomLeft": point(left, band.minY),
        ]).multiplied(0.35 + 0.65 * shade)
    }
}
