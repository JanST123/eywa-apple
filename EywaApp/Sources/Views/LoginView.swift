import SwiftUI

struct LoginView: View {
    let defaultHomeserver: String
    let pendingLoginLink: EywaLoginLink?
    let isBusy: Bool
    let errorMessage: String?
    let onSignIn: (_ homeserver: String, _ username: String, _ password: String) -> Void
    let onQRLoginLink: (EywaLoginLink) -> Void

    @State private var username: String = ""
    @State private var password: String = ""
    @State private var homeserver: String
    @State private var showManualLogin: Bool = false
    @State private var showServerOptions: Bool = false
    @State private var showQRScanner: Bool = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case username
        case password
        case homeserver
    }

    init(
        defaultHomeserver: String = EywaGuardPolicy.defaultServerDisplay,
        pendingLoginLink: EywaLoginLink? = nil,
        isBusy: Bool,
        errorMessage: String?,
        onSignIn: @escaping (_ homeserver: String, _ username: String, _ password: String) -> Void,
        onQRLoginLink: @escaping (EywaLoginLink) -> Void = { _ in }
    ) {
        self.defaultHomeserver = defaultHomeserver
        self.pendingLoginLink = pendingLoginLink
        self.isBusy = isBusy
        self.errorMessage = errorMessage
        self.onSignIn = onSignIn
        self.onQRLoginLink = onQRLoginLink
        _homeserver = State(initialValue: pendingLoginLink?.homeserver ?? defaultHomeserver)
        _username = State(initialValue: pendingLoginLink?.username ?? "")
        _password = State(initialValue: pendingLoginLink?.password ?? "")
        _showManualLogin = State(initialValue: pendingLoginLink != nil && (pendingLoginLink?.password?.isEmpty ?? true))
    }

    private var canSubmit: Bool {
        !isBusy
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    private var qrButtonTitle: String {
        #if os(iOS)
        return "QR-Code scannen"
        #else
        return "Mit QR-Code oder Link anmelden"
        #endif
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    EywaLogoView(size: 92)

                    Text("powered by Matrix")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 28)

                // Primary QR-Code onboarding card
                VStack(spacing: 14) {
                    VStack(spacing: 6) {
                        Text("Schnell anmelden")
                            .font(.headline)
                        Text("Scanne einfach den QR-Code aus dem Eywa!-Eltern-Dashboard.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        showQRScanner = true
                    } label: {
                        HStack(spacing: 8) {
                            if isBusy && !showManualLogin {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "qrcode.viewfinder")
                                    .font(.headline)
                            }
                            Text(isBusy && !showManualLogin ? "Anmelden…" : qrButtonTitle)
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(EywaTheme.pink)
                    .disabled(isBusy)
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

                // Collapsible manual username/password/homeserver login
                DisclosureGroup(isExpanded: $showManualLogin) {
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

                        Button(action: submit) {
                            HStack(spacing: 8) {
                                if isBusy && showManualLogin {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text(isBusy && showManualLogin ? "Anmelden…" : "Anmelden")
                                    .font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(EywaTheme.pink)
                        .disabled(!canSubmit)
                        .keyboardShortcut(.defaultAction)
                    }
                    .padding(.top, 12)
                } label: {
                    Label("Mit Benutzername & Passwort anmelden", systemImage: "keyboard")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .foregroundStyle(EywaTheme.pink)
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
        .onChange(of: showManualLogin) { _, expanded in
            if expanded {
                focusedField = username.isEmpty ? .username : .password
            }
        }
        .onChange(of: pendingLoginLink) { _, link in
            guard let link else { return }
            homeserver = link.homeserver
            username = link.username
            if let pw = link.password, !pw.isEmpty {
                password = pw
            } else {
                showManualLogin = true
                focusedField = .password
            }
        }
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheet { link in
                onQRLoginLink(link)
            }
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
