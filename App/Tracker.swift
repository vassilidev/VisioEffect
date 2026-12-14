// Apple Vision on every frame: person mask, hands, and the face when a hand is up.
// All positions are output pixels with Core Image orientation (origin bottom-left).
import CoreImage
import Vision

struct Hand {
    let joints: [VNHumanHandPoseObservation.JointName: CGPoint]
    subscript(_ joint: VNHumanHandPoseObservation.JointName) -> CGPoint? { joints[joint] }
}

struct Face {
    let eyes: CGPoint
    let mouth: CGPoint
    let eyeDistance: CGFloat
}

struct Person {
    let x: CGFloat, y: CGFloat, top: CGFloat, bottom: CGFloat
    var center: CGPoint { CGPoint(x: x, y: (top + bottom) / 2) }
}

struct Observation {
    let mask: CIImage?          // person probability in the red channel, output size
    let coverage: Double        // share of the frame covered by the person
    let person: Person?
    let hands: [Hand]
    let face: Face?
}

final class Tracker {
    private let sequence = VNSequenceRequestHandler()
    private let segmentation = VNGeneratePersonSegmentationRequest()
    private let handPose = VNDetectHumanHandPoseRequest()
    private let faces = VNDetectFaceLandmarksRequest()
    private var face: Face?
    private var faceTime = -Double.infinity

    init() {
        segmentation.qualityLevel = .balanced
        segmentation.outputPixelFormat = kCVPixelFormatType_OneComponent8
        handPose.maximumHandCount = 2
    }

    func track(_ pixelBuffer: CVPixelBuffer, size: CGSize, time: Double) -> Observation {
        try? sequence.perform([segmentation, handPose], on: pixelBuffer, orientation: .up)
        let hands = (handPose.results ?? []).compactMap { hand(from: $0, size: size) }
        // the face only matters for gestures near the head; it is often hidden by the hand, so keep it two seconds
        if !hands.isEmpty {
            try? sequence.perform([faces], on: pixelBuffer, orientation: .up)
            if let found = faces.results?.first.flatMap({ face(from: $0, size: size) }) {
                face = found
                faceTime = time
            }
        }
        var mask: CIImage?
        var coverage = 0.0
        var person: Person?
        if let maskBuffer = segmentation.results?.first?.pixelBuffer {
            let image = CIImage(cvPixelBuffer: maskBuffer, options: [.colorSpace: NSNull()])
            mask = image.transformed(by: CGAffineTransform(scaleX: size.width / image.extent.width, y: size.height / image.extent.height))
            (coverage, person) = stats(maskBuffer, size: size)
        }
        return Observation(mask: mask, coverage: coverage, person: person, hands: hands,
                           face: time - faceTime < 2 ? face : nil)
    }

    private func hand(from observation: VNHumanHandPoseObservation, size: CGSize) -> Hand? {
        guard let points = try? observation.recognizedPoints(.all) else { return nil }
        var joints: [VNHumanHandPoseObservation.JointName: CGPoint] = [:]
        for (name, point) in points where point.confidence > 0.3 {
            joints[name] = CGPoint(x: point.location.x * size.width, y: point.location.y * size.height)
        }
        return joints.isEmpty ? nil : Hand(joints: joints)
    }

    private func face(from observation: VNFaceObservation, size: CGSize) -> Face? {
        func center(_ region: VNFaceLandmarkRegion2D?) -> CGPoint? {
            guard let points = region?.pointsInImage(imageSize: size), !points.isEmpty else { return nil }
            return CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                           y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
        }
        let box = VNImageRectForNormalizedRect(observation.boundingBox, Int(size.width), Int(size.height))
        let left = center(observation.landmarks?.leftEye) ?? CGPoint(x: box.minX + box.width * 0.3, y: box.minY + box.height * 0.65)
        let right = center(observation.landmarks?.rightEye) ?? CGPoint(x: box.minX + box.width * 0.7, y: box.minY + box.height * 0.65)
        let mouth = center(observation.landmarks?.outerLips) ?? CGPoint(x: box.midX, y: box.minY + box.height * 0.25)
        return Face(eyes: CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2), mouth: mouth,
                    eyeDistance: hypot(left.x - right.x, left.y - right.y))
    }

    /// Coverage and extent of the person, read from the 8-bit mask (rows top to bottom).
    private func stats(_ buffer: CVPixelBuffer, size: CGSize) -> (Double, Person?) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return (0, nil) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), stride = CVPixelBufferGetBytesPerRow(buffer)
        var count = 0, sumX = 0, sumY = 0, minRow = h, maxRow = -1
        for row in Swift.stride(from: 0, to: h, by: 2) {
            let line = base + row * stride
            for col in Swift.stride(from: 0, to: w, by: 2) where line[col] > 127 {
                count += 1
                sumX += col
                sumY += row
                minRow = min(minRow, row)
                maxRow = max(maxRow, row)
            }
        }
        let samples = ((h + 1) / 2) * ((w + 1) / 2)
        let coverage = Double(count) / Double(samples)
        guard coverage > 0.01 else { return (coverage, nil) }
        let sx = size.width / CGFloat(w), sy = size.height / CGFloat(h)
        let flip = { (row: CGFloat) in size.height - row * sy }
        return (coverage, Person(x: CGFloat(sumX) / CGFloat(count) * sx, y: flip(CGFloat(sumY) / CGFloat(count)),
                                 top: flip(CGFloat(minRow)), bottom: flip(CGFloat(maxRow))))
    }
}
