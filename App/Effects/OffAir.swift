// Off air: one of the off-air screens instead of your picture, until you come back.
// Not drawn by render: the engine puts it over everything, so no effect shows on it and no turn mirrors its text.
import CoreImage

final class OffAir: Effect {
    override var name: String { "Hors antenne" }
    override var summary: String { "Un écran remplace ton image. Refais le geste pour revenir à l'antenne." }

    /// The screen the gesture shows.
    var ready = Card.defaults[0]
    private(set) var shown: Card?
    private var frames: [CIImage] = []

    func show(_ card: Card?, size: CGSize) {
        if let card { frames = Placeholder.bounce.indices.compactMap { OffAir.draw(card, frame: $0, size: size) } }
        shown = card
    }

    override func trigger(_ ctx: FrameContext) { show(shown == nil ? ready : nil, size: ctx.size) }
    override func reset() { shown = nil }

    func picture(at t: Double) -> CIImage? {
        shown == nil || frames.isEmpty ? nil : frames[Int(t / Placeholder.beat) % frames.count]
    }

    private static func draw(_ card: Card, frame: Int, size: CGSize) -> CIImage? {
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        Placeholder.draw(ctx, width: size.width, height: size.height, card: card, frame: frame)
        return ctx.makeImage().map { CIImage(cgImage: $0, options: [.colorSpace: NSNull()]) }
    }
}
