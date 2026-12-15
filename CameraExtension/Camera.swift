// The "VisioEffect" camera that Meet, Zoom or Teams see.
// The app pushes its frames into a sink stream; they are forwarded to the source stream that calls read.
// While no frame arrives (app closed), callers get a placeholder.
// The app pushes BGRA; calls get 4:2:0 YUV like a real webcam, the only format Mac Catalyst apps (WhatsApp) accept.
// A custom device property ('watc') tells the app whether a call is reading the camera,
// so the app only turns the real webcam on when needed. Another one ('card') receives the user's off-air screens.
import CoreGraphics
import CoreMediaIO
import CoreText
import Foundation
import IOKit.audio
import VideoToolbox

let width: Int32 = 1280, height: Int32 = 720, fps: Int32 = 30
// Announced at 60 fps: macOS only adds its own video effects (blur, Studio Light, reactions) to cameras that can run
// at 30 fps or less, and those effects break the vanishing (in Chrome they even stall every frame). Frames still come at 30.
let announcedFPS: Int32 = 60
let watchingProperty = CMIOExtensionProperty(rawValue: "4cc_watc_glob_0000")
let cardsProperty = CMIOExtensionProperty(rawValue: "4cc_card_glob_0000")

final class CameraProvider: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private var device: CameraDevice!

    override init() {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: nil)
        device = CameraDevice()
        do {
            try provider.addDevice(device.device)
        } catch {
            fatalError("VisioEffect camera: \(error)")
        }
    }

    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}

    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let props = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) { props.manufacturer = "VisioEffect" }
        return props
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}
}

final class CameraDevice: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    private var source: Stream!
    private var sink: Stream!
    private let queue = DispatchQueue(label: "VisioEffect.camera", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var placeholders: [CMSampleBuffer] = []
    private var format: CMVideoFormatDescription!      // BGRA: what the app pushes
    private var yuvFormat: CMVideoFormatDescription!   // 420v: what calls read
    private var transfer: VTPixelTransferSession?
    private var yuvPool: CVPixelBufferPool?
    private var lastFrame: UInt64 = 0
    private var sinkClient: CMIOExtensionClient?
    private var sinking = false
    private(set) var watching = false

    override init() {
        super.init()
        device = CMIOExtensionDevice(localizedName: "VisioEffect", deviceID: UUID(uuidString: "6B1F1C0E-6E2A-4F4B-9C55-0A1B2C3D4E5F")!,
                                     legacyDeviceID: nil, source: self)
        CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: kCVPixelFormatType_32BGRA,
                                       width: width, height: height, extensions: nil, formatDescriptionOut: &format)
        CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                       width: width, height: height, extensions: nil, formatDescriptionOut: &yuvFormat)
        VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &transfer)
        let yuv = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey: width,
                   kCVPixelBufferHeightKey: height, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, yuv, &yuvPool)
        let duration = CMTime(value: 1, timescale: announcedFPS)
        let streamFormat = CMIOExtensionStreamFormat(formatDescription: format, maxFrameDuration: duration,
                                                     minFrameDuration: duration, validFrameDurations: nil)
        let callFormat = CMIOExtensionStreamFormat(formatDescription: yuvFormat, maxFrameDuration: duration,
                                                   minFrameDuration: duration, validFrameDurations: nil)
        source = Stream(name: "VisioEffect", id: UUID(uuidString: "6B1F1C0E-6E2A-4F4B-9C55-0A1B2C3D4E60")!,
                        direction: .source, format: callFormat, owner: self)
        sink = Stream(name: "VisioEffect.sink", id: UUID(uuidString: "6B1F1C0E-6E2A-4F4B-9C55-0A1B2C3D4E61")!,
                      direction: .sink, format: streamFormat, owner: self)
        do {
            try device.addStream(source.stream)
            try device.addStream(sink.stream)
        } catch {
            fatalError("VisioEffect camera: \(error)")
        }
        placeholders = makePlaceholders()
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel, watchingProperty, cardsProperty] }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let props = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) { props.transportType = kIOAudioDeviceTransportTypeVirtual }
        if properties.contains(.deviceModel) { props.model = "VisioEffect" }
        if properties.contains(watchingProperty) {
            props.setPropertyState(watchingState, forProperty: watchingProperty)
        }
        if properties.contains(cardsProperty) {
            props.setPropertyState(CMIOExtensionPropertyState<AnyObject>(value: cards as NSString), forProperty: cardsProperty)
        }
        return props
    }

    private var cards: String { UserDefaults.standard.string(forKey: "cards") ?? "" }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {
        guard let new = deviceProperties.propertiesDictionary[cardsProperty]?.value as? String, new != cards,
              new.utf8.count < 100_000, Card.decode(new) != nil else { return }
        UserDefaults.standard.set(new, forKey: "cards")
        queue.async { [self] in placeholders = makePlaceholders() }
    }

    // MARK: source: what calls read

    func startSource() {
        queue.async { [self] in
            watching = true
            notifyWatching()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / Double(fps))
            timer.setEventHandler { [weak self] in self?.sendPlaceholderIfIdle() }
            timer.resume()
            self.timer = timer
        }
    }

    func stopSource() {
        queue.async { [self] in
            watching = false
            notifyWatching()
            timer?.cancel()
            timer = nil
        }
    }

    private var watchingState: CMIOExtensionPropertyState<AnyObject> {
        CMIOExtensionPropertyState<AnyObject>(value: (watching ? "1" : "0") as NSString)
    }

    private func notifyWatching() {
        device.notifyPropertiesChanged([watchingProperty: watchingState])
    }

    private func sendPlaceholderIfIdle() {
        let now = mach_absolute_time()
        guard !placeholders.isEmpty, nanoseconds(now - lastFrame) > 500_000_000 else { return }
        let placeholder = placeholders[Int(Double(nanoseconds(now)) / 1e9 / Placeholder.beat) % placeholders.count]
        // a fresh timestamp each time: Chrome drops frames that repeat the previous one's
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: fps),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var stamped: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: placeholder, sampleTimingEntryCount: 1,
                                              sampleTimingArray: &timing, sampleBufferOut: &stamped)
        guard let stamped else { return }
        source.stream.send(stamped, discontinuity: [], hostTimeInNanoseconds: nanoseconds(now))
    }

    // MARK: sink: what the app pushes

    func authorizeSink(_ client: CMIOExtensionClient) {
        queue.async { [self] in sinkClient = client }
    }

    func startSink() {
        queue.async { [self] in
            guard let client = sinkClient else { return }
            sinking = true
            consume(from: client)
        }
    }

    func stopSink() {
        queue.async { [self] in sinking = false }
    }

    private func consume(from client: CMIOExtensionClient) {
        guard sinking else { return }
        sink.stream.consumeSampleBuffer(from: client) { [weak self] buffer, sequence, _, _, _ in
            guard let self else { return }
            self.queue.async {
                if let buffer {
                    let now = mach_absolute_time()
                    self.lastFrame = now
                    if self.watching, let yuv = self.toYUV(buffer) {
                        self.source.stream.send(yuv, discontinuity: [], hostTimeInNanoseconds: nanoseconds(now))
                    }
                    self.sink.stream.notifyScheduledOutputChanged(
                        CMIOExtensionScheduledOutput(sequenceNumber: sequence, hostTimeInNanoseconds: nanoseconds(now)))
                    self.consume(from: client)
                } else {
                    // nothing queued yet: poll again shortly instead of spinning
                    self.queue.asyncAfter(deadline: .now() + .milliseconds(5)) { self.consume(from: client) }
                }
            }
        }
    }

    /// The same frame in 4:2:0 YUV, same timing.
    private func toYUV(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard let transfer, let yuvPool, let bgra = CMSampleBufferGetImageBuffer(sample) else { return nil }
        var yuv: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, yuvPool, &yuv)
        guard let yuv, VTPixelTransferSessionTransferImage(transfer, from: bgra, to: yuv) == noErr else { return nil }
        var timing = CMSampleTimingInfo()
        CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)
        var description: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: yuv, formatDescriptionOut: &description)
        guard let description else { return nil }
        var out: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: yuv, formatDescription: description,
                                                 sampleTiming: &timing, sampleBufferOut: &out)
        return out
    }

    // MARK: placeholder

    private func makePlaceholders() -> [CMSampleBuffer] {
        let card = (Card.decode(cards) ?? Card.defaults).randomElement()!
        return Placeholder.bounce.indices.compactMap { makePlaceholder(card, frame: $0).flatMap(toYUV) }
    }

    private func makePlaceholder(_ card: Card, frame: Int) -> CMSampleBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferCreate(kCFAllocatorDefault, Int(width), Int(height), kCVPixelFormatType_32BGRA, attrs, &pixelBuffer)
        guard let pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer), width: Int(width), height: Int(height),
                               bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            Placeholder.draw(ctx, width: CGFloat(width), height: CGFloat(height), card: card, frame: frame)
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: fps), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, dataReady: true,
                                           makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
                                           sampleTiming: &timing, sampleBufferOut: &sample)
        return sample
    }
}

