import AVFoundation
import CoreImage
import SwiftUI
import ImageIO

nonisolated struct CameraStill: Sendable {
    let id = UUID()
    let image: CGImage

    func recognize() async throws -> ScannedFrame {
        let documents = try await ScannedDocument.recognize(in: CIImage(cgImage: image))
        return ScannedFrame(
            size: CGSize(width: image.width, height: image.height),
            documents: documents
        )
    }
}

struct CameraPreview: UIViewRepresentable {
    let scanner: CameraScanner
    let onRotation: (CGFloat) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = scanner.session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onRotation = onRotation
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.onRotation = onRotation
        view.updateRotation()
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var onRotation: ((CGFloat) -> Void)?
        private var rotation: CGFloat?

        override func layoutSubviews() {
            super.layoutSubviews()
            updateRotation()
        }

        func updateRotation() {
            guard let orientation = window?.windowScene?.effectiveGeometry.interfaceOrientation else { return }
            let angle: CGFloat
            switch orientation {
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if let connection = previewLayer.connection,
               connection.videoRotationAngle != angle,
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            if rotation != angle {
                rotation = angle
                onRotation?(angle)
            }
        }
    }
}

nonisolated final class CameraScanner: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private struct StillRequest {
        let id = UUID()
        let continuation: CheckedContinuation<CameraStill?, Never>
    }

    let session = AVCaptureSession()
    // Camera configuration and frame admission are confined to this queue.
    private let queue = DispatchQueue(label: "DeutschAssistant.camera", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private let imageContext = CIContext()
    private var configured = false
    private var rotation: CGFloat = 90
    private var generation = 0
    private var isRecognizing = false
    private var lastScan: TimeInterval = 0
    private var stillRequest: StillRequest?

    private let onFrame: @MainActor @Sendable (LiveWordFrame) -> Void
    private let onFailure: @MainActor @Sendable () -> Void

    init(
        onFrame: @escaping @MainActor @Sendable (LiveWordFrame) -> Void,
        onFailure: @escaping @MainActor @Sendable () -> Void
    ) {
        self.onFrame = onFrame
        self.onFailure = onFailure
    }

    func setRunning(_ shouldRun: Bool) {
        queue.async {
            guard shouldRun else {
                self.generation += 1
                self.completeStill(nil)
                if self.session.isRunning { self.session.stopRunning() }
                return
            }
            if !self.configured {
                self.configured = self.configure()
            }
            guard self.configured else {
                Task { @MainActor in self.onFailure() }
                return
            }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func captureStill() async -> CameraStill? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.session.isRunning, self.stillRequest == nil else {
                    continuation.resume(returning: nil)
                    return
                }
                let request = StillRequest(continuation: continuation)
                self.stillRequest = request
                self.queue.asyncAfter(deadline: .now() + 1.5) {
                    if self.stillRequest?.id == request.id {
                        self.completeStill(nil)
                    }
                }
            }
        }
    }

    private func completeStill(_ still: CameraStill?) {
        let request = stillRequest
        stillRequest = nil
        request?.continuation.resume(returning: still)
    }

    func setRotation(_ angle: CGFloat) {
        queue.async {
            guard self.rotation != angle else { return }
            self.rotation = angle
            self.generation += 1
        }
    }

    private func configure() -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        }

        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            return false
        }
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(0) {
            connection.videoRotationAngle = 0
        }
        output.setSampleBufferDelegate(self, queue: queue)
        return true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = ProcessInfo.processInfo.systemUptime
        guard stillRequest != nil || (!isRecognizing && time - lastScan >= 0.25),
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let angle = rotation
        let orientation: CGImagePropertyOrientation
        switch angle {
        case 0: orientation = .up
        case 180: orientation = .down
        case 270: orientation = .left
        default: orientation = .right
        }

        let image = CIImage(cvPixelBuffer: buffer).oriented(orientation)
        if stillRequest != nil {
            let still = imageContext.createCGImage(image, from: image.extent).map {
                CameraStill(image: $0)
            }
            completeStill(still)
            return
        }

        lastScan = time
        isRecognizing = true
        let generation = generation
        Task {
            let frame = await LiveWordFrame.recognize(in: image, rotation: angle)
            queue.async {
                self.isRecognizing = false
                guard self.generation == generation, self.session.isRunning else { return }
                Task { @MainActor in self.onFrame(frame) }
            }
        }
    }
}
