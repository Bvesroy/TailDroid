import AppKit
import Combine
import SwiftUI
import TailDroidCore

// MARK: - View Model

/// Observable state and interaction controller for `RadialMenuView` (no `@State` in `TailDroidApp`).
@MainActor
public final class RadialMenuViewModel: ObservableObject {
    @Published public var activeMenu: RadialMenuDefinition
    @Published public var navigation: RadialNavigationState
    @Published public var layouts: [RadialSegmentLayout]
    @Published public var hoveredSegmentID: UUID?
    @Published public var selectedIndex: Int?
    @Published public var context: RadialContextSnapshot
    @Published public var isPresented: Bool

    public init(
        menu: RadialMenuDefinition = .defaultTailDroidMenu(),
        context: RadialContextSnapshot = .empty
    ) {
        self.activeMenu = menu
        self.context = context
        self.navigation = RadialNavigationState(rootTitle: menu.name, segments: menu.segments)
        self.layouts = []
        self.hoveredSegmentID = nil
        self.selectedIndex = nil
        self.isPresented = false
        recomputeLayouts()
    }

    public var hoveredLayout: RadialSegmentLayout? {
        guard let hoveredSegmentID else { return nil }
        return layouts.first(where: { $0.id == hoveredSegmentID })
    }

    public var selectedLayout: RadialSegmentLayout? {
        guard let selectedIndex, layouts.indices.contains(selectedIndex) else { return nil }
        return layouts[selectedIndex]
    }

    public var activeLayout: RadialSegmentLayout? {
        hoveredLayout ?? selectedLayout
    }

    /// Opens the radial menu at root level with the supplied menu definition and runtime context.
    public func open(menu: RadialMenuDefinition, context: RadialContextSnapshot) {
        self.activeMenu = menu
        self.context = context
        self.navigation.reset(rootTitle: menu.name, segments: menu.segments)
        self.hoveredSegmentID = nil
        self.selectedIndex = nil
        recomputeLayouts()
        self.isPresented = true
    }

    /// Updates the runtime context snapshot and refreshes segment availability.
    public func updateContext(_ context: RadialContextSnapshot) {
        self.context = context
        recomputeLayouts()
    }

    /// Dismisses the radial menu and clears transient hover/selection state.
    public func dismiss() {
        isPresented = false
        hoveredSegmentID = nil
        selectedIndex = nil
    }

    /// Hit-tests `localPoint` against `center` and updates hover + keyboard selection indices.
    public func updatePointer(localPoint: CGPoint, center: CGPoint) {
        let hit = RadialMenuEngine.hitTest(
            point: localPoint,
            center: center,
            layouts: layouts,
            deadzoneRadius: activeMenu.appearance.innerRadius
        )
        hoveredSegmentID = hit?.id
        if let hit {
            selectedIndex = layouts.firstIndex(where: { $0.id == hit.id })
        } else {
            selectedIndex = nil
        }
    }

    /// Navigates into a segment's submenu if it has child items.
    public func enterSubmenu(_ segment: RadialSegment) {
        guard let submenu = segment.submenu, !submenu.isEmpty else { return }
        guard navigation.push(title: segment.label, segments: submenu) else { return }
        hoveredSegmentID = nil
        selectedIndex = nil
        recomputeLayouts()
    }

    /// Pops one submenu level back toward the root menu.
    public func goBack() {
        guard navigation.pop() else { return }
        hoveredSegmentID = nil
        selectedIndex = nil
        recomputeLayouts()
    }

    /// Advances keyboard selection across selectable segments.
    public func moveSelection(step: Int) {
        guard let next = RadialMenuEngine.nextSelectableIndex(
            currentIndex: selectedIndex,
            step: step,
            in: layouts
        ) else {
            return
        }
        selectedIndex = next
        hoveredSegmentID = layouts[next].id
    }

    /// Confirms the currently hovered or selected segment.
    /// If the segment has a submenu, navigates into it and returns `nil`.
    /// Otherwise returns the leaf `RadialSegment` to execute.
    public func confirmSelection() -> RadialSegment? {
        guard let layout = activeLayout, layout.isSelectable else {
            return nil
        }
        if layout.segment.hasSubmenu {
            enterSubmenu(layout.segment)
            return nil
        }
        return layout.segment
    }

