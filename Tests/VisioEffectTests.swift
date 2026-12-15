import CoreImage
import XCTest
@testable import VisioEffect
import Vision

final class GestureTests: XCTestCase {
    private let face = Face(eyes: CGPoint(x: 640, y: 420), mouth: CGPoint(x: 640, y: 340), eyeDistance: 60)
    private enum Thumb { case tucked, out, onIndexTip }
    private let memoryFile = FileManager.default.temporaryDirectory.appendingPathComponent("gestures-\(UUID().uuidString).plist")

    override func setUp() {
        GestureMemory.shared = GestureMemory(file: memoryFile)   // not the user's own calibration
        Motion.shared = Motion()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: memoryFile)
    }

    /// A synthetic hand, fingers pointing up, `palm` pixels from the wrist to the knuckles.
    private func hand(wrist: CGPoint, palm p: CGFloat = 110, extended: Set<String>, thumb: Thumb = .tucked) -> Hand {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: wrist.x + x * p, y: wrist.y + y * p) }
        var joints: [VNHumanHandPoseObservation.JointName: CGPoint] = [.wrist: wrist, .thumbCMC: at(-0.3, 0.25), .thumbMP: at(-0.55, 0.5)]
        let fingers: [(String, CGFloat, VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName)] = [
            ("index", -0.3, .indexMCP, .indexPIP, .indexTip), ("middle", -0.1, .middleMCP, .middlePIP, .middleTip),
            ("ring", 0.1, .ringMCP, .ringPIP, .ringTip), ("little", 0.3, .littleMCP, .littlePIP, .littleTip)]
        for (name, x, mcp, pip, tip) in fingers {
            joints[mcp] = at(x, 1)
            joints[pip] = at(x, 1.45)
            joints[tip] = extended.contains(name) ? at(x, 1.95) : at(x, 0.75)
        }
        switch thumb {
        case .tucked: joints[.thumbTip] = at(-0.2, 0.85)
        case .out: joints[.thumbTip] = at(-0.95, 0.85)
        case .onIndexTip: joints[.thumbTip] = joints[.indexTip]
        }
        return Hand(joints: joints)
    }

    /// Where the wrist goes so that the straight fingers at these offsets have their tips on `target`.
    private func wrist(tipsOf offsets: [CGFloat], at target: CGPoint, palm p: CGFloat = 110) -> CGPoint {
        CGPoint(x: target.x - offsets.reduce(0, +) / CGFloat(offsets.count) * p, y: target.y - 1.95 * p)
    }

    /// The hand turned around its wrist, counterclockwise: .pi / 2 points the fingers left.
    private func turned(_ hand: Hand, by angle: CGFloat) -> Hand {
        let w = hand[.wrist]!
        return Hand(joints: hand.joints.mapValues { p in
            CGPoint(x: w.x + (p.x - w.x) * cos(angle) - (p.y - w.y) * sin(angle), y: w.y + (p.x - w.x) * sin(angle) + (p.y - w.y) * cos(angle))
        })
    }

    private func recognized(_ hand: Hand, faceSeen: Bool = true) -> [Gesture] { recognized([hand], faceSeen: faceSeen) }

    private func recognized(_ hands: [Hand], faceSeen: Bool = true) -> [Gesture] {
        let size = CGSize(width: 1280, height: 720)
        let frame = CIImage(color: .gray).cropped(to: CGRect(origin: .zero, size: size))
        let observation = Observation(mask: nil, coverage: 0, person: nil, hands: hands, face: faceSeen ? face : nil)
        let ctx = FrameContext(frame: frame, observation: observation, plate: Plate(camera: "tests", size: size, renderer: CIContext()),
                               canvas: Canvas(size: size), t: 0, dt: 0)
        return Gesture.allCases.filter { $0.detect(ctx) != nil }
    }

    /// Feeds hand positions at 20 per second, as Vision would, and tells which moving gestures fire at the end.
    private func moved(seconds: Double, _ hands: (Double) -> [Hand]) -> [Gesture] {
        let size = CGSize(width: 1280, height: 720)
        Motion.shared = Motion()
        var t = 0.0
        while t <= seconds {
            Motion.shared.add(hands(t), at: t)
            t += 0.05
        }
        let frame = CIImage(color: .gray).cropped(to: CGRect(origin: .zero, size: size))
        let observation = Observation(mask: nil, coverage: 0, person: nil, hands: hands(seconds), face: face)
        let ctx = FrameContext(frame: frame, observation: observation, plate: Plate(camera: "tests", size: size, renderer: CIContext()),
                               canvas: Canvas(size: size), t: seconds, dt: 0)
        return [Gesture.swipe, .roll].filter { $0.detect(ctx) != nil }
    }

    func testMovingGestures() {
        let open = Set(["index", "middle", "ring", "little"])
        let quick = moved(seconds: 0.4) { [hand(wrist: CGPoint(x: 300 + 1500 * $0, y: 300), extended: open)] }
        XCTAssertEqual(quick, [.swipe])
        let slow = moved(seconds: 1.5) { [hand(wrist: CGPoint(x: 300 + 400 * $0, y: 300), extended: open)] }
        XCTAssertEqual(slow, [], "a hand drifting across is not a swipe")
        let up = moved(seconds: 0.4) { [hand(wrist: CGPoint(x: 600, y: 100 + 1200 * $0), extended: open)] }
        XCTAssertEqual(up, [], "raising a hand is not a swipe")

        let rolling = moved(seconds: 1.2) { t in
            let dy = 60 * sin(2 * .pi * 2.5 * t)
            return [self.hand(wrist: CGPoint(x: 560, y: 200 + dy), extended: []), self.hand(wrist: CGPoint(x: 680, y: 200 - dy), extended: [])]
        }
        XCTAssertEqual(rolling, [.roll])
        let still = moved(seconds: 1.2) { _ in
            [self.hand(wrist: CGPoint(x: 560, y: 260), extended: []), self.hand(wrist: CGPoint(x: 680, y: 200), extended: [])]
        }
        XCTAssertEqual(still, [], "two fists held still are not a roll")
    }

    /// Joined hands as Vision sees them under the chin: wrists out of the frame, a few fingertips per hand.
    func testJoinedHandsUnderTheChin() {
        let left = Hand(joints: [.indexTip: CGPoint(x: 632, y: 300), .middleTip: CGPoint(x: 636, y: 318), .littleTip: CGPoint(x: 620, y: 262),
                                 .littlePIP: CGPoint(x: 612, y: 200)])
        let right = Hand(joints: [.middleTip: CGPoint(x: 646, y: 316), .thumbTip: CGPoint(x: 650, y: 290)])
        XCTAssertEqual(recognized([left, right]), [.prayer])
        XCTAssertEqual(recognized([left, right], faceSeen: false), [], "under the chin means a face to be under")
        let low = Hand(joints: left.joints.mapValues { CGPoint(x: $0.x, y: $0.y - 260) })
        XCTAssertEqual(recognized([low, Hand(joints: right.joints.mapValues { CGPoint(x: $0.x, y: $0.y - 260) })]), [], "hands down at the belly")
    }

    func testEachPoseIsExactlyOneGesture() {
        let forehead = Gestures.forehead(face).center
        let all = Set(["index", "middle", "ring", "little"])
        // hush with the ring finger half bent: neither straight nor folded
        let hushWrist = wrist(tipsOf: [-0.3], at: CGPoint(x: face.mouth.x, y: face.mouth.y + 40))
        var joints = hand(wrist: hushWrist, extended: ["index"]).joints
        joints[.ringTip] = CGPoint(x: hushWrist.x + 0.1 * 110, y: hushWrist.y + 1.63 * 110)
        let loose = Hand(joints: joints)
        let poses: [(Gesture, Hand)] = [
            (.twoFingers, hand(wrist: wrist(tipsOf: [-0.3, -0.1], at: forehead), extended: ["index", "middle"])),
            (.threeFingers, hand(wrist: wrist(tipsOf: [-0.3, -0.1, 0.1], at: forehead), extended: ["index", "middle", "ring"])),
            (.fist, hand(wrist: CGPoint(x: 900, y: 380), extended: [])),
            (.palm, hand(wrist: CGPoint(x: 900, y: 200), palm: 90, extended: all)),
            (.gun, hand(wrist: CGPoint(x: 950, y: 200), extended: ["index"], thumb: .out)),
            (.ok, hand(wrist: CGPoint(x: 950, y: 200), extended: ["middle", "ring", "little"], thumb: .onIndexTip)),
            (.hush, hand(wrist: wrist(tipsOf: [-0.3], at: face.mouth), extended: ["index"])),
            (.hush, hand(wrist: wrist(tipsOf: [-0.3], at: CGPoint(x: face.mouth.x, y: face.mouth.y + 75)), extended: ["index"])),
            (.hush, loose),
            (.headInHand, hand(wrist: CGPoint(x: forehead.x + 11, y: forehead.y - 55), extended: all)),
            (.headInHand, hand(wrist: CGPoint(x: forehead.x + 11, y: forehead.y - 55), extended: [])),
        ]
        for (gesture, pose) in poses {
            XCTAssertEqual(recognized(pose), [gesture], gesture.label)
        }
        let left = hand(wrist: CGPoint(x: 300, y: 200), palm: 130, extended: all), right = hand(wrist: CGPoint(x: 950, y: 200), palm: 130, extended: all)
        XCTAssertEqual(recognized([left, right]), [.twoPalms], "two open hands, even big ones, are not one palm")
    }

    func testHandUnderTheChin() {
        // the wrist is out of frame: the base of the thumb stands in for it
        var joints = hand(wrist: wrist(tipsOf: [-0.3], at: face.mouth), extended: ["index"]).joints
        joints[.wrist] = nil
        XCTAssertEqual(recognized(Hand(joints: joints)), [.hush])
        // a gun held sideways under the nose: the index crosses the mouth but points left, not up
        let sideways = CGPoint(x: face.mouth.x + 194, y: face.mouth.y + 3)
        XCTAssertEqual(recognized(turned(hand(wrist: sideways, extended: ["index"], thumb: .out), by: .pi / 2)), [.gun])
        XCTAssertEqual(recognized(turned(hand(wrist: sideways, extended: ["index"]), by: .pi / 2)), [], "pointing sideways is no hush")
    }

    func testCalibratedGestureIsRecognizedTheUsersWay() throws {
        let lazyGun = hand(wrist: CGPoint(x: 950, y: 200), extended: ["index"])   // thumb tucked: the rule only sees pointing
        let ordinary = hand(wrist: CGPoint(x: 700, y: 150), extended: [], thumb: .out)
        XCTAssertEqual(recognized(lazyGun), [])
        GestureMemory.shared.save([.gun: [try XCTUnwrap(Gestures.describe(lazyGun, face))],
                                   .none: [try XCTUnwrap(Gestures.describe(ordinary, face))]])
        XCTAssertEqual(recognized(lazyGun), [.gun])
        XCTAssertEqual(recognized(hand(wrist: CGPoint(x: 330, y: 215), extended: ["index"])), [.gun], "the other hand, a bit off")
        XCTAssertEqual(recognized(ordinary), [], "an ordinary move stays ordinary")
        XCTAssertEqual(recognized(hand(wrist: CGPoint(x: 950, y: 200), extended: ["index", "middle", "ring", "little"], thumb: .out)), [.palm],
                       "other gestures still work")
        XCTAssertNotNil(GestureMemory(file: memoryFile).examples[.gun], "kept on disk")
    }

    func testLookalikesDoNotTrigger() {
        let forehead = Gestures.forehead(face).center
        let twoUp: Set<String> = ["index", "middle"]
        XCTAssertEqual(recognized(hand(wrist: wrist(tipsOf: [-0.3, -0.1], at: CGPoint(x: 200, y: 600)), extended: twoUp)), [], "two fingers away from the head")
        XCTAssertEqual(recognized(hand(wrist: wrist(tipsOf: [-0.3, -0.1], at: forehead), extended: twoUp), faceSeen: false), [], "face not seen")
        XCTAssertEqual(recognized(hand(wrist: wrist(tipsOf: [-0.3, -0.1], at: forehead), extended: ["index"])), [], "index only on the forehead")
        XCTAssertEqual(recognized(hand(wrist: CGPoint(x: 900, y: 100), extended: [])), [], "fist under the chin")
        XCTAssertEqual(recognized(hand(wrist: CGPoint(x: 900, y: 200), palm: 70, extended: ["index", "middle", "ring", "little"], thumb: .out)),
                       [], "open hand far behind the face: a wave from the back")
        XCTAssertEqual(recognized(hand(wrist: CGPoint(x: 950, y: 200), extended: ["index"])), [], "pointing")
    }
}

