import CoreGraphics
import Foundation

// MARK: - Segment Layout

/// Computed polar and Cartesian geometry for a single segment inside a radial menu ring.
public struct RadialSegmentLayout: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let segment: RadialSegment
    public let startAngle: Double
    public let endAngle: Double
    public let midAngle: Double
    public let innerRadius: Double
    public let outerRadius: Double
    public let iconPoint: CGPoint
    public let labelPoint: CGPoint
    public let isAvailableInContext: Bool

    public init(
        id: UUID,
        segment: RadialSegment,
        startAngle: Double,
        endAngle: Double,
        midAngle: Double,
        innerRadius: Double,
        outerRadius: Double,
        iconPoint: CGPoint,
        labelPoint: CGPoint,
        isAvailableInContext: Bool
    ) {
        self.id = id
        self.segment = segment
        self.startAngle = startAngle
        self.endAngle = endAngle
        self.midAngle = midAngle
        self.innerRadius = innerRadius
        self.outerRadius = outerRadius
        self.iconPoint = iconPoint
        self.labelPoint = labelPoint
        self.isAvailableInContext = isAvailableInContext
    }

    /// True when the segment is interactive (not a separator, enabled, and satisfied by context).
    public var isSelectable: Bool {
        !segment.isSeparator && segment.isEnabled && isAvailableInContext
    }
}

// MARK: - Navigation State

/// Tracks hierarchical submenu navigation up to `RadialMenuEngine.maxSubmenuDepth`.
public struct RadialNavigationState: Sendable, Equatable {
    public private(set) var stack: [(title: String, segments: [RadialSegment])]

    public init(rootTitle: String = "Menu", segments: [RadialSegment] = []) {
        self.stack = [(title: rootTitle, segments: segments)]
    }

    public var currentTitle: String {
        stack.last?.title ?? ""
    }

    public var currentSegments: [RadialSegment] {
        stack.last?.segments ?? []
    }

    public var depth: Int {
        stack.count
    }

    public var breadcrumbs: [String] {
        stack.map(\.title)
    }

    public var canPop: Bool {
        stack.count > 1
    }

    /// Pushes a submenu level onto the navigation stack unless `maxSubmenuDepth` has been reached.
    @discardableResult
    public mutating func push(title: String, segments: [RadialSegment]) -> Bool {
        guard stack.count < RadialMenuEngine.maxSubmenuDepth else {
            return false
        }
        stack.append((title: title, segments: segments))
        return true
    }

    /// Pops the current submenu level back to its parent, returning `false` at root.
    @discardableResult
    public mutating func pop() -> Bool {
        guard stack.count > 1 else {
            return false
        }
        stack.removeLast()
        return true
    }

    /// Resets navigation back to a single root level.
    public mutating func reset(rootTitle: String, segments: [RadialSegment]) {
        stack = [(title: rootTitle, segments: segments)]
    }

    public static func == (lhs: RadialNavigationState, rhs: RadialNavigationState) -> Bool {
        guard lhs.stack.count == rhs.stack.count else { return false }
        for (left, right) in zip(lhs.stack, rhs.stack) {
            if left.title != right.title || left.segments != right.segments {
                return false
            }
        }
        return true
    }
}

// MARK: - Radial Menu Engine

/// Pure geometry, hit-testing, context filtering, and multi-monitor positioning engine for radial menus.
public struct RadialMenuEngine: Sendable {
    public static let maxSubmenuDepth = 8

    private static let ringGap: Double = 6.0
    private static let startAngleOffset: Double = -.pi / 2.0

    public init() {}

    /// Evaluates whether a segment's context requirement is satisfied by the runtime snapshot.
    public static func isSegmentAvailable(_ segment: RadialSegment, in context: RadialContextSnapshot) -> Bool {
        switch segment.requiredContext {
        case .always:
            return true
        case .connected:
            return context.isConnected
        case .disconnected:
            return !context.isConnected
        case .mirroringActive:
            return context.isMirroringActive
        case .callActive:
            return context.isCallActive || context.isRinging
        case .bubbleActive:
            return context.isBubbleActive
        }
    }

    /// Filters segments by runtime context unless `includeUnavailableAsDisabled` is true.
    public static func visibleSegments(
        from segments: [RadialSegment],
        in context: RadialContextSnapshot,
        includeUnavailableAsDisabled: Bool = false
    ) -> [RadialSegment] {
        if includeUnavailableAsDisabled {
            return segments
        }
        return segments.filter { isSegmentAvailable($0, in: context) }
    }