    /// Quick-selects a 1-based segment index (`1...9`) and confirms it.
    public func selectQuickIndex(_ oneBasedIndex: Int) -> RadialSegment? {
        let zeroBased = oneBasedIndex - 1
        guard layouts.indices.contains(zeroBased) else { return nil }
        let layout = layouts[zeroBased]
        guard layout.isSelectable else { return nil }
        selectedIndex = zeroBased
        hoveredSegmentID = layout.id
        return confirmSelection()
    }

    private func recomputeLayouts() {
        let visible = RadialMenuEngine.visibleSegments(
            from: navigation.currentSegments,
            in: context,
            includeUnavailableAsDisabled: true
        )
        layouts = RadialMenuEngine.computeLayout(
            segments: visible,
            appearance: activeMenu.appearance,
            context: context
        )
    }
}

// MARK: - Wedge Shape

/// Annular sector path between `innerRadius` and `outerRadius` with a crisp `2.5pt` angular gap.
public struct RadialWedgeShape: Shape {
    public var innerRadius: CGFloat
    public var outerRadius: CGFloat
    public var startAngle: Double
    public var endAngle: Double
    public var gapPoints: CGFloat

    public init(
        innerRadius: CGFloat,
        outerRadius: CGFloat,
        startAngle: Double,
        endAngle: Double,
        gapPoints: CGFloat = 2.5
    ) {
        self.innerRadius = innerRadius
        self.outerRadius = outerRadius
        self.startAngle = startAngle
        self.endAngle = endAngle
        self.gapPoints = gapPoints
    }

    public func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let span = endAngle - startAngle
        guard span > 0, outerRadius > innerRadius else {
            return Path()
        }

        if span >= (2.0 * .pi) - 1e-6 {
            var fullRing = Path()
            fullRing.addArc(
                center: center,
                radius: outerRadius,
                startAngle: .zero,
                endAngle: .radians(2.0 * .pi),
                clockwise: false
            )
            fullRing.move(to: CGPoint(x: center.x + innerRadius, y: center.y))
            fullRing.addArc(
                center: center,
                radius: innerRadius,
                startAngle: .zero,
                endAngle: .radians(2.0 * .pi),
                clockwise: true
            )
            fullRing.closeSubpath()
            return fullRing
        }

        let halfGap = Double(max(0, gapPoints)) * 0.5
        let outerHalfGap = min(halfGap / max(Double(outerRadius), 1.0), span * 0.35)
        let innerHalfGap = min(halfGap / max(Double(innerRadius), 1.0), span * 0.35)

        let outerStart = Angle(radians: startAngle + outerHalfGap)
        let outerEnd = Angle(radians: endAngle - outerHalfGap)
        let innerStart = Angle(radians: startAngle + innerHalfGap)
        let innerEnd = Angle(radians: endAngle - innerHalfGap)

