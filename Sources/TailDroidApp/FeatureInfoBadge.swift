import SwiftUI

/// Compact `i` (`info.circle`) hover badge that displays a short, to-the-point
/// native macOS tooltip (`.help`) without stealing focus or dismissing popovers.
struct FeatureInfoBadge: View {
    let text: String
    var size: CGFloat = 9.5

    @StateObject private var hoverState = HoverState()

    @MainActor
    private final class HoverState: ObservableObject {
        @Published var isHovered = false
    }

    var body: some View {
        Image(systemName: hoverState.isHovered ? "info.circle.fill" : "info.circle")
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(hoverState.isHovered ? Color.accentColor : Color.secondary.opacity(0.7))
            .contentShape(Rectangle())
            .onHover { hovering in
                hoverState.isHovered = hovering
            }
            .help(text)
    }
}
