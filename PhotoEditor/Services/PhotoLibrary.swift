import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum PhotoLibrary {
    /// Asks once; `false` means the person has to open Settings.
    static func requestRead() async -> Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited: return true
        case .notDetermined:
            let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            return s == .authorized || s == .limited
        default: return false
        }
    }

    enum SaveError: Error { case denied, encoding }

    static func save(_ image: CGImage) async throws {
        var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
        guard status == .authorized || status == .limited else { throw SaveError.denied }
        guard let file = ImageFile.encode(image, quality: 0.95) else { throw SaveError.encoding }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: file.data, options: nil)
        }
    }
}

/// System picker, always dark (as noted in the Figma file).
struct GalleryPicker: UIViewControllerRepresentable {
    let onPick: (NSItemProvider?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        let vc = PHPickerViewController(configuration: config)
        vc.overrideUserInterfaceStyle = .dark
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (NSItemProvider?) -> Void
        init(onPick: @escaping (NSItemProvider?) -> Void) { self.onPick = onPick }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onPick(results.first?.itemProvider)
        }
    }
}

/// Loads the picked photo (possibly from iCloud) with progress and cancellation.
@MainActor @Observable final class PhotoImporter {
    var fraction: Double = 0
    var preview: UIImage?
    @ObservationIgnored private var progress: Progress?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    func load(_ provider: NSItemProvider) async -> CGImage? {
        provider.loadPreviewImage(options: nil) { [weak self] item, _ in
            guard let img = item as? UIImage else { return }
            Task { @MainActor in self?.preview = img }
        }
        let data: Data? = await withCheckedContinuation { c in
            let p = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { d, _ in c.resume(returning: d) }
            progress = p
            observation = p.observe(\.fractionCompleted) { [weak self] p, _ in
                let f = p.fractionCompleted
                Task { @MainActor in self?.fraction = max(self?.fraction ?? 0, f * 0.8) }
            }
        }
        guard let data, !Task.isCancelled else { return nil }
        fraction = 0.85
        let img = await Task.detached(priority: .userInitiated) { ImageFile.load(data, maxPixel: ImageFile.workingSize) }.value
        fraction = 1
        return Task.isCancelled ? nil : img
    }
    func cancel() { progress?.cancel() }
}
