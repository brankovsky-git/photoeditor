import AVFoundation
import SwiftUI

struct CameraView: View {
    @Environment(\.metrics) private var m
    @State private var camera = CameraController()
    @State private var shutter = false
    let onCapture: (CGImage) -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if m.isSideBySide {
                HStack(spacing: 0) { finder; controls(vertical: true).frame(width: m.s(130)) }
            } else {
                VStack(spacing: 0) {
                    HStack { flashButton; Spacer() }.padding(.horizontal, 12).frame(height: 52)
                    finder
                    controls(vertical: false)
                }
            }
        }
        .modalLayer(camera.status == .denied) { PermissionDialog(kind: .camera, onCancel: onCancel) }
        .modalLayer(camera.status == .unavailable) {
            DialogCard(icon: "ic_camera", tint: .lilac, title: "Camera is unavailable", message: "This device has no camera, or another app is using it.",
                       primary: "Try again", onPrimary: { Task { await camera.start() } }, onSecondary: onCancel)
        }
        .task { await camera.start() }
        .onDisappear { camera.stop() }
        .statusBarHidden(!m.isRegular)
    }

    private var finder: some View {
        CameraPreview(session: camera.session)
            .overlay(Color.black.opacity(shutter ? 1 : 0))
            .overlay(alignment: .bottom) {
                if camera.zooms.count > 1 {
                    HStack(spacing: 8) {
                        ForEach(camera.zooms, id: \.self) { z in
                            let on = z == camera.zoom
                            Button { camera.setZoom(z) } label: {
                                Text(label(z) + (on ? "×" : "")).font(.system(size: on ? 13 : 11, weight: .semibold))
                                    .foregroundStyle(on ? .yellow : .white).frame(width: on ? 38 : 30, height: on ? 38 : 30)
                                    .background(.black.opacity(0.45), in: Circle()).frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Zoom \(label(z))")
                        }
                    }
                    .padding(.bottom, 14)
                }
            }
    }

    private func controls(vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        return VStack(spacing: m.s(14)) {
            if vertical { flashButton }
            Text("PHOTO").font(.system(size: 13, weight: .medium)).foregroundStyle(.yellow)
            layout {
                Button("Cancel", action: onCancel).font(.system(size: 18)).foregroundStyle(.white)
                    .frame(width: 80, height: 44).accessibilityIdentifier("cameraCancel")
                Spacer()
                Button(action: shoot) {
                    Circle().fill(.white).frame(width: 60, height: 60).padding(4).overlay(Circle().stroke(.white, lineWidth: 4)).padding(4)
                }
                .buttonStyle(PressStyle()).accessibilityLabel("Take photo").disabled(camera.status != .running)
                Spacer()
                Button { camera.flip() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 20)).foregroundStyle(.white)
                        .frame(width: 48, height: 48).background(.white.opacity(0.14), in: Circle()).frame(width: 80)
                }
                .accessibilityLabel("Switch camera")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, m.s(16))
    }

    private var flashButton: some View {
        Button { camera.flashOn.toggle() } label: {
            Image(systemName: camera.flashOn ? "bolt.fill" : "bolt.slash.fill").font(.system(size: 19)).foregroundStyle(camera.flashOn ? .yellow : .white).frame(width: 44, height: 44)
        }
        .opacity(camera.hasFlash ? 1 : 0).accessibilityLabel(camera.flashOn ? "Flash on" : "Flash off")
    }

    private func label(_ z: CGFloat) -> String { z == z.rounded() ? "\(Int(z))" : String(format: "%.1f", Double(z)) }

    private func shoot() {
        withAnimation(.linear(duration: 0.05)) { shutter = true }
        withAnimation(.linear(duration: 0.15).delay(0.08)) { shutter = false }
        camera.capture(rotation: Orientation.captureAngle) { if let img = $0 { onCapture(img) } }
    }
}

private enum Orientation {
    /// iPhone UI is portrait-only, so the device orientation decides; iPads follow the interface.
    @MainActor static var captureAngle: CGFloat {
        switch UIDevice.current.orientation {
        case .landscapeLeft: return 0
        case .landscapeRight: return 180
        case .portraitUpsideDown: return 270
        case .portrait: return 90
        default: return interfaceAngle
        }
    }
    @MainActor static var interfaceAngle: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        switch scene?.interfaceOrientation {
        case .landscapeRight: return 0
        case .landscapeLeft: return 180
        case .portraitUpsideDown: return 270
        default: return 90
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            let a = Orientation.interfaceAngle
            if let c = preview.connection, c.isVideoRotationAngleSupported(a) { c.videoRotationAngle = a }
        }
    }
    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView(); v.preview.session = session; v.preview.videoGravity = .resizeAspectFill
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        return v
    }
    func updateUIView(_ v: PreviewView, context: Context) { v.setNeedsLayout() }
}