final class Stream: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private let format: CMIOExtensionStreamFormat
    private unowned let owner: CameraDevice
    private let direction: CMIOExtensionStream.Direction

    init(name: String, id: UUID, direction: CMIOExtensionStream.Direction, format: CMIOExtensionStreamFormat, owner: CameraDevice) {
        self.format = format
        self.owner = owner
        self.direction = direction
        super.init()
        stream = CMIOExtensionStream(localizedName: name, streamID: id, direction: direction, clockType: .hostTime, source: self)
    }

    var formats: [CMIOExtensionStreamFormat] { [format] }

    var availableProperties: Set<CMIOExtensionProperty> {
        var props: Set<CMIOExtensionProperty> = [.streamActiveFormatIndex, .streamFrameDuration]
        if direction == .sink {
            props.formUnion([.streamSinkBufferQueueSize, .streamSinkBuffersRequiredForStartup,
                             .streamSinkBufferUnderrunCount, .streamSinkEndOfData])
        }
        return props
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let props = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { props.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { props.frameDuration = CMTime(value: 1, timescale: announcedFPS) }
        if properties.contains(.streamSinkBufferQueueSize) { props.sinkBufferQueueSize = 1 }
        if properties.contains(.streamSinkBuffersRequiredForStartup) { props.sinkBuffersRequiredForStartup = 1 }
        return props
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        if direction == .sink { owner.authorizeSink(client) }
        return true
    }

    func startStream() throws {
        direction == .source ? owner.startSource() : owner.startSink()
    }

    func stopStream() throws {
        direction == .source ? owner.stopSource() : owner.stopSink()
    }
}

private var timebase: mach_timebase_info_data_t = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return info
}()

func nanoseconds(_ ticks: UInt64) -> UInt64 {
    ticks * UInt64(timebase.numer) / UInt64(timebase.denom)
}
