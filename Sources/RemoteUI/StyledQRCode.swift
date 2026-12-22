import CoreImage
import RemoteKit
import SwiftUI

/// The dark and light squares of a QR code, without the quiet zone.
public struct QRMatrix: Equatable, Sendable {
    public let side: Int
    /// Row by row from the top left; true is dark.
    public let modules: [Bool]

    /// Uses the highest error correction so a logo can cover the middle.
    public init?(text: String) {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("H", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let width = Int(output.extent.width), height = Int(output.extent.height)
        guard width > 0, width == height else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height)
        CIContext(options: [.useSoftwareRenderer: true]).render(
            output, toBitmap: &pixels, rowBytes: width, bounds: output.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        let dark = pixels.map { $0 < 128 }
        // The generator may add a light border; keep only the code itself.
        let rows = (0..<height).filter { y in (0..<width).contains { dark[y * width + $0] } }
        let columns = (0..<width).filter { x in (0..<height).contains { dark[$0 * width + x] } }
        guard let top = rows.first, let bottom = rows.last, let left = columns.first, let right = columns.last,
              bottom - top == right - left else { return nil }
        side = right - left + 1
        var modules: [Bool] = []
        modules.reserveCapacity(side * side)
        // Core Image may hand rows over bottom first. The corner without a marker is the bottom
        // right one, so a marker at the right end of the first row means the rows are top first.
        let markerAtFirstRowEnd = (0..<7).allSatisfy { dark[top * width + right - $0] }
            && (1..<6).allSatisfy { !dark[(top + 1) * width + right - $0] }
        let flipped = !markerAtFirstRowEnd
        for y in 0..<side {
            let sourceY = flipped ? bottom - y : top + y
            for x in 0..<side { modules.append(dark[sourceY * width + left + x]) }
        }
        self.modules = modules
    }

    public subscript(x: Int, y: Int) -> Bool { modules[y * side + x] }

    /// True inside the three 7x7 corner markers.
    public func isFinder(_ x: Int, _ y: Int) -> Bool {
        (x < 7 && y < 7) || (x >= side - 7 && y < 7) || (x < 7 && y >= side - 7)
    }
}

/// A QR code in the app's look: round dots, rounded corner markers and the logo in the middle.
public struct StyledQRCode: View {
    private let matrix: QRMatrix?

    public init(_ text: String) {
        matrix = QRMatrix(text: text)
    }

    public var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.09, style: .continuous).fill(Color.white)
                if let matrix {
                    let quiet = size * 0.07
                    let cell = (size - quiet * 2) / CGFloat(matrix.side)
                    // The logo's plate covers about a fifth of the width; error correction fills it in.
                    let plate = (CGFloat(matrix.side) * 0.24).rounded()
                    let low = (CGFloat(matrix.side) - plate) / 2, high = low + plate
                    Canvas { context, _ in
                        for y in 0..<matrix.side {
                            for x in 0..<matrix.side where matrix[x, y] && !matrix.isFinder(x, y) {
                                if CGFloat(x) + 0.5 > low, CGFloat(x) + 0.5 < high, CGFloat(y) + 0.5 > low, CGFloat(y) + 0.5 < high { continue }
                                let rect = CGRect(x: quiet + CGFloat(x) * cell, y: quiet + CGFloat(y) * cell, width: cell, height: cell)
                                context.fill(Path(ellipseIn: rect.insetBy(dx: cell * 0.07, dy: cell * 0.07)), with: .color(Theme.ink))
                            }
                        }
                        for (fx, fy) in [(0, 0), (matrix.side - 7, 0), (0, matrix.side - 7)] {
                            let outer = CGRect(x: quiet + CGFloat(fx) * cell, y: quiet + CGFloat(fy) * cell, width: cell * 7, height: cell * 7)
                            context.stroke(Path(roundedRect: outer.insetBy(dx: cell / 2, dy: cell / 2), cornerRadius: cell * 1.9, style: .continuous),
                                           with: .color(Theme.ink), lineWidth: cell)
                            context.fill(Path(roundedRect: outer.insetBy(dx: cell * 2, dy: cell * 2), cornerRadius: cell * 0.95, style: .continuous),
                                         with: .color(Theme.teal.mix(with: Theme.ink, by: 0.35)))
                        }
                    }
                    .frame(width: size, height: size)
                    LogoMark().frame(width: plate * cell * 0.92, height: plate * cell * 0.92)
                } else {
                    Text(L("Couldn't make the QR code")).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(L("Connection QR code"))
    }
}
