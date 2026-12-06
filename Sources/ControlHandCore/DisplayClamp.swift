import CoreGraphics

/// Keeps a pointer target on a real display. All rectangles and points use CoreGraphics global
/// coordinates: origin at the main display's top-left, y growing downward, matching
/// `CGDisplayBounds` and `CGEvent.location`. Using one system throughout avoids the y inversion
/// between AppKit's bottom-left screen frames and CoreGraphics. — Claude Opus 5.5
public enum DisplayClamp {
    /// Returns `point` unchanged when it lies on any display, otherwise the nearest point on any
    /// display. This also covers gaps between screens arranged at different heights. — Claude Opus 5.5
    public static func clamp(_ point: CGPoint, toDisplays displays: [CGRect]) -> CGPoint {
        if displays.isEmpty || displays.contains(where: { $0.contains(point) }) {
            return point
        }
        // A display's last pixel is at maxX - 1 and maxY - 1; CGRect.contains excludes the max edge.
        let candidates = displays.map { display in
            CGPoint(x: min(max(point.x, display.minX), display.maxX - 1),
                    y: min(max(point.y, display.minY), display.maxY - 1))
        }
        return candidates.min { $0.distance(to: point) < $1.distance(to: point) } ?? point
    }
}
