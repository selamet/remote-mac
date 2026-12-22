import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// A QR code drawn with text: two rows of modules per line with half blocks, dark on a light background so
/// phone cameras read it on dark and light terminals alike. In colour its corner squares are teal.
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

    /// What a module is, for drawing it in colour.
    public enum Role: Equatable, Sendable {
        case light, data, eyeRing, eyeCore

        /// Its 256-colour code: white paper, near-black data, the corner squares in the app's teal.
        public var code: Int {
            switch self {
            case .light: 231
            case .data: 234
            case .eyeRing: 30
            case .eyeCore: 23
            }
        }
    }

    public func role(row: Int, column: Int) -> Role {
        guard row < modules.count, column < modules[row].count, modules[row][column] else { return .light }
        let pad = Self.quietZone, far = modules.count - pad - 7
        for (top, left) in [(pad, pad), (pad, far), (far, pad)] {
            let y = row - top, x = column - left
            guard (0..<7).contains(y), (0..<7).contains(x) else { continue }
            return (2...4).contains(y) && (2...4).contains(x) ? .eyeCore : .eyeRing
        }
        return .data
    }

    /// The code as lines of text, two rows of modules per line. With `color`, every cell is an upper half block
    /// drawn in the top module's colour over the bottom module's colour, so the code brings its own white paper
    /// and teal corners. Without, the characters alone, for a terminal that already draws dark on light.
    public func lines(color: Bool) -> [String] {
        var out: [String] = []
        var row = 0
        while row < modules.count {
            let top = modules[row]
            let bottom = row + 1 < modules.count ? modules[row + 1] : [Bool](repeating: false, count: top.count)
            var line = ""
            if color {
                var current: (Int, Int)?
                for column in top.indices {
                    let pair = (role(row: row, column: column).code, role(row: row + 1, column: column).code)
                    if current.map({ $0 != pair }) ?? true {
                        line += "\u{1B}[38;5;\(pair.0);48;5;\(pair.1)m"
                        current = pair
                    }
                    line += "▀"
                }
                out.append(line + "\u{1B}[0m")
            } else {
                for (upper, lower) in zip(top, bottom) {
                    switch (upper, lower) {
                    case (true, true): line += "█"
                    case (true, false): line += "▀"
                    case (false, true): line += "▄"
                    case (false, false): line += " "
                    }
                }
                out.append(line)
            }
            row += 2
        }
        return out
    }
}
