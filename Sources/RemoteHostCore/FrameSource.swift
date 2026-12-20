import CoreGraphics
import CoreMedia
import Foundation
import RemoteKit
import ScreenCaptureKit

public enum FrameSourceEvent: @unchecked Sendable {
    /// `captureTime` is on the host's monotonic clock, nanoseconds.
    case frame(CVPixelBuffer, captureTime: UInt64)
    case stopped(String)
}

/// Where frames come from. The session only knows this protocol, so tests can supply frames.
public protocol FrameSource: AnyObject {
    var displaySize: PixelSize { get async throws }
    func start(size: PixelSize, fps: Int, handler: @escaping @Sendable (FrameSourceEvent) -> Void) async throws
    func reconfigure(size: PixelSize, fps: Int) async throws
    func stop() async
}

public enum FrameSourceError: Error { case noDisplay }

/// Captures the main display with ScreenCaptureKit, scaled by the system to the requested size.
public final class ScreenFrameSource: NSObject, FrameSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "remotemac.capture", qos: .userInteractive)
    // Written from async callers, read on the capture queue.
    private let lock = NSLock()
    private var _stream: SCStream?
    private var _handler: (@Sendable (FrameSourceEvent) -> Void)?
    private var stream: SCStream? {
        get { lock.lock(); defer { lock.unlock() }; return _stream }
        set { lock.lock(); _stream = newValue; lock.unlock() }
    }
    private var handler: (@Sendable (FrameSourceEvent) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _handler }
        set { lock.lock(); _handler = newValue; lock.unlock() }
    }

    public override init() { super.init() }

    public var displaySize: PixelSize {
        get async throws {
            guard let mode = CGDisplayCopyDisplayMode(CGMainDisplayID()) else { throw FrameSourceError.noDisplay }
            return PixelSize(width: mode.pixelWidth, height: mode.pixelHeight)
        }
    }

    private func configuration(size: PixelSize, fps: Int) -> SCStreamConfiguration {
        let c = SCStreamConfiguration()
        c.width = size.width
        c.height = size.height
        c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(fps, 1)))
        c.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        c.queueDepth = 3
        c.showsCursor = true
        return c
    }

    public func start(size: PixelSize, fps: Int, handler: @escaping @Sendable (FrameSourceEvent) -> Void) async throws {
        let content = try await SCShareableContent.current
        let mainID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first else {
            throw FrameSourceError.noDisplay
        }
        self.handler = handler
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []),
                              configuration: configuration(size: size, fps: fps), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    public func reconfigure(size: PixelSize, fps: Int) async throws {
        try await stream?.updateConfiguration(configuration(size: size, fps: fps))
    }

    public func stop() async {
        let stream = self.stream
        self.stream = nil
        handler = nil
        try? await stream?.stopCapture()
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        // Idle and blank samples carry no new picture.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw), status != .complete {
            return
        }
        let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let captureTime = seconds.isFinite && seconds > 0 ? UInt64(seconds * 1_000_000_000) : clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        handler?(.frame(buffer, captureTime: captureTime))
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        handler?(.stopped(error.localizedDescription))
    }
}
