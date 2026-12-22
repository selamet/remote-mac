import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// A QR code drawn with text: two rows of modules per line with half blocks, dark on a light background so
/// phone cameras read it on dark and light terminals alike.
public struct TerminalQR: Equatable, Sendable {
    /// `true` is a dark module. Includes the quiet zone.
    public let modules: [[Bool]]

    /// Modules of light border on each side; the standard asks for four, two is enough on a screen.
    public static let quietZone = 2

    public init?(_ text: String) {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        CIContext(options: [.useSoftwareRenderer: true]).render(
            image, toBitmap: &pixels, rowBytes: width * 4, bounds: image.extent, format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB())
        var grid = (0..<height).map { y in (0..<width).map { x in pixels[(y * width + x) * 4] < 128 } }
        // The generator adds a one-module margin of its own; drop it so the quiet zone is exactly ours.
        while let first = grid.first, !first.contains(true) { grid.removeFirst() }
        while let last = grid.last, !last.contains(true) { grid.removeLast() }
        while grid.allSatisfy({ $0.first == false }) { grid = grid.map { Array($0.dropFirst()) } }
        while grid.allSatisfy({ $0.last == false }) { grid = grid.map { Array($0.dropLast()) } }
        let pad = Self.quietZone
        let side = (grid.first?.count ?? 0) + pad * 2
        let blank = [Bool](repeating: false, count: side)
        modules = Array(repeating: blank, count: pad)
            + grid.map { Array(repeating: false, count: pad) + $0 + Array(repeating: false, count: pad) }
            + Array(repeating: blank, count: pad)
    }

    /// The code as lines of text. With `color`, each line sets black on white itself; without, the
    /// characters alone, for a terminal that already draws dark on light.
    public func lines(color: Bool) -> [String] {
        var out: [String] = []
        var row = 0
        while row < modules.count {
            let top = modules[row]
            let bottom = row + 1 < modules.count ? modules[row + 1] : [Bool](repeating: false, count: top.count)
            var line = ""
            for (upper, lower) in zip(top, bottom) {
                switch (upper, lower) {
                case (true, true): line += "█"
                case (true, false): line += "▀"
                case (false, true): line += "▄"
                case (false, false): line += " "
                }
            }
            out.append(color ? "\u{1B}[30;107m" + line + "\u{1B}[0m" : line)
            row += 2
        }
        return out
    }
}
