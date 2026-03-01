import SwiftUI

struct HomeWorkspaceGuidanceHighlightAnchorsKey: PreferenceKey {
    static let defaultValue: [LessonWorkspaceGuidanceTarget: Anchor<CGRect>] = [:]

    static func reduce(
        value: inout [LessonWorkspaceGuidanceTarget: Anchor<CGRect>],
        nextValue: () -> [LessonWorkspaceGuidanceTarget: Anchor<CGRect>]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func homeWorkspaceGuidanceAnchor(_ target: LessonWorkspaceGuidanceTarget) -> some View {
        anchorPreference(
            key: HomeWorkspaceGuidanceHighlightAnchorsKey.self,
            value: .bounds,
            transform: { [target: $0] }
        )
    }
}

struct HomeWorkspaceGuidanceHighlight: View {
    let frame: CGRect

    private let highlightPadding: CGFloat = 7

    var body: some View {
        if frame.width > 1, frame.height > 1 {
            let expandedFrame = frame.insetBy(dx: -highlightPadding, dy: -highlightPadding)
            let cornerRadius = max(10, min(expandedFrame.width, expandedFrame.height) * 0.2)

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.cyan.opacity(0.08))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(Color.cyan.opacity(0.95), lineWidth: 2.5)
                }
                .shadow(color: Color.cyan.opacity(0.7), radius: 10, y: 0)
                .shadow(color: Color.white.opacity(0.35), radius: 2, y: 0)
                .frame(width: expandedFrame.width, height: expandedFrame.height)
                .position(x: expandedFrame.midX, y: expandedFrame.midY)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}
