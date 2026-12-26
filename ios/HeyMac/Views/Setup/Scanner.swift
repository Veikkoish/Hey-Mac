import AVFoundation
import SwiftUI

/// Reads QR codes and nothing else.
struct Scanner: UIViewRepresentable {
    enum Access { case ready, ask, denied, missing }
    let found: (String) -> Void

    static var access: Access {
        #if DEBUG
        // Simulators have no camera to deny.
        if Launch.has("camera-denied") { return .denied }
        if Launch.has("camera-ask") { return .ask }
        #endif
        guard AVCaptureDevice.default(for: .video) != nil else { return .missing }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .ready
        case .notDetermined: return .ask
        default: return .denied
        }
    }

    static func ask() async { _ = await AVCaptureDevice.requestAccess(for: .video) }

    func makeUIView(context: Context) -> Preview { Preview(found: found) }
    func updateUIView(_ view: Preview, context: Context) { view.found = found }
    static func dismantleUIView(_ view: Preview, coordinator: ()) { view.stop() }

    final class Preview: UIView, AVCaptureMetadataOutputObjectsDelegate {
        var found: (String) -> Void
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "camera")

        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        init(found: @escaping (String) -> Void) {
            self.found = found
            super.init(frame: .zero)
            backgroundColor = .black
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
                  session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            guard output.availableMetadataObjectTypes.contains(.qr) else { return }
            output.metadataObjectTypes = [.qr]
            let preview = layer as! AVCaptureVideoPreviewLayer
            preview.session = session
            preview.videoGravity = .resizeAspectFill
            nonisolated(unsafe) let running = session
            queue.async { running.startRunning() }
        }

        required init?(coder: NSCoder) { nil }

        func stop() {
            nonisolated(unsafe) let running = session
            queue.async { running.stopRunning() }
        }

        nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard let text = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
            MainActor.assumeIsolated { found(text) }
        }
    }
}
