// Hand gestures. Each returns where it happens (output pixels), or nil.
// None of them is one of the macOS Reactions (thumbs, heart, V sign, horns), which would add balloons and such.
import CoreGraphics
import Vision

enum Gesture: String, CaseIterable, Identifiable {
    case none, twoFingers, threeFingers, headInHand, fist, palm, twoPalms, prayer, gun, ok, hush

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: "Aucun (bouton Tester)"
        case .twoFingers: "Deux doigts sur le front"
        case .threeFingers: "Trois doigts sur le front"
        case .headInHand: "Main sur le front, tête lourde"
        case .fist: "Poing levé"
        case .palm: "Paume vers la caméra"
        case .twoPalms: "Deux mains ouvertes"
        case .prayer: "Mains jointes devant la poitrine"
        case .gun: "Pistolet avec les doigts"
        case .ok: "Signe OK"
        case .hush: "Chut, index sur la bouche"
        }
    }

    var hands: Int { [.twoPalms, .prayer].contains(self) ? 2 : 1 }

    /// The built-in rule, or the user's own way of doing it if they calibrated their gestures.
    func detect(_ ctx: FrameContext) -> CGPoint? {
        rule(ctx) ?? GestureMemory.shared.match(self, ctx)
    }

    private func rule(_ ctx: FrameContext) -> CGPoint? {
        switch self {
        case .none: nil
        case .twoFingers: Gestures.fingersOnForehead(ctx, count: 2)
        case .threeFingers: Gestures.fingersOnForehead(ctx, count: 3)
        case .headInHand: Gestures.headInHand(ctx)
        case .fist: Gestures.raisedFist(ctx)
        case .palm: Gestures.palm(ctx)
        case .twoPalms: Gestures.twoPalms(ctx)
        case .prayer: Gestures.prayer(ctx)
        case .gun: Gestures.gun(ctx)
        case .ok: Gestures.ok(ctx)
        case .hush: Gestures.hush(ctx)
        }
    }
}

enum Gestures {
    /// Tip-to-wrist over middle-joint-to-wrist distance: above `extended` a finger is straight, below `curled` it is folded.
    static var extended: CGFloat = 1.2
    static var curled: CGFloat = 1.05
    /// Forehead = eyes + (eyes - mouth) × foreheadUp; the fingertips must be within `reach` eye distances of it.
    static var foreheadUp: CGFloat = 0.6
    static var reach: CGFloat = 1.3
    /// The palm (wrist to middle knuckle) must look this many eye distances long: held about as close as the face, or closer.
    static var palmSize: CGFloat = 1.4

    /// The wrist, or the base of the thumb right next to it when the wrist is out of frame (a hand held under the chin).
    static func wrist(_ hand: Hand) -> CGPoint? { hand[.wrist] ?? hand[.thumbCMC] }

    /// Index, middle, ring, little.
    static func fingerRatios(_ hand: Hand) -> [CGFloat]? {
        guard let wrist = wrist(hand) else { return nil }
        let fingers: [(VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName)] =
            [(.indexTip, .indexPIP), (.middleTip, .middlePIP), (.ringTip, .ringPIP), (.littleTip, .littlePIP)]
        var ratios: [CGFloat] = []
        for (tip, pip) in fingers {
            guard let t = hand[tip], let p = hand[pip] else { return nil }
            let d = distance(p, wrist)
            guard d > 1 else { return nil }
            ratios.append(distance(t, wrist) / d)
        }
        return ratios
    }

    /// Which fingers (index, middle, ring, little) are straight (true), folded (false) or neither (nil).
    static func fingers(_ hand: Hand) -> [Bool?]? {
        fingerRatios(hand)?.map { $0 > extended ? true : $0 < curled ? false : nil }
    }

    static func palmLength(_ hand: Hand) -> CGFloat? {
        guard let wrist = wrist(hand), let knuckle = hand[.middleMCP] ?? hand[.indexMCP] else { return nil }
        return distance(wrist, knuckle)
    }

    /// The thumb sticks out from the side of the hand.
    static func thumbOut(_ hand: Hand) -> Bool {
        guard let tip = hand[.thumbTip], let knuckle = hand[.indexMCP], let palm = palmLength(hand) else { return false }
        return distance(tip, knuckle) > 0.45 * palm
    }

    static func forehead(_ face: Face) -> (center: CGPoint, radius: CGFloat) {
        let up = CGPoint(x: face.eyes.x - face.mouth.x, y: face.eyes.y - face.mouth.y)
        return (CGPoint(x: face.eyes.x + up.x * foreheadUp, y: face.eyes.y + up.y * foreheadUp), face.eyeDistance * reach)
    }

