// Bad connection: the picture tears, its colours slip, you turn into blocks and drop out.
import CoreImage

final class Glitch: Vanish {
    override var name: String { "Bug de connexion" }
    override var summary: String { "Ton image saute, se décale et se pixelise, puis coupe, comme une connexion qui lâche." }
    override var defaultGesture: Gesture { .threeFingers }
    override var leaveDuration: Double { 1.0 }
    override var comeDuration: Double { 0.8 }

    override func draw(leaving: Bool, _ p: CGFloat, _ ctx: FrameContext, _ target: Person) -> CIImage {
        let k = leaving ? p : 1 - p   // how broken the signal is
        var image = ctx.vacant
        if CGFloat.random(in: 0...1) > pow(k, 1.5) {   // the person drops out more and more often
            var layer = ctx.frame, matte = ctx.alpha
            if k > 0.25 {
                let blocks: [String: Any] = [kCIInputScaleKey: 6 + 50 * (k - 0.25), kCIInputCenterKey: CIVector(cgPoint: target.center)]
                layer = layer.applyingFilter("CIPixellate", parameters: blocks)
                matte = matte.applyingFilter("CIPixellate", parameters: blocks).grayMask(gain: 2)
            }
            image = ctx.person(over: image, layer: layer, matte: matte)
        }
        return Glitch.torn(image, k)
    }

    /// Colour channels pulled apart and horizontal bands shifted, more as k grows.
    static func torn(_ image: CIImage, _ k: CGFloat) -> CIImage {
        let extent = image.extent, wide = image.clampedToExtent()
        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, dx: CGFloat) -> CIImage {
            wide.transformed(by: CGAffineTransform(translationX: dx, y: 0)).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0)])
        }
        func maximum(_ a: CIImage, _ b: CIImage) -> CIImage {
            a.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: b])
        }
        let shift = 16 * k * (Bool.random() ? 1 : -1)
        var out = maximum(maximum(channel(1, 0, 0, dx: shift), channel(0, 1, 0, dx: 0)), channel(0, 0, 1, dx: -shift))
        if CGFloat.random(in: 0...1) < 0.25 + 0.75 * k {
            for _ in 0..<Int.random(in: 2...6) {
                let band = CGRect(x: extent.minX, y: .random(in: extent.minY...extent.maxY), width: extent.width, height: .random(in: 6...60))
                out = out.transformed(by: CGAffineTransform(translationX: .random(in: -100...100) * k, y: 0)).cropped(to: band).composited(over: out)
            }
        }
        return out.cropped(to: extent)
    }
}
