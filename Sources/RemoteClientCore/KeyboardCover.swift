import CoreGraphics

/// How much of a view's bottom the on-screen keyboard really covers.
public enum KeyboardCover {
    /// A keyboard shrunk to its small bar still reports a frame; anything this low is not a keyboard to make room for.
    static let smallest: CGFloat = 100
    /// A floating keyboard is narrow and sits wherever it was dragged; it is not at the bottom to be avoided.
    static let narrowest: CGFloat = 0.6

    /// `keyboard` and `view` are in the same coordinates. Zero unless a full keyboard is docked over the view.
    public static func height(keyboard: CGRect, in view: CGRect) -> CGFloat {
        let covered = view.intersection(keyboard)
        guard !covered.isNull, covered.height >= smallest, covered.width >= view.width * narrowest else { return 0 }
        return max(0, view.maxY - covered.minY)
    }
}
