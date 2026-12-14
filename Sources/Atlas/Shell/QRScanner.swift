import SwiftUI
import UIKit
import AVFoundation

/// A camera view that reads one QR code. The camera runs only while this view is on screen.
struct QRScanner: UIViewControllerRepresentable {
    /// Called on the main thread with a QR code's text. Return true to accept it (the camera then stops).
    let onCode: (String) -> Bool
    /// Called on the main thread when the camera is not allowed or not there.
    let onUnavailable: () -> Void

    func makeUIViewController(context: Context) -> QRScannerController {
        let c = QRScannerController()
        c.onCode = onCode
        c.onUnavailable = onUnavailable
        return c
    }

    func updateUIViewController(_ uiViewController: QRScannerController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: QRScannerController, coordinator: ()) {
        uiViewController.stopCamera()
    }
}

final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Bool)?
    var onUnavailable: (() -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "atlas.qr.session")
    private var preview: AVCaptureVideoPreviewLayer?
    private var configured = false
    private var finished = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if granted { self.configure(); self.startCamera() } else { self.onUnavailable?() }
                }
            }
        default:
            onUnavailable?()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startCamera()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopCamera()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    deinit {
        let s = session
        if s.isRunning { s.stopRunning() }
    }

    private func configure() {
        if configured { return }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            onUnavailable?()
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            onUnavailable?()
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        preview = layer
        configured = true
    }

    private func startCamera() {
        guard configured else { return }
        let s = session
        queue.async {
            if !s.isRunning { s.startRunning() }
        }
    }

    func stopCamera() {
        let s = session
        queue.async {
            if s.isRunning { s.stopRunning() }
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        if finished { return }
        for object in metadataObjects {
            if let code = object as? AVMetadataMachineReadableCodeObject, let text = code.stringValue, !text.isEmpty {
                if onCode?(text) == true {
                    finished = true
                    stopCamera()
                }
                return
            }
        }
    }
}
