import SwiftUI

/// Everything between "Edit photo" and the finished picture lives in one full-screen cover:
/// gallery or camera → import / review → editor.
struct StudioFlow: View {
    enum Start: Identifiable {
        case gallery, camera, project(Project)
        #if DEBUG
        case debug(CGImage)
        #endif
        var id: String {
            switch self {
            case .gallery: "gallery"
            case .camera: "camera"
            case .project(let p): p.id.uuidString
            #if DEBUG
            case .debug: "debug"
            #endif
            }
        }
    }
    private enum Step { case loading, gallery, camera, importing(NSItemProvider), review(CGImage), editor(EditorModel), failed, debugImport(UIImage) }

    @Environment(ProjectStore.self) private var store
    let start: Start
    let onClose: () -> Void
    @State private var step: Step = .loading

    var body: some View {
        GeometryReader { geo in
            Group {
                switch step {
                case .loading: ProgressView().tint(.lime).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .gallery:
                    GalleryPicker { p in if let p { step = .importing(p) } else { onClose() } }.ignoresSafeArea()
                case .camera:
                    CameraView(onCapture: { step = .review($0) }, onCancel: onClose)
                case .importing(let p):
                    ImportView(provider: p, onDone: { img in
                        if let img { step = .editor(EditorModel(photo: img)) } else { step = .failed }
                    }, onCancel: onClose)
                case .debugImport(let img):
                    ImportScreen(preview: img, fraction: 0.75, onCancel: onClose)
                case .review(let img):
                    ReviewView(photo: img, onRetake: { step = .camera }, onUse: { step = .editor(EditorModel(photo: img)) })
                case .editor(let model):
                    EditorView(model: model, onClose: onClose)
                case .failed:
                    DialogCard(icon: "ic_warning", tint: .lilac, title: "Can't open this photo", message: "The file may be damaged or still in iCloud. Check your connection and try again.",
                               primary: "Choose another", onPrimary: { step = .gallery }, onSecondary: onClose)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .environment(\.metrics, UIMetrics(size: geo.size))
        }
        .background { AppBackground() }
        .task { await begin() }
    }

    private func begin() async {
        guard case .loading = step else { return }
        switch start {
        case .gallery: step = .gallery
        case .camera: step = .camera
        case .project(let p):
            await Task.yield()
            guard let saved = store.open(p) else { step = .failed; return }
            step = .editor(EditorModel(saved, id: p.id))
        #if DEBUG
        case .debug(let img): debug(img)
        #endif
        }
    }

    #if DEBUG
    private func debug(_ img: CGImage) {
        switch DebugLaunch.start {
        case "import": step = .debugImport(UIImage(cgImage: img))
        case "review": step = .review(img)
        default:
            let model = EditorModel(photo: img)
            if let m = DebugLaunch.value("mode").flatMap(RemoveMode.init) { model.removeMode = m }
            if let t = DebugLaunch.value("tool").flatMap(EditorTool.init) {
                model.tool = t
                switch t {
                case .adjust: model.apply { $0[.brightness] = 25 }
                case .filters: model.apply { $0.filter = .matte; $0.filterIntensity = 80 }
                case .frame: model.apply { $0.frame = .cream }
                case .crop: model.apply { $0.geometry.apply(.r3x4, imageSize: CGSize(width: img.width, height: img.height)) }
                case .retouch: model.apply { $0[.smooth] = 50 }
                case .remove: break
                case .background: model.apply { $0.background = .gradient(.sunset) }
                case .light: model.apply { $0.light = StudioLight() }
                case .vhs: model.apply { $0.vhs = VHSEffect() }
                }
            }
            switch DebugLaunch.value("editorState") {
            case "removing": model.overlay = .removing
            case "saved": model.overlay = .saved
            case "failed": model.overlay = .failed
            case "retry": model.needsRetry = true
            case "export": model.exportIssue = .denied
            default: break
            }
            step = .editor(model)
        }
    }
    #endif
}

struct ImportView: View {
    let provider: NSItemProvider
    let onDone: (CGImage?) -> Void
    let onCancel: () -> Void
    @State private var importer = PhotoImporter()

    var body: some View {
        ImportScreen(preview: importer.preview, fraction: importer.fraction) { importer.cancel(); onCancel() }
            .task {
                let started = Date()
                let img = await importer.load(provider)
                let left = 0.9 - Date().timeIntervalSince(started)
                if left > 0 { try? await Task.sleep(for: .seconds(left)) }
                if !Task.isCancelled { onDone(img) }
            }
    }
}

struct ImportScreen: View {
    @Environment(\.metrics) private var m
    let preview: UIImage?
    let fraction: Double
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: m.s(22)) {
            Color.surface
                .overlay { if let preview { Image(uiImage: preview).resizable().scaledToFill().allowsHitTesting(false) } }
                .overlay(Color.black.opacity(0.2))
                .overlay { Spinner() }
                .frame(width: m.s(112), height: m.s(112))
                .clipShape(.rect(cornerRadius: m.s(34), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: m.s(34), style: .continuous).stroke(Color.hairline))
                .shadow(color: .lime.opacity(0.18), radius: m.s(30), y: m.s(22))
            Text("Importing ...").jakarta(24, .extraBold).foregroundStyle(.cream).padding(.top, m.s(8))
            Text("Preparing your image for the studio. This only takes a moment.").jakarta(13).foregroundStyle(.muted)
                .lineSpacing(m.s(3.5)).multilineTextAlignment(.center).frame(width: m.s(250))
            Capsule().fill(Color.hairline).frame(width: m.s(220), height: m.s(3))
                .overlay(alignment: .leading) { Capsule().fill(.lime).frame(width: m.s(220) * max(0.04, fraction)) }
                .animation(.easeOut(duration: 0.3), value: fraction)
                .padding(.top, m.s(12))
                .accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(Int(fraction * 100)) percent")
            Button(action: onCancel) {
                Text("CANCEL").mono(10).tracking(1.2).foregroundStyle(.muted).frame(minWidth: 88, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct Spinner: View {
        @Environment(\.metrics) private var m
        @State private var on = false
        var body: some View {
            Circle().stroke(.white.opacity(0.25), lineWidth: m.s(4))
                .overlay(Circle().trim(from: 0, to: 0.25).stroke(.white, style: StrokeStyle(lineWidth: m.s(4), lineCap: .round))
                    .rotationEffect(.degrees(on ? 270 : -90)).animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: on))
                .frame(width: m.s(44), height: m.s(44)).onAppear { on = true }
        }
    }
}

struct ReviewView: View {
    @Environment(\.metrics) private var m
    let photo: CGImage
    let onRetake: () -> Void
    let onUse: () -> Void

    var body: some View {
        ZStack {
            Color.ink
            Image(uiImage: UIImage(cgImage: photo)).resizable()
                .aspectRatio(contentMode: m.isRegular ? .fit : .fill)
                .frame(width: m.size.width).frame(maxHeight: .infinity).clipped().allowsHitTesting(false)
                .accessibilityLabel("Captured photo")
        }
        .ignoresSafeArea()
        .overlay(alignment: .bottom) {
            HStack(spacing: m.s(8)) {
                Button(action: onRetake) {
                    Text("Retake").jakarta(13, .extraBold).foregroundStyle(.cream).frame(maxWidth: .infinity, minHeight: m.s(52))
                        .glassSurface(RoundedRectangle(cornerRadius: m.s(24), style: .continuous), fill: .ink.opacity(0.45), stroke: .white.opacity(0.2))
                }
                .buttonStyle(PressStyle()).accessibilityIdentifier("retake")
                MainButton(title: "Use photo", action: onUse).accessibilityIdentifier("usePhoto")
            }
            .frame(maxWidth: m.isRegular ? m.s(400) : .infinity)
            .padding(.horizontal, m.margin).padding(.bottom, m.s(m.isShort ? 16 : 22))
        }
    }
}