    /// Computes polar wedge geometry and icon/label anchor points for arbitrary segment counts and concentric rings.
    public static func computeLayout(
        segments: [RadialSegment],
        appearance: RadialMenuAppearance,
        context: RadialContextSnapshot
    ) -> [RadialSegmentLayout] {
        guard !segments.isEmpty else { return [] }

        let inner = appearance.innerRadius
        let outer = max(appearance.outerRadius, inner + 20.0)

        let ring0 = segments.filter { $0.ringIndex == 0 }
        let ring1 = segments.filter { $0.ringIndex >= 1 }
        let hasBothRings = !ring0.isEmpty && !ring1.isEmpty

        let ring0Bounds: (inner: Double, outer: Double)
        let ring1Bounds: (inner: Double, outer: Double)

        if hasBothRings {
            let usableSpan = max(outer - inner - ringGap, 20.0)
            let ringSplit = inner + usableSpan * 0.52
            ring0Bounds = (inner: inner, outer: ringSplit)
            ring1Bounds = (inner: ringSplit + ringGap, outer: outer)
        } else {
            ring0Bounds = (inner: inner, outer: outer)
            ring1Bounds = (inner: inner, outer: outer)
        }

        let ring0Layouts = layoutRing(ring0, bounds: ring0Bounds, context: context)
        let ring1Layouts = layoutRing(ring1, bounds: ring1Bounds, context: context)

        var layoutByID: [UUID: RadialSegmentLayout] = Dictionary(
            (ring0Layouts + ring1Layouts).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return segments.compactMap { layoutByID.removeValue(forKey: $0.id) }
    }

    /// Resolves which selectable segment contains `point` around `center`, or `nil` in the deadzone or outside rings.
    public static func hitTest(
        point: CGPoint,
        center: CGPoint,
        layouts: [RadialSegmentLayout],
        deadzoneRadius: Double
    ) -> RadialSegmentLayout? {
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        let distance = hypot(dx, dy)

        guard distance >= deadzoneRadius else {
            return nil
        }

        let angle = atan2(dy, dx)

        for layout in layouts {
            guard layout.isSelectable else { continue }
            guard distance >= layout.innerRadius && distance <= layout.outerRadius else { continue }
            if isAngle(angle, withinStart: layout.startAngle, end: layout.endAngle) {
                return layout
            }
        }

        return nil
    }

    /// Advances selection by `step` across selectable segments, wrapping around and skipping separators/disabled items.
    public static func nextSelectableIndex(
        currentIndex: Int?,
        step: Int,
        in layouts: [RadialSegmentLayout]
    ) -> Int? {
        guard !layouts.isEmpty else { return nil }
        guard layouts.contains(where: \.isSelectable) else { return nil }

        let count = layouts.count

        guard let current = currentIndex, (0..<count).contains(current) else {
            return step >= 0
                ? layouts.firstIndex(where: \.isSelectable)
                : layouts.lastIndex(where: \.isSelectable)
        }

        if step == 0 {
            return layouts[current].isSelectable ? current : layouts.firstIndex(where: \.isSelectable)
        }

        let direction = step > 0 ? 1 : -1
        let remainingSteps = abs(step)
        var index = current

        for _ in 0..<remainingSteps {
            for _ in 0..<count {
                index = (index + direction + count) % count
                if layouts[index].isSelectable {
                    break
                }
            }
        }

        return layouts[index].isSelectable ? index : nil
    }

    /// Clamps a menu's center point so the entire circular menu fits within `visibleFrame` with `margin`.
    public static func clampedOrigin(
        desiredCenter: CGPoint,
        radius: Double,
        visibleFrame: CGRect,
        margin: CGFloat = 12
    ) -> CGPoint {
        let effectiveMargin = max(0, margin)
        let effectiveRadius = max(0, CGFloat(radius))
        let inset = effectiveRadius + effectiveMargin

        let minX = visibleFrame.minX + inset
        let maxX = visibleFrame.maxX - inset
        let minY = visibleFrame.minY + inset
        let maxY = visibleFrame.maxY - inset

        let clampedX = minX <= maxX ? min(max(desiredCenter.x, minX), maxX) : visibleFrame.midX
        let clampedY = minY <= maxY ? min(max(desiredCenter.y, minY), maxY) : visibleFrame.midY

        return CGPoint(x: clampedX, y: clampedY)
    }

    // MARK: - Private Helpers

    private static func layoutRing(
        _ ringSegments: [RadialSegment],
        bounds: (inner: Double, outer: Double),
        context: RadialContextSnapshot
    ) -> [RadialSegmentLayout] {
        guard !ringSegments.isEmpty else { return [] }

        let totalWeight = ringSegments.reduce(0.0) { $0 + max(0.25, $1.weight) }
        guard totalWeight > 0 else { return [] }

        let thickness = bounds.outer - bounds.inner
        let iconRadius = bounds.inner + thickness * 0.42
        let labelRadius = bounds.inner + thickness * 0.72

        var currentAngle = startAngleOffset
        var result: [RadialSegmentLayout] = []
        result.reserveCapacity(ringSegments.count)

        for segment in ringSegments {
            let weight = max(0.25, segment.weight)
            let span = (weight / totalWeight) * (2.0 * .pi)
            let startAngle = currentAngle
            let endAngle = currentAngle + span
            let midAngle = (startAngle + endAngle) * 0.5
            currentAngle = endAngle

            let iconPoint = CGPoint(
                x: cos(midAngle) * iconRadius,
                y: sin(midAngle) * iconRadius
            )
            let labelPoint = CGPoint(
                x: cos(midAngle) * labelRadius,
                y: sin(midAngle) * labelRadius
            )

            result.append(
                RadialSegmentLayout(
                    id: segment.id,
                    segment: segment,
                    startAngle: startAngle,
                    endAngle: endAngle,
                    midAngle: midAngle,
                    innerRadius: bounds.inner,
                    outerRadius: bounds.outer,
                    iconPoint: iconPoint,
                    labelPoint: labelPoint,
                    isAvailableInContext: isSegmentAvailable(segment, in: context)
                )
            )
        }

        return result
    }

    private static func isAngle(_ angle: Double, withinStart start: Double, end: Double) -> Bool {
        let span = end - start
        guard span > 0 else { return false }
        if span >= (2.0 * .pi) - 1e-9 {
            return true
        }
        var normalized = (angle - start).truncatingRemainder(dividingBy: 2.0 * .pi)
        if normalized < 0 {
            normalized += 2.0 * .pi
        }
        return normalized < span
    }
}