final class PlateTests: XCTestCase {
    private let size = CGSize(width: 1280, height: 720)
    private let renderer = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    private func scene() -> CIImage {
        // a textured room: random noise, blurred into blobs
        CIFilter(name: "CIRandomGenerator")!.outputImage!.cropped(to: CGRect(origin: .zero, size: size))
            .applyingGaussianBlur(sigma: 6).cropped(to: CGRect(origin: .zero, size: size))
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 4]).applyingFilter("CIColorClamp")
    }

    private func pixels(_ image: CIImage) -> [Float] {
        var out = [Float](repeating: 0, count: 160 * 90 * 4)
        renderer.render(image.transformed(by: CGAffineTransform(scaleX: 0.125, y: 0.125)), toBitmap: &out, rowBytes: 160 * 16,
                        bounds: CGRect(x: 0, y: 0, width: 160, height: 90), format: .RGBAf, colorSpace: nil)
        return out
    }

    /// Mean difference, borders ignored, or only inside `rect` (output pixels).
    private func error(_ a: CIImage, _ b: CIImage, in rect: CGRect? = nil) -> Float {
        let x = pixels(a), y = pixels(b)
        var sum: Float = 0, n: Float = 0
        let rows = rect.map { Int($0.minY / 8)..<Int($0.maxY / 8) } ?? 10..<80, cols = rect.map { Int($0.minX / 8)..<Int($0.maxX / 8) } ?? 10..<150
        for row in rows { for col in cols { for c in 0..<3 {
            let i = (row * 160 + col) * 4 + c
            sum += abs(x[i] - y[i]); n += 1
        } } }
        return sum / n
    }

    func testCalibrationThenFollowsCameraAndLight() throws {
        let camera = "tests-\(UUID().uuidString)"
        let plate = Plate(camera: camera, size: size, renderer: renderer)
        defer { try? FileManager.default.removeItem(at: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VisioEffect/decor-\(camera.replacingOccurrences(of: "-", with: "-")).bgra")) }
        XCTAssertTrue(plate.calibrating)
        let room = scene()
        let black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        for _ in 0..<60 { plate.update(frame: black, coverage: 0, hole: nil) }
        XCTAssertTrue(plate.calibrating, "black frames must not be captured")
        for _ in 0..<(Plate.settle + Plate.average) { plate.update(frame: room, coverage: 0, hole: nil) }
        XCTAssertFalse(plate.calibrating)

        // the laptop lid moved (12 px right, 20 px up) and the room got 13 % darker (brighter would clip, as a real webcam does)
        let moved = room.clampedToExtent().transformed(by: CGAffineTransform(translationX: 12, y: 20)).cropped(to: room.extent).multiplied(0.87)
        // someone sits in the middle: the plate must be matched around them
        let body = CGRect(x: 440, y: 0, width: 400, height: 560)
        let hole = CIImage(color: .white).cropped(to: body.insetBy(dx: -30, dy: -30))
            .composited(over: CIImage(color: .black).cropped(to: room.extent))
        let withPerson = CIImage(color: CIColor(red: 0.9, green: 0.6, blue: 0.5)).cropped(to: body).composited(over: moved)
        let before = error(try XCTUnwrap(plate.current), moved)
        for _ in 0..<90 { plate.update(frame: withPerson, coverage: 0.3, hole: hole) }
        let after = error(try XCTUnwrap(plate.current), moved)
        XCTAssertLessThan(after, before * 0.25, "before \(before), after \(after)")
    }

    func testTheRoomStaysUpToDate() throws {
        let camera = "tests-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(at: Plate.folder.appendingPathComponent("decor-\(camera).bgra")) }
        let plate = Plate(camera: camera, size: size, renderer: renderer)
        let first = scene()
        for _ in 0..<(Plate.settle + Plate.average) { plate.update(frame: first, coverage: 0, hole: nil) }
        XCTAssertFalse(plate.calibrating)

        // while you sit there, the room changes around you (another room entirely, to make it obvious)
        let changed = first.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -size.width, y: 0))
        let body = CGRect(x: 440, y: 0, width: 400, height: 560), around = body.insetBy(dx: -30, dy: -30)
        let hole = CIImage(color: .white).cropped(to: around).composited(over: CIImage(color: .black).cropped(to: changed.extent))
        let pink = CIImage(color: CIColor(red: 0.9, green: 0.6, blue: 0.5)).cropped(to: body)
        let withPerson = pink.composited(over: changed)
        for _ in 0..<30 { plate.update(frame: withPerson, coverage: 0.3, hole: hole) }
        let left = CGRect(x: 80, y: 80, width: 300, height: 560)
        XCTAssertLessThan(error(try XCTUnwrap(plate.current), changed, in: left), 0.02, "what is seen is learnt")
        XCTAssertNotNil(plate.behindAge, "the part behind you is from before")

        // the segmentation misses you for a frame: you must not end up in the room
        let behind = body.insetBy(dx: 40, dy: 40)
        let hidden = error(try XCTUnwrap(plate.current), pink.composited(over: changed), in: behind)
        plate.update(frame: withPerson, coverage: 0, hole: nil)
        XCTAssertGreaterThan(error(try XCTUnwrap(plate.current), pink.composited(over: changed), in: behind), hidden * 0.95)

        // you leave: the whole room is learnt again, and kept as the new reference
        for _ in 0..<(Plate.settle + Plate.average + 5) { plate.update(frame: changed, coverage: 0, hole: nil) }
        XCTAssertLessThan(error(try XCTUnwrap(plate.current), changed), 0.02)
        XCTAssertLessThan(error(try XCTUnwrap(plate.base), changed), 0.02, "renewed")
        XCTAssertNil(plate.behindAge)
        XCTAssertNotNil(try? Data(contentsOf: Plate.folder.appendingPathComponent("decor-\(camera).bgra")), "kept for next time")
    }
}

