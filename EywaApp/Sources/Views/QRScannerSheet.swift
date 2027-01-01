import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
import AVFoundation
#endif

struct QRScannerSheet: View {
    let onDetectedLink: (EywaLoginLink) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var manualLinkText: String = ""
    @State private var showImageImporter: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                #if os(iOS)
                IOSQRCameraView { payload in
                    handlePayload(payload)
                }
                .frame(height: 280)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(EywaTheme.pink, lineWidth: 2)
                )
                .padding(.horizontal)
                #else
                VStack(spacing: 10) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 48))
                        .foregroundStyle(EywaTheme.pink)
                    Text("Scanne einen Eywa!-QR-Code aus einem Bild oder füge den Anmelde-Link aus dem Eltern-Dashboard ein.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 12)
                .padding(.horizontal)
                #endif

                Button {
                    showImageImporter = true
                } label: {
                    Label("QR-Code aus Bild lesen", systemImage: "photo.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(EywaTheme.pink)
                .padding(.horizontal)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Oder eywa://-Link einfügen")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    HStack {
                        TextField("eywa://login?user=kind_…&hs=eywa.chat", text: $manualLinkText)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                        Button("Übernehmen") {
                            handlePayload(manualLinkText)
                        }
                        .disabled(manualLinkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.horizontal)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal)
                }

                Spacer()
            }
            .padding(.vertical)
            .navigationTitle("QR-Code-Anmeldung")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showImageImporter,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    if let payload = QRImageDecoder.decodePayload(from: url) {
                        handlePayload(payload)
                    } else {
                        errorMessage = "Im ausgewählten Bild wurde kein QR-Code erkannt."
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
    }

    private func handlePayload(_ payload: String) {
        if let link = EywaLoginLink.parse(string: payload) {
            onDetectedLink(link)
            dismiss()
        } else {
            errorMessage = "Kein gültiger Eywa!-Anmelde-Link (erwartet eywa://login?user=…)."
        }
    }
}

#if os(iOS)
private struct IOSQRCameraView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerVC {
        let vc = ScannerVC()
        vc.onCode = onCode
        return vc
    }

    func updateUIViewController(_ uiViewController: ScannerVC, context: Context) {}

    final class ScannerVC: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        private let session = AVCaptureSession()
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var didEmit = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black

            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input)
            else { return }
            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]

            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.frame = view.bounds
            view.layer.addSublayer(preview)
            self.previewLayer = preview

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.session.startRunning()
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            previewLayer?.frame = view.bounds
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if session.isRunning {
                session.stopRunning()
            }
        }

        nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let string = readable.stringValue
            else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.didEmit else { return }
                self.didEmit = true
                self.session.stopRunning()
                self.onCode?(string)
            }
        }
    }
}
#endif
