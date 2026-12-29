import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Drawn on the device. Always dark on white, because a camera has to read it at night too.
struct QrCode: View {
    let text: String

    private var image: UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }.map { UIImage(cgImage: $0) }
    }

    var body: some View {
        if let image {
            Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 260)
                .padding(18).background(.white, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
                .accessibilityElement().accessibilityLabel("QR code for the next device").accessibilityIdentifier("qr")
        }
    }
}

/// Looks for one QR code. The camera is asked for when this opens and never before; no picture is kept.
struct QrScanner: View {
    let found: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var state = State.asking

    private enum State { case asking, looking, refused, absent }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .asking: Color.clear
                case .looking: CameraView { found($0); dismiss() }.ignoresSafeArea(edges: .bottom).accessibilityLabel("Camera")
                case .refused:
                    message("Folio may not use the camera. You can allow it in the device's settings, or type the code instead.") {
                        Button("Open the device's settings") { URL(string: UIApplication.openSettingsURLString).map { openURL($0) } }.buttonStyle(MainButton())
                    }
                case .absent: message("There is no camera here that Folio can use. Type or paste the code instead.") {}
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.ivory)
            .navigationTitle("Scan the code").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(Palette.ink)
        .task {
            #if DEBUG
            // A simulator has no camera.
            if let text = ProcessInfo.processInfo.environment["FOLIO_TEST_SCAN"] {
                found(text)
                return dismiss()
            }
            #endif
            guard AVCaptureDevice.default(for: .video) != nil else { return state = .absent }
            state = await AVCaptureDevice.requestAccess(for: .video) ? .looking : .refused
        }
    }

    private func message(_ text: LocalizedStringKey, @ViewBuilder button: () -> some View) -> some View {
        VStack(spacing: 18) {
            Text(text).font(.folio(16)).foregroundStyle(Palette.text).multilineTextAlignment(.center).accessibilityIdentifier("camera-message")
            button()
        }
        .frame(maxWidth: 420).padding(24)
    }
}

private struct CameraView: UIViewRepresentable {
    let found: (String) -> Void

    func makeUIView(context _: Context) -> Preview { Preview(found: found) }
    func updateUIView(_: Preview, context _: Context) {}
    static func dismantleUIView(_ view: Preview, coordinator _: ()) { view.stop() }

    final class Preview: UIView, AVCaptureMetadataOutputObjectsDelegate {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        private var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private let session = AVCaptureSession()
        private let work = DispatchQueue(label: "camera")
        private var found: ((String) -> Void)?
        private var turning: AVCaptureDevice.RotationCoordinator?
        private var watching: NSKeyValueObservation?

        init(found: @escaping (String) -> Void) {
            self.found = found
            super.init(frame: .zero)
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = output.availableMetadataObjectTypes.filter { $0 == .qr }
            preview.session = session
            preview.videoGravity = .resizeAspectFill
            // An iPad is held any way round.
            let turning = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: preview)
            self.turning = turning
            watching = turning.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] turning, _ in
                let angle = turning.videoRotationAngleForHorizonLevelPreview
                DispatchQueue.main.async {
                    guard let connection = self?.preview.connection, connection.isVideoRotationAngleSupported(angle) else { return }
                    connection.videoRotationAngle = angle
                }
            }
            work.async { [session] in session.startRunning() }
        }
        @available(*, unavailable) required init?(coder _: NSCoder) { nil }

        func stop() {
            found = nil
            work.async { [session] in session.stopRunning() }
        }
        func metadataOutput(_: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from _: AVCaptureConnection) {
            guard let text = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first, let found else { return }
            self.found = nil
            found(text)
        }
    }
}