final class EffectTests: XCTestCase {
    private let size = CGSize(width: 1280, height: 720)
    private let renderer = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private let roomColor = SIMD3<Float>(0.2, 0.4, 0.3), personColor = SIMD3<Float>(0.9, 0.6, 0.5)
    private let body = CGRect(x: 480, y: 0, width: 320, height: 520)

    private func mean(_ image: CIImage, in rect: CGRect) -> SIMD3<Float> {
        var px = [Float](repeating: 0, count: 4)
        let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: rect)])
        renderer.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return SIMD3(px[0], px[1], px[2])
    }

    /// A green room with a pink person in the middle, and a background calibrated without them.
    private func scene() throws -> (frame: CIImage, observation: Observation, plate: Plate) {
        let camera = "tests-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(at: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VisioEffect/decor-\(camera).bgra")) }
        let extent = CGRect(origin: .zero, size: size)
        let room = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.3)).cropped(to: extent)
        let plate = Plate(camera: camera, size: size, renderer: renderer)
        for _ in 0..<(Plate.settle + Plate.average) { plate.update(frame: room, coverage: 0, hole: nil) }
        XCTAssertFalse(plate.calibrating)
        let frame = CIImage(color: CIColor(red: 0.9, green: 0.6, blue: 0.5)).cropped(to: body).composited(over: room)
        let mask = CIImage(color: .white).cropped(to: body).composited(over: CIImage(color: .black).cropped(to: extent))
        let person = Person(x: body.midX, y: body.midY, top: body.maxY, bottom: body.minY)
        return (frame, Observation(mask: mask, coverage: 0.18, person: person, hands: [], face: nil), plate)
    }

    func testEveryVanishStyleHidesYouThenBringsYouBack() throws {
        let (frame, observation, plate) = try scene()
        let inside = body.insetBy(dx: 60, dy: 60)
        var t = 0.0
        for style in Vanish.styles {
            let canvas = Canvas(size: size)
            func step(trigger: Bool = false) -> SIMD3<Float> {
                canvas.clear()
                let ctx = FrameContext(frame: frame, observation: observation, plate: plate, canvas: canvas, t: t, dt: 1 / 30)
                if trigger { style.trigger(ctx) }
                let out = canvas.composite(over: style.render(frame, ctx))
                t += 1 / 30
                let m = mean(out, in: inside)
                XCTAssertTrue(m.x.isFinite)
                return m
            }
            func run(_ seconds: Double) -> SIMD3<Float> { (0..<Int(seconds * 30)).map { _ in step() }.last! }

            XCTAssertLessThan(simd_length(step() - personColor), 0.02, "\(style.name): visible at first")
            _ = step(trigger: true)
            XCTAssertLessThan(simd_length(run(style.leaveDuration + 1.8) - roomColor), 0.02, "\(style.name): only the room shows")
            _ = step(trigger: true)
            XCTAssertLessThan(simd_length(run(style.comeDuration + 1.8) - personColor), 0.02, "\(style.name): back")
        }
    }

    func testOtherEffectsRunAndSettle() throws {
        let (frame, observation, plate) = try scene()
        for effect in [Aura(), FingerGun()] as [Effect] {
            let canvas = Canvas(size: size)
            for i in 0..<150 {
                canvas.clear()
                let ctx = FrameContext(frame: frame, observation: observation, plate: plate, canvas: canvas, t: Double(i) / 30, dt: 1 / 30)
                if i == 1 { effect.trigger(ctx) }
                let m = mean(canvas.composite(over: effect.render(frame, ctx)), in: body)
                XCTAssertTrue(m.x.isFinite, effect.name)
                if i == 149 { XCTAssertLessThan(simd_length(m - mean(frame, in: body)), 0.02, "\(effect.name) leaves nothing behind") }
            }
        }
    }

    func testAutopilotPlaysTheRecordingInsteadOfYou() throws {
        let (_, observation, plate) = try scene()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("autopilot-\(UUID().uuidString).plist")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let pilot = Autopilot(file: file, length: 4), canvas = Canvas(size: size)
        let extent = CGRect(origin: .zero, size: size), corner = CGRect(x: 0, y: 0, width: 64, height: 64)
        var t = 0.0
        func step(_ frame: CIImage, trigger: Bool = false) -> SIMD3<Float> {
            let ctx = FrameContext(frame: frame, observation: observation, plate: plate, canvas: canvas, t: t, dt: 1 / 30)
            if trigger { pilot.trigger(ctx) }
            t += 1 / 30
            return mean(pilot.render(frame, ctx), in: corner)
        }
        // recording: you, listening (grey levels going up and down)
        pilot.record()
        for i in 0..<130 {
            let v = 0.3 + 0.4 * abs(sin(Double(i) / 20))
            _ = step(CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: extent))
        }
        pilot.flush()
        XCTAssertTrue(pilot.isReady)
        XCTAssertNil(pilot.recordingLeft)

        // during the call you are gone: the live frame is red, the output must stay grey
        let gone = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: extent)
        for _ in 0..<45 { _ = step(gone) }
        _ = step(gone, trigger: true)
        var previous: Float?
        for i in 0..<600 {
            let m = step(gone)
            guard i > 30 else { continue }
            XCTAssertLessThan(abs(m.x - m.y), 0.05, "frame \(i) shows the recording, not the live picture")
            if let previous { XCTAssertLessThan(abs(m.y - previous), 0.04, "frame \(i): no cut") }
            previous = m.y
        }
        _ = step(gone, trigger: true)
        var last = SIMD3<Float>()
        for _ in 0..<30 { last = step(gone) }
        XCTAssertGreaterThan(last.x - last.y, 0.9, "back to the live picture")

        let reloaded = Autopilot(file: file, length: 4)
        reloaded.flush()
        XCTAssertTrue(reloaded.isReady, "the recording is kept on disk")
    }

    /// Turned off mid-effect, then on again: nothing is left frozen, mirrored, recording or gone.
    func testAnEffectTurnedOffStartsAfresh() throws {
        let (frame, observation, plate) = try scene()
        let extent = CGRect(origin: .zero, size: size), corner = CGRect(x: 0, y: 0, width: 64, height: 64)
        let blue = CIImage(color: .blue).cropped(to: extent)
        let ctx = FrameContext(frame: frame, observation: observation, plate: plate, canvas: Canvas(size: size), t: 0, dt: 1 / 30)

        let freeze = Freeze()
        _ = freeze.render(frame, ctx)
        freeze.trigger(ctx)
        XCTAssertGreaterThan(mean(freeze.render(blue, ctx), in: corner).y, 0.3, "frozen on the room")
        freeze.reset()
        XCTAssertEqual(mean(freeze.render(blue, ctx), in: corner).z, 1, accuracy: 0.01, "live again")

        let flip = Flip(), upside = Upside()
        flip.trigger(ctx)
        upside.trigger(ctx)
        flip.reset()
        upside.reset()
        XCTAssertNil(flip.turn(size))
        XCTAssertNil(upside.turn(size))

        let pilot = Autopilot(file: FileManager.default.temporaryDirectory.appendingPathComponent("autopilot-\(UUID().uuidString).plist"))
        pilot.record()
        XCTAssertNotNil(pilot.recordingLeft)
        pilot.reset()
        XCTAssertNil(pilot.recordingLeft, "no recording left hanging")

        Vanish.styles[0].trigger(ctx)
        XCTAssertTrue(Vanish.away)
        Vanish.reappear()
        XCTAssertFalse(Vanish.away)
    }

    func testOffAirScreenComesAndGoes() throws {
        let (frame, observation, plate) = try scene()
        let ctx = FrameContext(frame: frame, observation: observation, plate: plate, canvas: Canvas(size: size), t: 0, dt: 1 / 30)
        let offAir = OffAir()
        offAir.ready = Card(id: 7, emoji: "🦆", title: String(repeating: "Un titre bien trop long ", count: 8), line: "")
        XCTAssertNil(offAir.picture(at: 0))
        offAir.trigger(ctx)
        XCTAssertEqual(offAir.shown?.id, 7)
        let picture = try XCTUnwrap(offAir.picture(at: 1234.5))
        XCTAssertEqual(picture.extent.size, size)
        // the long title stays on the card: the bars beside it are plain
        let top = mean(picture, in: CGRect(x: 190, y: 400, width: 40, height: 20)), title = mean(picture, in: CGRect(x: 190, y: 290, width: 40, height: 20))
        XCTAssertLessThan(simd_length(top - title), 0.02)
        offAir.trigger(ctx)
        XCTAssertNil(offAir.picture(at: 0), "back on air")
    }

    func testOffAirScreensSurviveTheTripToTheCamera() {
        let cards = [Card(id: 3, emoji: "🕊️", title: "« Là »", line: "")]
        XCTAssertEqual(Card.decode(Card.encode(cards)), cards)
        XCTAssertNil(Card.decode("[]"))
        XCTAssertNil(Card.decode("n'importe quoi"))
    }

    func testFreezeShowsAPictureFromBeforeTheGesture() throws {
        let (_, observation, plate) = try scene()
        let freeze = Freeze(), canvas = Canvas(size: size)
        func gray(_ v: CGFloat) -> CIImage { CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: CGRect(origin: .zero, size: size)) }
        var shown: [Float] = []
        for i in 0..<120 {
            let ctx = FrameContext(frame: gray(CGFloat(i) / 200), observation: observation, plate: plate, canvas: canvas, t: Double(i) / 30, dt: 1 / 30)
            if i == 60 || i == 100 { freeze.trigger(ctx) }
            shown.append(mean(freeze.render(gray(CGFloat(i) / 200), ctx), in: CGRect(x: 0, y: 0, width: 64, height: 64)).x)
        }
        XCTAssertEqual(shown[59], 59 / 200, accuracy: 0.01, "live before")
        XCTAssertEqual(shown[70], shown[90], accuracy: 0.002, "frozen")
        XCTAssertLessThan(shown[70], 0.15, "a picture from more than a second before the gesture")
        XCTAssertEqual(shown[110], 110 / 200, accuracy: 0.01, "live again")
    }
}
