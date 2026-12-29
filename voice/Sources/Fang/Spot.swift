import CoreGraphics

/// Where Fang goes for an action: at a corner of the control, like the mouse cursor, so that he does not seem to
/// mean the control next to it. All places have their origin at the bottom left, as in AppKit.
enum Spot {
    static let gap: CGFloat = 3
    /// A control that is higher than this is a window or a document. He stays at its top.
    static let large: CGFloat = 200

    /// How much of the control he may cover, in points from its corner.
    static func overlap(_ target: CGRect) -> CGFloat { min(11, min(target.width, target.height) / 4) }

    /// `area` is the part of the screen without the menu bar and the Dock.
    static func at(_ target: CGRect, in area: CGRect, mouse: CGPoint) -> CGPoint {
        let half = Body.size / 2, inside = area.insetBy(dx: half, dy: half), away = half - overlap(target)
        let core = target.insetBy(dx: overlap(target), dy: overlap(target))
        func clamped(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: min(max(x, inside.minX), inside.maxX), y: min(max(y, inside.minY), inside.maxY))
        }
        let right = target.maxX + away, left = target.minX - away, low = target.minY - away, high = target.maxY + away
        let corners = target.height > large
            ? [clamped(right, high), clamped(left, high)]
            : [clamped(right, low), clamped(left, low), clamped(right, high), clamped(left, high)]
        // At an edge of the screen, a corner can end up on the control.
        let free = corners.filter { !CGRect(x: $0.x - half, y: $0.y - half, width: Body.size, height: Body.size).insetBy(dx: 0.01, dy: 0.01).intersects(core) }
        return free.first { distance($0, mouse) > Body.size } ?? free.first ?? corners[0]
    }

    /// From points that start at the top left of the main screen, as the Accessibility functions of macOS have them.
    static func flipped(_ r: CGRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
    }

    /// Seconds at one action before the next one, with `waiting` more to show. Actions are much faster than the
    /// eye, so he runs after them, but never far behind.
    static func stay(waiting: Int) -> Double { waiting == 0 ? 0.9 : max(0.06, min(0.15, 0.6 / Double(waiting))) }
    /// He skips the oldest of a longer row.
    static let most = 10
}

func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
