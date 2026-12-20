import SwiftUI

/// The selamet.dev mark: a regular expression that matches the site's own name.
public enum SiteMark {
    public static let name = "selamet.dev"
    public static let first = "s"
    public static let hidden = "elamet.de"
    public static let last = "v"
    /// What the collapsed logo shows between its slashes.
    public static let pattern = "s.{9}v"

    static let glyphs: [Character] = Array(".{}9*+?[]^$|")
    static let accent = Color(hex: 0xA8843F)
}

/// Draws `/s.{9}v/` and, while `expanded`, scrambles it open into `selamet.dev`.
public struct SiteMarkView: View {
    private let size: CGFloat
    private let expanded: Bool
    private let ink: Color

    @State private var open = false
    /// What each of the nine hidden cells shows right now; nil means not revealed yet.
    @State private var shown: [Character?] = Array(repeating: nil, count: SiteMark.hidden.count)
    @State private var settled: Set<Int> = []
    @State private var run: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(size: CGFloat = 15, expanded: Bool = false, ink: Color = Theme.ink) {
        self.size = size
        self.expanded = expanded
        self.ink = ink
        // A mark created already expanded shows the full name straight away.
        _open = State(initialValue: expanded)
        _settled = State(initialValue: expanded ? Set(0..<SiteMark.hidden.count) : [])
    }

    private var letters: [Character] { Array(SiteMark.hidden) }
    private var regular: Font { .system(size: size, weight: .regular, design: .serif) }
    private var light: Font { .system(size: size, weight: .light, design: .serif) }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if !open { slash }
            Text(SiteMark.first).font(regular).foregroundStyle(ink)
            if open {
                ForEach(letters.indices, id: \.self) { cell($0) }
            } else {
                Text(".{9}").font(light).foregroundStyle(SiteMark.accent).transition(.opacity)
            }
            Text(SiteMark.last).font(regular).foregroundStyle(ink)
            if !open { slash }
        }
        .fixedSize()
        .onChange(of: expanded) { _, now in now ? expand() : collapse() }
        .onDisappear { run?.cancel() }
    }

    private var slash: some View {
        Text("/").font(light).foregroundStyle(ink.opacity(0.32)).transition(.opacity)
    }

    /// A cell always keeps the width of its final letter, so scrambling never shifts the word.
    private func cell(_ index: Int) -> some View {
        let final = letters[index]
        let done = settled.contains(index)
        return Text(String(final))
            .font(regular)
            .foregroundStyle(done && final != "." ? ink : SiteMark.accent)
            .opacity(done ? 1 : 0)
            .overlay {
                if !done, let glyph = shown[index] {
                    Text(String(glyph)).font(light).foregroundStyle(SiteMark.accent).fixedSize()
                }
            }
    }

    private func expand() {
        run?.cancel()
        if reduceMotion {
            open = true
            settled = Set(letters.indices)
            return
        }
        settled = []
        shown = Array(repeating: nil, count: letters.count)
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { open = true }
        run = Task { @MainActor in
            // One tick is 50 ms; cell i starts at tick 3 + i and settles five ticks later.
            for tick in 0..<(letters.count + 9) {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
                for index in letters.indices where !settled.contains(index) {
                    let age = tick - (3 + index)
                    if age >= 5 {
                        withAnimation(.easeOut(duration: 0.2)) { _ = settled.insert(index) }
                    } else if age >= 0 {
                        shown[index] = SiteMark.glyphs.randomElement()
                    }
                }
            }
        }
    }

    private func collapse() {
        run?.cancel()
        settled = []
        shown = Array(repeating: nil, count: letters.count)
        if reduceMotion {
            open = false
        } else {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { open = false }
        }
    }
}
