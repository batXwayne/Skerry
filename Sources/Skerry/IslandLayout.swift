import CoreGraphics

/// Where the island goes. Horizontal values are relative to the screen's centre.
struct IslandLayout: Equatable {
    var size: CGSize
    var offset: CGFloat = 0
    var bubbleOffset: CGFloat?
    /// Notch only: the right side is full of icons, so all content sits left of the notch.
    var leftOnly = false

    static let bubbleGap: CGFloat = 6
    private static let margin: CGFloat = 4

    /// A floating pill: slides sideways to fit, then shrinks. Icons win over menus.
    static func pill(width ideal: CGFloat, minimum: CGFloat, height: CGFloat, bubble: CGFloat?,
                     leftRoom: CGFloat, rightRoom: CGFloat) -> IslandLayout {
        let extra = bubble.map { $0 + bubbleGap } ?? 0
        let left = leftRoom - margin, right = rightRoom - margin
        let width = min(ideal, max(minimum, left + right - extra))
        let rightmost = right - extra - width / 2
        let offset = min(rightmost, max(width / 2 - left, min(0, rightmost)))
        return IslandLayout(size: CGSize(width: width, height: height), offset: offset,
                            bubbleOffset: bubble.map { offset + width / 2 + bubbleGap + $0 / 2 })
    }

    /// Around a notch, which can't move: content on both sides, or only on the left.
    static func notch(_ notch: CGFloat, side: CGFloat, height: CGFloat, bubble: CGFloat?,
                      rightRoom: CGFloat) -> IslandLayout {
        let extra = bubble.map { $0 + bubbleGap } ?? 0
        if side + extra == 0 || notch / 2 + side + extra + margin <= rightRoom {
            return IslandLayout(size: CGSize(width: notch + side * 2, height: height),
                                bubbleOffset: bubble.map { notch / 2 + side + bubbleGap + $0 / 2 })
        }
        let left = side * 2
        return IslandLayout(size: CGSize(width: notch + left, height: height), offset: -left / 2,
                            bubbleOffset: bubble.map { -(notch / 2 + left + bubbleGap + $0 / 2) }, leftOnly: true)
    }
}
