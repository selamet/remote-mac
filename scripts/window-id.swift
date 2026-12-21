// Prints the ids of the large windows of a process, for capturing one window alone. Usage: swift window-id.swift <pid>
import CoreGraphics
import Foundation
let pid = Int32(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list {
    guard (w[kCGWindowOwnerPID as String] as? Int32) == pid, (w[kCGWindowLayer as String] as? Int) == 0 else { continue }
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let h = (b["Height"] as? Double) ?? Double((b["Height"] as? Int) ?? 0)
    if h > 400 { print(w[kCGWindowNumber as String] ?? "") }
}