        var path = Path()
        path.addArc(
            center: center,
            radius: outerRadius,
            startAngle: outerStart,
            endAngle: outerEnd,
            clockwise: false
        )
        path.addArc(
            center: center,
            radius: innerRadius,
            startAngle: innerEnd,
            endAngle: innerStart,
            clockwise: true
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Native Glass Backing

private struct RadialGlassBacking: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

// MARK: - Radial Menu View

/// Translucent macOS-native glass radial menu with concentric rings, submenu navigation,
/// and a contextual center hub.
public struct RadialMenuView: View {
    @ObservedObject public var viewModel: RadialMenuViewModel
    public var onSelectSegment: ((RadialSegment) -> Void)?
    public var onDismiss: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    public init(
        viewModel: RadialMenuViewModel,
        onSelectSegment: ((RadialSegment) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.onSelectSegment = onSelectSegment
        self.onDismiss = onDismiss
    }

    private var appearance: RadialMenuAppearance {
        viewModel.activeMenu.appearance
    }

    private var outerRadius: CGFloat {
        CGFloat(appearance.outerRadius)
    }

    private var innerRadius: CGFloat {
        CGFloat(appearance.innerRadius)
    }

    private var canvasPadding: CGFloat { 22 }

    private var canvasDiameter: CGFloat {
        (outerRadius + canvasPadding) * 2
    }

    private var springAnimation: Animation {
        let speed = max(appearance.animationSpeed, 0.4)
        return .spring(response: 0.22 / speed, dampingFraction: 0.78)
    }

    private var accentColor: Color {
        switch appearance.theme {
        case .macosGlass:
            return .accentColor
        case .obsidianTeal:
            return Color(red: 0.16, green: 0.72, blue: 0.70)
        case .graphite:
            return colorScheme == .dark ? Color.white.opacity(0.88) : Color.primary
        }
    }

    public var body: some View {
        let center = CGPoint(x: canvasDiameter * 0.5, y: canvasDiameter * 0.5)

        ZStack {
            // Native translucent macOS glass base clipped to the outer silhouette
            RadialGlassBacking(material: .hudWindow, blendingMode: .behindWindow)
                .frame(width: outerRadius * 2, height: outerRadius * 2)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .fill(themeBaseTint)
                )
                .overlay(
                    Circle()
                        .strokeBorder(hairlineBorderColor, lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.16), radius: 18, y: 6)

            // Wedge segments
            ForEach(Array(viewModel.layouts.enumerated()), id: \.element.id) { index, layout in
                wedgeView(layout: layout, index: index, center: center)
            }

            // Center hub
            centerHubView
        }
        .frame(width: canvasDiameter, height: canvasDiameter)
        .opacity(viewModel.isPresented ? appearance.opacity : 0)
        .scaleEffect(viewModel.isPresented ? 1.0 : 0.92)
        .animation(springAnimation, value: viewModel.isPresented)
        .animation(springAnimation, value: viewModel.hoveredSegmentID)
        .animation(springAnimation, value: viewModel.navigation.depth)
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                viewModel.updatePointer(localPoint: location, center: center)
            case .ended:
                break
            }
        }
    }

    // MARK: - Wedge Rendering

    @ViewBuilder
    private func wedgeView(layout: RadialSegmentLayout, index: Int, center: CGPoint) -> some View {
        let isHighlighted = isLayoutHighlighted(layout)
        let shape = RadialWedgeShape(
            innerRadius: CGFloat(layout.innerRadius),
            outerRadius: CGFloat(layout.outerRadius),
            startAngle: layout.startAngle,
            endAngle: layout.endAngle,
            gapPoints: 2.5
        )
        let scale: CGFloat = (isHighlighted && layout.isSelectable) ? 1.035 : 1.0

        ZStack {
            shape
                .fill(wedgeFill(for: layout, isHighlighted: isHighlighted))
                .overlay(
                    shape
                        .stroke(
                            wedgeBorderColor(for: layout, isHighlighted: isHighlighted),
                            lineWidth: 0.75
                        )
                )

            if !layout.segment.isSeparator {
                wedgeContent(layout: layout, index: index, isHighlighted: isHighlighted)
                    .position(
                        x: center.x + layout.iconPoint.x,
                        y: center.y + layout.iconPoint.y
                    )
            }
        }
        .frame(width: canvasDiameter, height: canvasDiameter)
        .scaleEffect(scale, anchor: .center)
        .contentShape(shape)
        .onTapGesture {
            guard layout.isSelectable else { return }
            if layout.segment.hasSubmenu {
                viewModel.enterSubmenu(layout.segment)
            } else {
                onSelectSegment?(layout.segment)
            }
        }
        .accessibilityLabel(layout.segment.label)
        .accessibilityAddTraits(layout.isSelectable ? .isButton : [])
    }

    @ViewBuilder
    private func wedgeContent(layout: RadialSegmentLayout, index: Int, isHighlighted: Bool) -> some View {
        let thickness = CGFloat(layout.outerRadius - layout.innerRadius)
        let iconSize: CGFloat = thickness < 48 ? 14 : 17
        let iconColor: Color = {
            if !layout.isSelectable {
                return .secondary.opacity(0.42)
            }
            if layout.segment.action.isDestructive && isHighlighted {
                return .red
            }
            if isHighlighted {
                return appearance.theme == .macosGlass ? .primary : accentColor
            }
            return .primary.opacity(0.88)
        }()

        HStack(spacing: 2.5) {
            Image(systemName: layout.segment.sfSymbol)
                .font(.system(size: iconSize, weight: isHighlighted ? .semibold : .medium))
                .foregroundStyle(iconColor)

            if layout.segment.hasSubmenu {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(iconColor.opacity(0.75))
            }
        }
        .overlay(alignment: .topTrailing) {
            if isHighlighted, index < 9 {
                Text("\(index + 1)")
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .offset(x: 9, y: -7)
            }
        }
    }

