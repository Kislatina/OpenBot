import Foundation

/// All frames are in AppKit screen coordinates. The two auxiliary areas end at
/// the physical cutout and can have fractional edges on Retina displays.
public struct NotchGeometry: Equatable, Sendable {
    public let top: CGFloat
    public let center: CGFloat
    public let height: CGFloat
    public let gap: CGFloat
    public let wing: CGFloat

    public init(screen: CGRect, left: CGRect?, right: CGRect?, safeTop: CGFloat, menuHeight: CGFloat) {
        top = screen.maxY
        if let left, let right, left.maxX < right.minX {
            center = (left.maxX + right.minX) / 2
            gap = right.minX - left.maxX
            height = min(left.height, right.height)
        } else {
            center = screen.midX
            gap = safeTop > 0 ? 200 : 32
            height = safeTop > 0 ? safeTop : max(22, menuHeight)
        }
        wing = max(36, ceil(height * 1.32))
    }

    public func frame(expanded: Bool) -> CGRect {
        let width = expanded ? max(510, gap + 250) : gap + 2 * wing
        let totalHeight = expanded ? height + 104 : height
        return CGRect(x: center - width / 2, y: top - totalHeight, width: width, height: totalHeight)
    }
}
