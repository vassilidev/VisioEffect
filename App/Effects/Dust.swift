// Dust: you crumble from the head down into grains of your own colours, carried off by the wind.
import CoreImage

final class Dust: Vanish {
    override var name: String { "Poussière" }
    override var summary: String { "Tu t'effrites en grains de ta propre couleur, emportés par le vent." }
    override var defaultGesture: Gesture { .ok }
    override var leaveDuration: Double { 1.8 }
    override var comeDuration: Double { 1.5 }

    private static let w = 256, h = 144
    private struct Cell { let x, y: CGFloat; let at: Float; let color: RGB }
    private var cells: [Cell] = []   // the person, cell by cell, with the moment each one goes (0...1)
    private var field: CIImage?      // the same moments, as an image
    private var front: Float = 0     // cells whose moment is below the front are gone
    private let grains = Particles(paint: true)

    override func begin(leaving: Bool, _ ctx: FrameContext, _ target: Person) {
        let (w, h) = (Dust.w, Dust.h)
        let cellW = ctx.size.width / CGFloat(w), cellH = ctx.size.height / CGFloat(h)
        let small = CGAffineTransform(scaleX: 1 / cellW, y: 1 / cellH), bounds = CGRect(x: 0, y: 0, width: w, height: h)
        var colors = [Float](repeating: 0, count: w * h * 4), matte = colors
        Effect.renderer.render(ctx.frame.transformed(by: small), toBitmap: &colors, rowBytes: w * 16, bounds: bounds, format: .RGBAf, colorSpace: nil)
        Effect.renderer.render(ctx.alpha.transformed(by: small), toBitmap: &matte, rowBytes: w * 16, bounds: bounds, format: .RGBAf, colorSpace: nil)

        let height = max(1, target.top - target.bottom)
        var moments = [Float](repeating: 0, count: w * h)
        cells = []
        for row in 0..<h {
            for col in 0..<w {
                let i = row * w + col
                let x = (CGFloat(col) + 0.5) * cellW, y = (CGFloat(h - 1 - row) + 0.5) * cellH   // bitmap rows go top-down
                let fromTop = Float(min(1, max(0, (target.top - y) / height)))
                moments[i] = 0.75 * fromTop + 0.25 * .random(in: 0...1)
                if matte[i * 4] > 0.5 {
                    cells.append(Cell(x: x, y: y, at: moments[i],
                                      color: RGB(r: CGFloat(colors[i * 4]), g: CGFloat(colors[i * 4 + 1]), b: CGFloat(colors[i * 4 + 2]))))
                }
            }
        }
        field = CIImage(bitmapData: moments.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: w * 4,
                        size: CGSize(width: w, height: h), format: .Rf, colorSpace: nil)
            .samplingNearest().transformed(by: CGAffineTransform(scaleX: cellW, y: cellH))
        front = leaving ? -0.05 : 1.05
        guard !leaving else { return }
        // grains fly in from the wind and land just as their cell comes back
        for cell in cells where Float.random(in: 0...1) < 0.4 {
            let t = CGFloat((1.05 - cell.at) / 1.1) * CGFloat(comeDuration)
            let vx = CGFloat.random(in: 150...350), vy = CGFloat.random(in: 40...140)
            grains.spawn(x: cell.x + vx * t, y: cell.y + vy * t, vx: -vx, vy: -vy, life: t, radius: .random(in: 1.5...3), drag: false, color: cell.color)
        }
    }

    override func draw(leaving: Bool, _ p: CGFloat, _ ctx: FrameContext, _ target: Person) -> CIImage {
        let next = leaving ? Float(-0.05 + 1.1 * p) : Float(1.05 - 1.1 * p)
        if leaving {
            for cell in cells where cell.at >= front && cell.at < next && Float.random(in: 0...1) < 0.4 {
                grains.spawn(x: cell.x + .random(in: -3...3), y: cell.y + .random(in: -3...3), vx: .random(in: 120...380), vy: .random(in: 30...170),
                             life: .random(in: 0.8...1.6), gravity: 25, radius: .random(in: 1.5...3), color: cell.color)
            }
        }
        front = next
        guard let field else { return ctx.vacant }
        let keep = field.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1000, y: 0, z: 0, w: 0),
                                                                     "inputBiasVector": CIVector(x: CGFloat(-front * 1000), y: 0, z: 0, w: 0)])
            .grayMask()
        return ctx.person(over: ctx.vacant, matte: ctx.alpha.times(keep))
    }

    override func finish(_ image: CIImage, _ ctx: FrameContext) -> CIImage {
        grains.draw(ctx.canvas, dt: ctx.dt)
        return image
    }
}
