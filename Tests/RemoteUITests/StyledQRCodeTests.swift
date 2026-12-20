#if canImport(AppKit)
import AppKit
import CoreImage
import SwiftUI
import Testing
@testable import RemoteUI

/// Draws the styled code the way the app does and reads it back with the system's QR detector.
@MainActor @Test func styledCodeIsStillReadableByAScanner() throws {
    let text = "remotemac://pair?n=Selamet-MacBook-Pro.local&a=192.168.88.26&k=XGW5-IOVQ-WW2M-37XB-W7VS-2A5P-FKHT-ABCD-EFGH-IJKL-MNOP-QRST-UVWX"
    for side in [210.0, 280.0] {
        let host = NSHostingView(rootView: StyledQRCode(text).frame(width: side, height: side).padding(20).background(Color.white))
        host.frame = CGRect(x: 0, y: 0, width: side + 40, height: side + 40)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let path = ProcessInfo.processInfo.environment["QR_SNAPSHOT_DIR"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent("qr-\(Int(side)).png"))
        }
        let image = try #require(rep.cgImage)
        let detector = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let found = detector.features(in: CIImage(cgImage: image)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        #expect(found == [text], "side \(side)")
    }
}

/// The code must survive the dark card and its viewfinder corners around it.
@MainActor @Test func codeInsideThePairingCardIsStillReadableByAScanner() throws {
    let text = "remotemac://pair?n=Selamet-MacBook-Pro.local&a=192.168.88.26&k=XGW5-IOVQ-WW2M-37XB-W7VS-2A5P-FKHT-ABCD-EFGH-IJKL-MNOP-QRST-UVWX"
    for side in [200.0, 260.0] {
        let card = PairingCard(code: text, name: "Selamet-MacBook-Pro.local", address: "192.168.88.26", connected: false, qrSide: side)
        let host = NSHostingView(rootView: ZStack { SoftBackground(); card }.frame(width: side + 140, height: side + 260))
        host.frame = CGRect(x: 0, y: 0, width: side + 140, height: side + 260)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let path = ProcessInfo.processInfo.environment["QR_SNAPSHOT_DIR"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent("card-\(Int(side)).png"))
        }
        let image = try #require(rep.cgImage)
        let detector = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let found = detector.features(in: CIImage(cgImage: image)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        #expect(found == [text], "side \(side)")
    }
}
#endif
