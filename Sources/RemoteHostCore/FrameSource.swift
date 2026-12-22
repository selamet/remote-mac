import AppKit
import CoreGraphics
import CoreMedia
import Foundation
import RemoteKit
import ScreenCaptureKit

public enum FrameSourceEvent: @unchecked Sendable {
    /// `captureTime` is on the host's monotonic clock, nanoseconds.
    case frame(CVPixelBuffer, captureTime: UInt64)
    /// The Mac's sound: interleaved stereo samples at 48 kHz.
    case audio([Float], captureTime: UInt64)
    case stopped(String)
}

/// One display with where it sits on the Mac's desktop, in points.
public struct HostDisplay: Equatable, Sendable {
    public let info: DisplayInfo
    public let bounds: CGRect

    public init(info: DisplayInfo, bounds: CGRect) {
        self.info = info
        self.bounds = bounds
    }
}

/// Where frames come from. The session only knows this protocol, so tests can supply frames.
public protocol FrameSource: AnyObject {
    var displaySize: PixelSize { get async throws }
    func start(size: PixelSize, fps: Int, handler: @escaping @Sendable (FrameSourceEvent) -> Void) async throws
    func reconfigure(size: PixelSize, fps: Int) async throws
    func stop() async
    /// Every display that can be shown. Empty when the source has only the one it shows.
    func displays() async -> [HostDisplay]
    /// The display the next `start` captures and `displaySize` describes.
    func select(display id: UInt32) async
    /// Blacks out the Mac's own screens, or shows them again, without changing what is streamed.
    func setCurtain(_ on: Bool) async
}

public extension FrameSource {
    func displays() async -> [HostDisplay] { [] }
    func select(display id: UInt32) async {}
    func setCurtain(_ on: Bool) async {}
}

public enum FrameSourceError: Error { case noDisplay }

/// Captures the main display with ScreenCaptureKit, scaled by the system to the requested size.
public final class ScreenFrameSource: NSObject, FrameSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "remotemac.capture", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "remotemac.capture.audio", qos: .userInitiated)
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

    private var _chosen: CGDirectDisplayID?
    /// The display being shown: the one chosen while it is still attached, else the main one.
    private var shownID: CGDirectDisplayID {
        lock.lock(); let chosen = _chosen; lock.unlock()
        if let chosen, Self.activeDisplays().contains(chosen) { return chosen }
        return CGMainDisplayID()
    }

    public override init() { super.init() }

    private static func activeDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    public func displays() async -> [HostDisplay] {
        let names = await MainActor.run {
            Dictionary(NSScreen.screens.compactMap { screen -> (CGDirectDisplayID, String)? in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
                return (number.uint32Value, screen.localizedName)
            }, uniquingKeysWith: { first, _ in first })
        }
        let mainID = CGMainDisplayID()
        return Self.activeDisplays().enumerated().compactMap { index, id in
            guard let mode = CGDisplayCopyDisplayMode(id) else { return nil }
            let info = DisplayInfo(id: id, name: names[id] ?? L("Display \(index + 1)"), width: UInt16(clamping: mode.pixelWidth),
                                   height: UInt16(clamping: mode.pixelHeight), isMain: id == mainID)
            return HostDisplay(info: info, bounds: CGDisplayBounds(id))
        }
    }

    public func select(display id: UInt32) async {
        lock.withLock { _chosen = id }
    }

    // Touched on the main actor only.
    private nonisolated(unsafe) var curtain: PrivacyCurtain?
    private var _curtainIDs: [CGWindowID] = []
    private var curtainIDs: [CGWindowID] {
        get { lock.withLock { _curtainIDs } }
        set { lock.withLock { _curtainIDs = newValue } }
    }

    public func setCurtain(_ on: Bool) async {
        let ids: [CGWindowID] = await MainActor.run {
            if self.curtain == nil { self.curtain = PrivacyCurtain() }
            if on { self.curtain?.draw() } else { self.curtain?.lift() }
            return self.curtain?.windowIDs ?? []
        }
        curtainIDs = ids
        guard let stream else { return }
        guard on else {
            if let content = try? await SCShareableContent.current, let filter = filter(in: content) {
                try? await stream.updateContentFilter(filter)
            }
            return
        }
        // The new windows take a moment to show up in the list; until the capture can leave
        // them out, the client would see only black.
        for _ in 0..<10 {
            if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
               Set(ids).isSubset(of: Set(content.windows.map(\.windowID))), let filter = filter(in: content),
               (try? await stream.updateContentFilter(filter)) != nil {
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        // Could not hide the curtain from the stream: a visible desktop beats a blind client.
        await MainActor.run { self.curtain?.lift() }
        curtainIDs = []
    }

    /// The shown display without the curtain's windows.
    private func filter(in content: SCShareableContent) -> SCContentFilter? {
        let id = shownID
        guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else { return nil }
        let hidden = Set(curtainIDs)
        return SCContentFilter(display: display, excludingWindows: content.windows.filter { hidden.contains($0.windowID) })
    }

    public var displaySize: PixelSize {
        get async throws {
            guard let mode = CGDisplayCopyDisplayMode(shownID) else { throw FrameSourceError.noDisplay }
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
        c.capturesAudio = true
        c.sampleRate = Int(AudioFormat.sampleRate)
        c.channelCount = AudioFormat.channels
        c.excludesCurrentProcessAudio = true
        return c
    }

    public func start(size: PixelSize, fps: Int, handler: @escaping @Sendable (FrameSourceEvent) -> Void) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let filter = filter(in: content) else { throw FrameSourceError.noDisplay }
        self.handler = handler
        let stream = SCStream(filter: filter,
                              configuration: configuration(size: size, fps: fps), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        // Sound is extra: a Mac that cannot deliver it still shares its screen.
        try? stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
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
        if type == .audio {
            guard let samples = AudioSamples.interleavedStereo(from: sample) else { return }
            let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let time = seconds.isFinite && seconds > 0 ? UInt64(seconds * 1_000_000_000) : clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            handler?(.audio(samples, captureTime: time))
            return
        }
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
