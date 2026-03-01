import SwiftUI

enum DJControlButtonRole {
    case primary
    case secondary
    case utility
}

enum DJControlButtonMetrics {
    static let transportPadBaseSize = CGSize(width: 62, height: 52)
    static let loadButtonBaseSize = CGSize(width: 86, height: 52)
    static let compactLoadButtonBaseHeight: CGFloat = 26
    static let regularCornerRadius: CGFloat = 12
    static let compactCornerRadius: CGFloat = 13
    static let utilityButtonBaseHeight: CGFloat = 30

    static func transportPadSize(scale: CGFloat) -> CGSize {
        CGSize(
            width: max(44, transportPadBaseSize.width * scale),
            height: max(44, transportPadBaseSize.height * scale)
        )
    }

    static func loadButtonSize(scale: CGFloat) -> CGSize {
        CGSize(
            width: max(62, loadButtonBaseSize.width * scale),
            height: max(44, loadButtonBaseSize.height * scale)
        )
    }

    static func compactLoadButtonHeight(scale: CGFloat) -> CGFloat {
        max(24, compactLoadButtonBaseHeight * scale)
    }

    static func utilityButtonHeight(scale: CGFloat) -> CGFloat {
        max(28, utilityButtonBaseHeight * scale)
    }
}

struct DJControlButtonStyle: ButtonStyle {
    let accentColor: Color
    var role: DJControlButtonRole
    var cornerRadius: CGFloat = DJControlButtonMetrics.regularCornerRadius

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = isEnabled && configuration.isPressed

        return configuration.label
            .foregroundStyle(labelColor)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(backgroundStyle(isPressed: isPressed))
            }
            .shadow(
                color: .black.opacity(isPressed ? 0.15 : 0.3),
                radius: isPressed ? 1 : 4,
                y: isPressed ? 1 : 2
            )
            .scaleEffect(isPressed ? 0.985 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private var labelColor: Color {
        switch role {
        case .primary:
            Color.black.opacity(0.82)
        case .secondary, .utility:
            Color.white.opacity(0.96)
        }
    }

    private func backgroundStyle(isPressed: Bool) -> AnyShapeStyle {
        switch role {
        case .primary:
            return AnyShapeStyle(accentColor.opacity(isPressed ? 0.78 : 0.9))
        case .secondary:
            return AnyShapeStyle(Color.white.opacity(isPressed ? 0.08 : 0.14))
        case .utility:
            return AnyShapeStyle(accentColor.opacity(isPressed ? 0.2 : 0.3))
        }
    }
}
