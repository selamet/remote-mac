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

    @Test func inColourEachLineIsBlackOnWhiteAndResetsAfter() throws {
        let line = try #require(TerminalQR(link)?.lines(color: true).first)
        #expect(line.hasPrefix("\u{1B}[30;107m"))
        #expect(line.hasSuffix("\u{1B}[0m"))
    }
}
