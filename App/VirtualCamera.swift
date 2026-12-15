// Talks to the "VisioEffect" camera extension through CoreMediaIO:
// pushes frames into its sink stream, reads whether a call is watching, hands over the off-air screens.
import CoreMediaIO
import CoreVideo
import Foundation

final class VirtualCamera {
    private var device: CMIOObjectID = 0
    private var sinkStream: CMIOStreamID = 0
    private var queue: CMSimpleQueue?

    /// The camera exists (extension installed and enabled).
    var isInstalled: Bool { findDevice() }

    /// A call (Meet, Zoom, Teams…) is reading the VisioEffect camera.
    var isWatched: Bool {
        guard findDevice() else { return false }
        var address = address(fourCC("watc"))
        var size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        var value: Unmanaged<CFString>?
        guard CMIOObjectGetPropertyData(device, &address, 0, nil, size, &used, &value) == noErr,
              let string = value?.takeRetainedValue() else { return false }
        return (string as String) == "1"
    }

    /// The screens the camera shows while the app is closed. False if it could not take them (not installed, or an older one).
    func setCards(_ cards: String) -> Bool {
        guard findDevice() else { return false }
        var address = address(fourCC("card"))
        guard CMIOObjectHasProperty(device, &address) else { return false }
        return withUnsafePointer(to: cards as CFString) {
            CMIOObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<CFString>.size), $0) == noErr
        }
    }

    func start() -> Bool {
        guard queue == nil, findDevice(), sinkStream != 0 else { return queue != nil }
        var unmanaged: Unmanaged<CMSimpleQueue>?
        let status = CMIOStreamCopyBufferQueue(sinkStream, { _, _, _ in }, nil, &unmanaged)
        guard status == noErr, let unmanaged else { return false }
        queue = unmanaged.takeRetainedValue()
        guard CMIODeviceStartStream(device, sinkStream) == noErr else {
            queue = nil
            return false
        }
        return true
    }

    func stop() {
        guard queue != nil else { return }
        CMIODeviceStopStream(device, sinkStream)
        queue = nil
    }

    func send(_ pixelBuffer: CVPixelBuffer) {
        guard let queue, CMSimpleQueueGetCount(queue) < CMSimpleQueueGetCapacity(queue) else { return }
        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, dataReady: true,
                                           makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
                                           sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        CMSimpleQueueEnqueue(queue, element: Unmanaged.passRetained(sample).toOpaque())
    }

    // MARK: CoreMediaIO lookups

    @discardableResult
    private func findDevice() -> Bool {
        if device != 0, name(of: device) == "VisioEffect" { return true }
        device = 0
        sinkStream = 0
        queue = nil
        for id in objects(CMIOObjectID(kCMIOObjectSystemObject), CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        where name(of: id) == "VisioEffect" {
            device = id
            let streams = objects(id, CMIOObjectPropertySelector(kCMIODevicePropertyStreams))
            sinkStream = streams.count == 2 ? streams[1] : 0   // the extension adds the source first, then the sink
            return true
        }
        return false
    }

    private func objects(_ owner: CMIOObjectID, _ selector: CMIOObjectPropertySelector) -> [CMIOObjectID] {
        var address = address(selector)
        var size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(owner, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        guard CMIOObjectGetPropertyData(owner, &address, 0, nil, size, &used, &ids) == noErr else { return [] }
        return ids
    }

    private func name(of object: CMIOObjectID) -> String? {
        var address = address(CMIOObjectPropertySelector(kCMIOObjectPropertyName))
        var value: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(object, &address, 0, nil, size, &used, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private func address(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: selector,
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private func fourCC(_ code: String) -> CMIOObjectPropertySelector {
        code.utf8.reduce(0) { $0 << 8 | CMIOObjectPropertySelector($1) }
    }
}
