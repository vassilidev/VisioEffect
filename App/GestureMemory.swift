// The poses the user showed while calibrating their gestures. A gesture they showed is also recognized
// when a hand looks more like their own examples of it than like anything else they showed,
// including the ordinary moves they made (scratching the nose, touching the face…).
import CoreGraphics
import Foundation

final class GestureMemory {
    static var shared = GestureMemory(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("VisioEffect/gestures.plist"))
    // ponytail: a fixed distance, guessed from synthetic hands; tune it with real calibrations if gestures fire too often or not enough
    static var radius: Float = 1.5

    private(set) var examples: [Gesture: [[Float]]] = [:]   // .none: ordinary moves
    private let file: URL

    init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file), let saved = try? PropertyListDecoder().decode([String: [[Float]]].self, from: data) {
            examples = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in Gesture(rawValue: key).map { ($0, value) } })
        }
    }

    var isEmpty: Bool { examples.isEmpty }

    func save(_ learned: [Gesture: [[Float]]]) {
        examples = learned
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? PropertyListEncoder().encode(Dictionary(uniqueKeysWithValues: learned.map { ($0.rawValue, $1) })).write(to: file)
    }

    func match(_ gesture: Gesture, _ ctx: FrameContext) -> CGPoint? {
        guard gesture != .none, examples[gesture] != nil else { return nil }
        let points = ctx.hands.compactMap { hand -> CGPoint? in
            guard let description = Gestures.describe(hand, ctx.face), nearest(description, hands: ctx.hands.count) == gesture else { return nil }
            return Gestures.palmCenter(hand)
        }
        guard points.count >= gesture.hands else { return nil }
        return CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count), y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
    }

    private func nearest(_ description: [Float], hands: Int) -> Gesture? {
        var best: (gesture: Gesture, distance: Float)?
        for (gesture, list) in examples where gesture.hands <= hands {
            for example in list {
                let d = zip(description, example).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
                if d < best?.distance ?? .infinity { best = (gesture, d) }
            }
        }
        guard let best, best.distance < GestureMemory.radius else { return nil }
        return best.gesture
    }
}