    // MARK: - Center Hub

    private var centerHubView: some View {
        let hubDiameter = max((innerRadius - 3) * 2, 52)
        let activeLayout = viewModel.activeLayout

        return Button {
            if viewModel.navigation.canPop {
                viewModel.goBack()
            } else {
                onDismiss?()
            }
        } label: {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Circle()
                            .fill(hubTint)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(hairlineBorderColor, lineWidth: 0.75)
                    )

                VStack(spacing: 2) {
                    // Active device badge or Back breadcrumb
                    if viewModel.navigation.canPop {
                        HStack(spacing: 2) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 8.5, weight: .bold))
                            Text("Back")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(accentColor)
                    } else {
                        deviceBadgeView
                    }

                    // Hovered / selected segment title or current level title
                    Text(activeLayout?.segment.label ?? viewModel.navigation.currentTitle)
                        .font(.system(size: hubDiameter < 76 ? 10 : 11, weight: .semibold))
                        .foregroundStyle(activeLayout != nil ? .primary : .secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 6)

                    if let activeLayout, activeLayout.segment.hasSubmenu {
                        Text("Submenu")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    } else if let activeLayout, !activeLayout.isAvailableInContext {
                        Text("Unavailable")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.secondary.opacity(0.8))
                    } else if !viewModel.navigation.canPop, activeLayout == nil {
                        Text(viewModel.activeMenu.hotkeyLabel)
                            .font(.system(size: 8.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(4)
            }
            .frame(width: hubDiameter, height: hubDiameter)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(viewModel.navigation.canPop ? "Back to parent menu" : "Close radial menu")
    }

    private var deviceBadgeView: some View {
        HStack(spacing: 3.5) {
            Circle()
                .fill(viewModel.context.isConnected ? Color.green : Color.secondary.opacity(0.55))
                .frame(width: 5.5, height: 5.5)

            Text(viewModel.context.activeDeviceName ?? (viewModel.context.isConnected ? "Connected" : "Offline"))
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 6)
    }

    // MARK: - Styling Helpers

    private func isLayoutHighlighted(_ layout: RadialSegmentLayout) -> Bool {
        if let hoveredID = viewModel.hoveredSegmentID {
            return layout.id == hoveredID
        }
        return viewModel.selectedLayout?.id == layout.id
    }

    private var themeBaseTint: Color {
        switch appearance.theme {
        case .macosGlass:
            return colorScheme == .dark ? Color.black.opacity(0.18) : Color.white.opacity(0.28)
        case .obsidianTeal:
            return Color(red: 0.05, green: 0.14, blue: 0.16).opacity(colorScheme == .dark ? 0.56 : 0.20)
        case .graphite:
            return Color(white: colorScheme == .dark ? 0.14 : 0.88).opacity(0.36)
        }
    }

    private var hubTint: Color {
        switch appearance.theme {
        case .macosGlass:
            return colorScheme == .dark ? Color.white.opacity(0.05) : Color.white.opacity(0.35)
        case .obsidianTeal:
            return Color(red: 0.07, green: 0.18, blue: 0.20).opacity(colorScheme == .dark ? 0.45 : 0.18)
        case .graphite:
            return Color(white: colorScheme == .dark ? 0.18 : 0.94).opacity(0.45)
        }
    }

    private var hairlineBorderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12)
    }

    private func wedgeFill(for layout: RadialSegmentLayout, isHighlighted: Bool) -> Color {
        if layout.segment.isSeparator {
            return Color.primary.opacity(0.04)
        }
        if !layout.isSelectable {
            return Color.primary.opacity(colorScheme == .dark ? 0.03 : 0.025)
        }
        if isHighlighted {
            if layout.segment.action.isDestructive {
                return Color.red.opacity(colorScheme == .dark ? 0.28 : 0.18)
            }
            return accentColor.opacity(colorScheme == .dark ? 0.30 : 0.20)
        }
        return colorScheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.38)
    }

    private func wedgeBorderColor(for layout: RadialSegmentLayout, isHighlighted: Bool) -> Color {
        if isHighlighted && layout.isSelectable {
            if layout.segment.action.isDestructive {
                return Color.red.opacity(0.65)
            }
            return accentColor.opacity(0.65)
        }
        return hairlineBorderColor
    }
}
