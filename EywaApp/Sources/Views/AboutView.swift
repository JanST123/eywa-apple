import SwiftUI

enum EywaLinks {
    static let website = URL(string: "https://eywa.chat")!
    static let github = URL(string: "https://github.com/JanST123/eywa-apple")!
    static let feedbackEmail = URL(string: "mailto:ey@eywa.chat?subject=Eywa!%20App%20Feedback")!

    static var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "Version \(short) (\(build))"
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 18) {
            EywaLogoView(size: 112)
                .padding(.top, 8)

            VStack(spacing: 4) {
                Text("Eywa!")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Text("powered by Matrix")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(EywaLinks.versionString)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }

            VStack(spacing: 10) {
                Link(destination: EywaLinks.website) {
                    aboutLinkRow(icon: "globe", title: "Website", detail: "eywa.chat")
                }
                Link(destination: EywaLinks.github) {
                    aboutLinkRow(icon: "chevron.left.forwardslash.chevron.right", title: "GitHub", detail: "JanST123/eywa-apple")
                }
                Link(destination: EywaLinks.feedbackEmail) {
                    aboutLinkRow(icon: "envelope.fill", title: "Feedback", detail: "ey@eywa.chat")
                }
            }
            .buttonStyle(.plain)

            Text("Open Source · Basiert auf matrix-rust-sdk (Apache-2.0)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Divider()

            Text("Powered by coffee ☕")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 360)
    }

    private func aboutLinkRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(EywaTheme.pink)
                .frame(width: 20)
            Text(title)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
            Spacer()
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
            Image(systemName: "arrow.up.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

#Preview {
    AboutView()
}
