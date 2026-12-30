import SwiftUI

struct LoginView: View {
    let defaultHomeserver: String
    let isBusy: Bool
    let errorMessage: String?
    let onSignIn: (_ homeserver: String, _ username: String, _ password: String) -> Void

    @State private var username: String = ""
    @State private var password: String = ""
    @State private var homeserver: String
    @State private var showServerOptions: Bool = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case username
        case password
        case homeserver
    }

    init(
        defaultHomeserver: String = EywaGuardPolicy.defaultServerDisplay,
        isBusy: Bool,
        errorMessage: String?,
        onSignIn: @escaping (_ homeserver: String, _ username: String, _ password: String) -> Void
    ) {
        self.defaultHomeserver = defaultHomeserver
        self.isBusy = isBusy
        self.errorMessage = errorMessage
        self.onSignIn = onSignIn
        _homeserver = State(initialValue: defaultHomeserver)
    }

    private var canSubmit: Bool {
        !isBusy
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(.teal.gradient)
                            .frame(width: 72, height: 72)
                        Image(systemName: "bubble.left.and.text.bubble.right.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(.white)
                    }
                    .shadow(color: .teal.opacity(0.28), radius: 12, y: 6)

                    Text("Eywa!")
                        .font(.system(size: 32, weight: .bold, design: .rounded))

                    Text("powered by Matrix")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 28)

                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Benutzername")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField("z. B. kind_max_ab12", text: $username)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .textContentType(.username)
                            #endif
                            .focused($focusedField, equals: .username)
                            .onSubmit { focusedField = .password }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Passwort")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        SecureField("z. B. wolke-sueden-2648", text: $password)
                            .textFieldStyle(.roundedBorder)
                            #if os(iOS)
                            .textContentType(.password)
                            #endif
                            .focused($focusedField, equals: .password)
                            .onSubmit(submit)
                    }

                    DisclosureGroup("Homeserver: \(homeserver)", isExpanded: $showServerOptions) {
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("eywa.chat", text: $homeserver)
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                #if os(iOS)
                                .textInputAutocapitalization(.never)
                                .keyboardType(.URL)
                                #endif
                                .focused($focusedField, equals: .homeserver)
                            Text("Standardmäßig verbindet sich Eywa! mit matrix.eywa.chat.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 6)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(20)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if let errorMessage, !errorMessage.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(errorMessage)
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button(action: submit) {
                    HStack(spacing: 8) {
                        if isBusy {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(isBusy ? "Anmelden…" : "Anmelden")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(!canSubmit)
                .keyboardShortcut(.defaultAction)

                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .foregroundStyle(.teal)
                    Text("Geschützt durch eywa! — Eltern sehen keine Chatverläufe.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: 400)
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            focusedField = .username
        }
    }

    private func submit() {
        guard canSubmit else { return }
        onSignIn(homeserver, username, password)
    }
}

#Preview {
    LoginView(isBusy: false, errorMessage: nil) { _, _, _ in }
}
