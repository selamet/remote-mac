import RemoteKit

public enum StreamGeometry {
    /// Largest size with the display's aspect ratio that fits inside `client`, never larger than
    /// the display, with even dimensions and a floor of roughly 320x200.
    public static func fit(display: PixelSize, into client: PixelSize) -> PixelSize {
        let dw = Double(max(display.width, 2)), dh = Double(max(display.height, 2))
        var scale = min(Double(client.width) / dw, Double(client.height) / dh)
        scale = max(scale, 320 / dw, 200 / dh)
        scale = min(scale, 1)
        func even(_ v: Double) -> Int { max(2, Int(v.rounded(.down)) & ~1) }
        return PixelSize(width: even(dw * scale + 0.0001), height: even(dh * scale + 0.0001))
    }
}

public struct EncoderSettings: Equatable, Sendable {
    public var size: PixelSize
    public var fps: Int
    /// VideoToolbox's low-latency rate control is fast only up to about 1920x1200; above that the
    /// regular rate control (still real time, no reordering) has much lower encode latency.
    public var lowLatencyRateControl: Bool
    public var averageBitRate: Int

    public static func make(size: PixelSize, fps: Int) -> EncoderSettings {
        let pixels = size.width * size.height
        return EncoderSettings(size: size, fps: fps,
                               lowLatencyRateControl: pixels <= 1920 * 1200,
                               averageBitRate: min(max(pixels * fps / 8, 4_000_000), 40_000_000))
    }
}

/// Turns what the client asked for and the quality it chose into what is captured and encoded.
public enum StreamProfile {
    public static func plan(display: PixelSize, requested: PixelSize, fps: Int, quality: StreamQuality)
        -> (size: PixelSize, fps: Int, settings: EncoderSettings) {
        let full = StreamGeometry.fit(display: display, into: requested)
        switch quality {
        case .balanced:
            return (full, fps, EncoderSettings.make(size: full, fps: fps))
        case .sharp:
            // The bitrate of the full frame rate, spent on half the frames.
            let rate = min(fps, 30)
            var settings = EncoderSettings.make(size: full, fps: rate)
            settings.averageBitRate = EncoderSettings.make(size: full, fps: fps).averageBitRate
            return (full, rate, settings)
        case .smooth:
            let size = scaled(full, by: 0.75, display: display)
            return (size, fps, EncoderSettings.make(size: size, fps: fps))
        case .saver:
            let size = scaled(full, by: 0.6, display: display)
            let rate = min(fps, 30)
            var settings = EncoderSettings.make(size: size, fps: rate)
            settings.averageBitRate = max(size.width * size.height * rate / 16, 1_000_000)
            return (size, rate, settings)
        }
    }

    private static func scaled(_ size: PixelSize, by factor: Double, display: PixelSize) -> PixelSize {
        StreamGeometry.fit(display: display, into: PixelSize(width: Int((Double(size.width) * factor).rounded()),
                                                              height: Int((Double(size.height) * factor).rounded())))
    }
}