    /// The first `count` fingers straight, the others folded, fingertips on the forehead.
    static func fingersOnForehead(_ ctx: FrameContext, count: Int) -> CGPoint? {
        guard let face = ctx.face else { return nil }
        let zone = forehead(face)
        let tips: [VNHumanHandPoseObservation.JointName] = [.indexTip, .middleTip, .ringTip]
        for hand in ctx.hands {
            guard let f = fingers(hand), f.indices.allSatisfy({ f[$0] == ($0 < count) }) else { continue }
            let points = tips.prefix(count).compactMap { hand[$0] }
            guard points.count == count else { continue }
            let tip = CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(count), y: points.map(\.y).reduce(0, +) / CGFloat(count))
            if distance(tip, zone.center) < zone.radius { return tip }
        }
        return nil
    }

    static func palmCenter(_ hand: Hand) -> CGPoint? {
        guard let wrist = wrist(hand), let knuckle = hand[.middleMCP] ?? hand[.indexMCP] else { return nil }
        return CGPoint(x: (wrist.x + knuckle.x) / 2, y: (wrist.y + knuckle.y) / 2)
    }

    private static func palmOnForehead(_ hand: Hand, _ face: Face?) -> Bool {
        guard let face, let center = palmCenter(hand) else { return false }
        let zone = forehead(face)
        return distance(center, zone.center) < zone.radius * 1.3
    }

    /// The head resting in the hand like at the back of the class: the palm on the forehead, the fingers however they like.
    static func headInHand(_ ctx: FrameContext) -> CGPoint? {
        ctx.hands.first { palmOnForehead($0, ctx.face) }.flatMap(palmCenter)
    }

    /// Hands not resting on the forehead, for the other gestures.
    private static func free(_ ctx: FrameContext) -> [Hand] { ctx.hands.filter { !palmOnForehead($0, ctx.face) } }

    /// Index straight, the other three not straight and at least two of them clearly folded.
    private static func indexOnly(_ f: [Bool?]) -> Bool {
        f[0] == true && !f[1...].contains(true) && f[1...].filter { $0 == false }.count >= 2
    }

    private static func thumbOnIndex(_ hand: Hand) -> Bool {
        guard let thumb = hand[.thumbTip], let index = hand[.indexTip], let palm = palmLength(hand) else { return false }
        return distance(thumb, index) < 0.4 * palm
    }

    /// No finger straight and at least three folded, the fist above the chin (or in the top half of the frame when the face is not seen).
    static func raisedFist(_ ctx: FrameContext) -> CGPoint? {
        for hand in free(ctx) {
            guard let f = fingers(hand), !f.contains(true), f.filter({ $0 == false }).count >= 3,
                  let a = hand[.indexMCP], let b = hand[.littleMCP] else { continue }
            let center = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            if center.y > ctx.face.map({ $0.mouth.y - 0.5 * $0.eyeDistance }) ?? ctx.size.height / 2 { return center }
        }
        return nil
    }

    /// Hands open with the fingers up.
    private static func openHands(_ ctx: FrameContext) -> [Hand] {
        free(ctx).filter { hand in
            guard let f = fingers(hand), !f.contains(false), f.filter({ $0 == true }).count >= 3, !thumbOnIndex(hand),
                  let wrist = wrist(hand), let knuckle = hand[.middleMCP] else { return false }
            return knuckle.y > wrist.y
        }
    }

    /// One open hand, held at least as close to the camera as the face (so a small wave in the distance does not count).
    static func palm(_ ctx: FrameContext) -> CGPoint? {
        let open = openHands(ctx)
        guard open.count == 1, let knuckle = open[0][.middleMCP], let length = palmLength(open[0]) else { return nil }
        return length > ctx.face.map({ $0.eyeDistance * palmSize }) ?? ctx.size.height * 0.17 ? knuckle : nil
    }

    /// Both hands open, fingers up, apart (joined, they are the prayer).
    static func twoPalms(_ ctx: FrameContext) -> CGPoint? {
        let open = openHands(ctx)
        let knuckles = open.compactMap { $0[.middleMCP] }
        guard knuckles.count == 2, let palm = open.compactMap(palmLength).max(), distance(knuckles[0], knuckles[1]) > 1.5 * palm else { return nil }
        return CGPoint(x: (knuckles[0].x + knuckles[1].x) / 2, y: (knuckles[0].y + knuckles[1].y) / 2)
    }

    /// Palms pressed together, fingers up, in front of the chest: both hands close together, below the mouth,
    /// in line with the face.
    static func prayer(_ ctx: FrameContext) -> CGPoint? {
        let hands = free(ctx)
        guard hands.count == 2, let a = palmCenter(hands[0]), let b = palmCenter(hands[1]),
              let palm = hands.compactMap(palmLength).max(), distance(a, b) < 0.9 * palm else { return nil }
        for hand in hands {
            guard let wrist = wrist(hand), let tip = hand[.middleTip] ?? hand[.indexTip], tip.y > wrist.y + 0.5 * palm else { return nil }
        }
        let center = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        if let face = ctx.face, center.y > face.mouth.y || abs(center.x - face.eyes.x) > 2 * face.eyeDistance { return nil }
        return center
    }

    /// How far the mouth is from the straight index (its last two joints), in pixels.
    private static func indexToMouth(_ hand: Hand, _ face: Face) -> CGFloat? {
        guard let tip = hand[.indexTip], let pip = hand[.indexPIP] else { return nil }
        let ab = CGPoint(x: tip.x - pip.x, y: tip.y - pip.y), length = ab.x * ab.x + ab.y * ab.y
        let k = length > 0 ? max(0, min(1, ((face.mouth.x - pip.x) * ab.x + (face.mouth.y - pip.y) * ab.y) / length)) : 0
        return distance(face.mouth, CGPoint(x: pip.x + k * ab.x, y: pip.y + k * ab.y))
    }

    /// The index points up the face (within 60°), like a finger on the lips; a gun points sideways or at the camera.
    private static func indexUp(_ hand: Hand, _ face: Face) -> Bool {
        guard let tip = hand[.indexTip], let pip = hand[.indexPIP] else { return false }
        let up = CGPoint(x: face.eyes.x - face.mouth.x, y: face.eyes.y - face.mouth.y), dir = CGPoint(x: tip.x - pip.x, y: tip.y - pip.y)
        return dir.x * up.x + dir.y * up.y > 0.5 * hypot(dir.x, dir.y) * hypot(up.x, up.y)
    }

    /// Index straight, thumb up, the other fingers folded; not a finger raised to the lips. Returns the index tip.
    static func gun(_ ctx: FrameContext) -> CGPoint? {
        for hand in free(ctx) {
            guard let f = fingers(hand), indexOnly(f), thumbOut(hand), let tip = hand[.indexTip] else { continue }
            if let face = ctx.face, let d = indexToMouth(hand, face), d < face.eyeDistance * 1.2, indexUp(hand, face) { continue }
            return tip
        }
        return nil
    }

    /// Thumb and index tips touching, the other three fingers up.
    static func ok(_ ctx: FrameContext) -> CGPoint? {
        for hand in free(ctx) {
            guard let f = fingers(hand), !f[1...].contains(false), f[1...].filter({ $0 == true }).count >= 2, thumbOnIndex(hand),
                  let thumb = hand[.thumbTip], let index = hand[.indexTip] else { continue }
            return CGPoint(x: (thumb.x + index.x) / 2, y: (thumb.y + index.y) / 2)
        }
        return nil
    }

    /// The index straight up across the lips (its tip often by the nose), no other finger straight.
    static func hush(_ ctx: FrameContext) -> CGPoint? {
        guard let face = ctx.face else { return nil }
        for hand in ctx.hands {
            guard let f = fingers(hand), f[0] == true, !f[1...].contains(true), f[1...].contains(false), indexUp(hand, face),
                  let tip = hand[.indexTip], let d = indexToMouth(hand, face), d < face.eyeDistance * 0.9 else { continue }
            return tip
        }
        return nil
    }

    /// A hand's shape and its place around the face, in eye distances, for comparing it with the user's examples.
    /// Left and right are folded together so either hand works.
    static func describe(_ hand: Hand, _ face: Face?) -> [Float]? {
        guard let face, let ratios = fingerRatios(hand), let palm = palmLength(hand), palm > 1, let center = palmCenter(hand),
              let thumb = hand[.thumbTip], let indexTip = hand[.indexTip], let indexMCP = hand[.indexMCP] else { return nil }
        let e = face.eyeDistance
        func spot(_ p: CGPoint) -> [CGFloat] { [abs(p.x - face.eyes.x) / e, (p.y - face.eyes.y) / e] }
        let shape = ratios.map { 3 * $0 } + [2 * distance(thumb, indexMCP) / palm, 2 * distance(thumb, indexTip) / palm, palm / e]
        return (shape + spot(center) + spot(indexTip)).map(Float.init)
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
}
