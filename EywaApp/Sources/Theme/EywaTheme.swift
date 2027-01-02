import SwiftUI

enum EywaTheme {
    /// Brand hot pink (`#ff2e93`) from the Eywa! speech-bubble logo.
    static let pink = Color(red: 1.0, green: 46.0 / 255.0, blue: 147.0 / 255.0)
    /// Deeper pink for subtle gradients and high-contrast accents (`#d91b79`).
    static let pinkDeep = Color(red: 217.0 / 255.0, green: 27.0 / 255.0, blue: 121.0 / 255.0)
    /// Neo-brutalist ink dark (`#0e0e11`).
    static let ink = Color(red: 14.0 / 255.0, green: 14.0 / 255.0, blue: 17.0 / 255.0)
    /// Soft pink tint for pills, mentions, and highlights.
    static let pinkSoft = pink.opacity(0.16)

    /// Readable, softened blush-pink bubble fill for own messages (adapts to Light & Dark Mode).
    static func ownBubbleFill(for colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark {
            return Color(red: 0.30, green: 0.11, blue: 0.21)
        } else {
            return Color(red: 1.0, green: 0.90, blue: 0.95)
        }
    }

    static func ownBubbleBorder(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? pink.opacity(0.32) : pink.opacity(0.22)
    }
}

/// Native SwiftUI vector rendering of the Eywa! neo-brutalist speech bubble logo.
struct EywaLogoView: View {
    var size: CGFloat = 76

    var body: some View {
        ZStack {
            SpeechBubbleShape(offsetX: 2, offsetY: 3)
                .fill(EywaTheme.ink)
            SpeechBubbleShape(offsetX: 0, offsetY: 0)
                .fill(EywaTheme.pink)
            SpeechBubbleShape(offsetX: 0, offsetY: 0)
                .stroke(EywaTheme.ink, style: StrokeStyle(lineWidth: size * 0.05, lineJoin: .round))

            Text("eywa!")
                .font(.system(size: size * 0.26, weight: .black, design: .default))
                .tracking(-0.4)
                .foregroundStyle(EywaTheme.ink)
                .offset(x: -size * 0.02, y: -size * 0.08)
        }
        .frame(width: size, height: size)
    }
}

private nonisolated struct SpeechBubbleShape: Shape {
    let offsetX: CGFloat
    let offsetY: CGFloat

    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 64.0
        let sy = rect.height / 64.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: (x + offsetX) * sx, y: (y + offsetY) * sy)
        }

        let x: CGFloat = 2
        let y: CGFloat = 7
        let w: CGFloat = 57
        let h: CGFloat = 39
        let r: CGFloat = 8

        var p = Path()
        p.move(to: pt(x + r, y))
        p.addLine(to: pt(x + w - r, y))
        p.addCurve(to: pt(x + w, y + r), control1: pt(x + w - r * 0.45, y), control2: pt(x + w, y + r * 0.45))
        p.addLine(to: pt(x + w, y + h - r))
        p.addCurve(to: pt(x + w - r, y + h), control1: pt(x + w, y + h - r * 0.45), control2: pt(x + w - r * 0.45, y + h))
        p.addLine(to: pt(22, y + h))
        p.addLine(to: pt(10, 56))
        p.addLine(to: pt(13, y + h))
        p.addLine(to: pt(x + r, y + h))
        p.addCurve(to: pt(x, y + h - r), control1: pt(x + r * 0.45, y + h), control2: pt(x, y + h - r * 0.45))
        p.addLine(to: pt(x, y + r))
        p.addCurve(to: pt(x + r, y), control1: pt(x, y + r * 0.45), control2: pt(x + r * 0.45, y))
        p.closeSubpath()
        return p
    }
}
