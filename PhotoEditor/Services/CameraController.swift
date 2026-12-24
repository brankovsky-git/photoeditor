import AVFoundation
import UIKit

/// Thin wrapper around AVCaptureSession. All session work happens on its own queue.
@Observable final class CameraController: NSObject, @unchecked Sendable {
    enum Status { case starting, running, denied, unavailable }
    private(set) var status: Status = .starting
    private(set) var zooms: [CGFloat] = [1]          // as shown to the user: 0.5, 1, 3…
    private(set) var zoom: CGFloat = 1
    private(set) var hasFlash = false
    var flashOn = false

    @ObservationIgnored let session = AVCaptureSession()
    @ObservationIgnored private let output = AVCapturePhotoOutput()
    @ObservationIgnored private let queue = DispatchQueue(label: "camera")
    @ObservationIgnored private var device: AVCaptureDevice?
    @ObservationIgnored private var position: AVCaptureDevice.Position = .back
    @ObservationIgnored private var wideFactor: CGFloat = 1
    @ObservationIgnored private var completion: ((CGImage?) -> Void)?

    @MainActor func start() async {
        #if DEBUG
        if DebugLaunch.start == "cameraDenied" { status = .denied; return }
        #endif
        guard await AVCaptureDevice.requestAccess(for: .video) else { status = .denied; return }
        configure()
    }
    func stop() { queue.async { [session] in session.stopRunning() } }

    @MainActor func flip() { position = position == .back ? .front : .back; configure() }

    private func configure() {
        let position = position
        queue.async { [self] in
            let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
            guard let cam = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: position).devices.first,
                  let input = try? AVCaptureDeviceInput(device: cam) else {
                DispatchQueue.main.async { self.status = .unavailable }
                return
            }
            session.beginConfiguration()
            session.sessionPreset = .photo
            session.inputs.forEach(session.removeInput)
            if session.canAddInput(input) { session.addInput(input) }
            if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()

            // On multi-lens cameras factor 1.0 is the ultra-wide lens; the first switch-over is what people call "1×".
            let ultraWide = cam.deviceType == .builtInTripleCamera || cam.deviceType == .builtInDualWideCamera
            let switches = cam.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
            let wide = ultraWide ? (switches.first ?? 1) : 1
            var steps: [CGFloat] = ultraWide ? [1 / wide, 1] : [1]
            if let tele = ultraWide ? switches.dropFirst().first : switches.first { steps.append(tele / wide) }
            device = cam; wideFactor = wide
            setFactor(1)
            if !session.isRunning { session.startRunning() }
            DispatchQueue.main.async { self.zooms = steps; self.zoom = 1; self.hasFlash = cam.hasFlash; self.status = .running }
        }
    }

    @MainActor func setZoom(_ z: CGFloat) {
        zoom = z
        queue.async { [self] in setFactor(z) }
    }
    private func setFactor(_ z: CGFloat) {
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        d.videoZoomFactor = min(max(z * wideFactor, d.minAvailableVideoZoomFactor), d.maxAvailableVideoZoomFactor)
        d.unlockForConfiguration()
    }

    @MainActor func capture(rotation: CGFloat, _ done: @escaping (CGImage?) -> Void) {
        guard status == .running, completion == nil else { return }
        completion = done
        let flash = flashOn && hasFlash, mirror = position == .front
        queue.async { [self] in
            if let c = output.connection(with: .video) {
                if c.isVideoRotationAngleSupported(rotation) { c.videoRotationAngle = rotation }
                if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = mirror }
            }
            let s = AVCapturePhotoSettings()
            s.flashMode = flash ? .on : .off
            output.capturePhoto(with: s, delegate: self)
        }
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let img = photo.fileDataRepresentation().flatMap { ImageFile.load($0, maxPixel: ImageFile.workingSize) }
        DispatchQueue.main.async { self.completion?(img); self.completion = nil }
    }
}
