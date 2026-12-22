import CoreImage
import Foundation
import Testing
@testable import RemoteControlCore

/// Paints the modules as an image, the way a camera would see the terminal, and reads it back.
private func decoded(_ qr: TerminalQR) -> String? {
    let scale = 8
    let side = qr.modules.count * scale
    var pixels = [UInt8](repeating: 255, count: side * side)
    for (y, row) in qr.modules.enumerated() {
        for (x, dark) in row.enumerated() where dark {
            for dy in 0..<scale { for dx in 0..<scale { pixels[(y * scale + dy) * side + x * scale + dx] = 0 } }
        }
    }
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
    return (detector?.features(in: CIImage(cgImage: image)).first as? CIQRCodeFeature)?.messageString
}

/// What a phone sees of the coloured lines: each cell is an upper half in the foreground colour and a lower half
/// in the background colour.
private func decodedColour(_ lines: [String], side: Int) -> String? {
    let gray: [Int: UInt8] = [231: 255, 234: 28, 30: 100, 23: 70]
    var rows: [[UInt8]] = []
    for line in lines {
        var fg: UInt8 = 255, bg: UInt8 = 255
        var upper: [UInt8] = [], lower: [UInt8] = []
        var rest = Substring(line)
        while let ch = rest.first {
            if ch == "\u{1B}", let end = rest.firstIndex(of: "m") {
                let codes = rest[rest.index(rest.startIndex, offsetBy: 2)..<end].split(separator: ";").compactMap { Int($0) }
                var i = 0
                while i < codes.count {
                    if (codes[i] == 38 || codes[i] == 48), i + 2 < codes.count {
                        let value = gray[codes[i + 2]] ?? 128
                        if codes[i] == 38 { fg = value } else { bg = value }
                        i += 3
                    } else { i += 1 }
                }
                rest = rest[rest.index(after: end)...]
                continue
            }
            if ch == "▀" { upper.append(fg); lower.append(bg) }
            rest = rest.dropFirst()
        }
        rows += [upper, lower]
    }
    rows = Array(rows.prefix(side))
    let scale = 8
    var pixels = [UInt8](repeating: 255, count: side * scale * side * scale)
    for (y, row) in rows.enumerated() {
        for (x, value) in row.enumerated() {
            for dy in 0..<scale { for dx in 0..<scale { pixels[(y * scale + dy) * side * scale + x * scale + dx] = value } }
        }
    }
    let width = side * scale
    let image = CGImage(width: width, height: width, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                        provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false,
                        intent: .defaultIntent)!
    let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
    return (detector?.features(in: CIImage(cgImage: image)).first as? CIQRCodeFeature)?.messageString
}

@Suite struct TerminalQRTests {
    let link = "remotemac://pair?n=mini.local&a=192.168.1.20&k=ABCD-EFGH-IJKL-MNOP-QRST-UVWX-YZ23-4567-ABCD-EFGH-IJKL-MNOP-QR"

    @Test func theDrawnCodeReadsBackAsTheLink() throws {
        let qr = try #require(TerminalQR(link))
        #expect(decoded(qr) == link)
    }

    @Test func theCodeIsSquareWithALightBorder() throws {
        let qr = try #require(TerminalQR(link))
        let side = qr.modules.count
        #expect(qr.modules.allSatisfy { $0.count == side })
        for edge in 0..<TerminalQR.quietZone {
            #expect(!qr.modules[edge].contains(true))
            #expect(!qr.modules[side - 1 - edge].contains(true))
            #expect(qr.modules.allSatisfy { !$0[edge] && !$0[side - 1 - edge] })
        }
        // The finder pattern starts right inside the border.
        #expect(qr.modules[TerminalQR.quietZone][TerminalQR.quietZone])
    }

    @Test func twoRowsOfModulesShareALine() throws {
        let qr = try #require(TerminalQR(link))
        let lines = qr.lines(color: false)
        #expect(lines.count == (qr.modules.count + 1) / 2)
        #expect(lines.allSatisfy { $0.count == qr.modules.count })
        #expect(lines.joined().allSatisfy { " ▀▄█".contains($0) })
    }

    @Test func inColourEachLineResetsAfter() throws {
        let lines = try #require(TerminalQR(link)?.lines(color: true))
        #expect(lines.allSatisfy { $0.hasSuffix("\u{1B}[0m") })
    }

    @Test func theColouredCodeStillReadsBackAsACameraWouldSeeIt() throws {
        let qr = try #require(TerminalQR(link))
        #expect(decodedColour(qr.lines(color: true), side: qr.modules.count) == link)
    }

    @Test func theCornerSquaresAreTealAndTheDataDark() throws {
        let qr = try #require(TerminalQR(link))
        let pad = TerminalQR.quietZone
        #expect(qr.role(row: pad, column: pad) == .eyeRing)
        #expect(qr.role(row: pad + 3, column: pad + 3) == .eyeCore)
        #expect(qr.role(row: pad + 1, column: pad + 1) == .light)
        #expect(qr.role(row: 0, column: 0) == .light)
        let joined = qr.lines(color: true).joined()
        #expect(joined.contains("38;5;\(TerminalQR.Role.eyeRing.code);") && joined.contains(";5;\(TerminalQR.Role.data.code)"))
    }
}
