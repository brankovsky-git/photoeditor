import LinkPresentation
import UIKit

/// System share sheet, presented by UIKit from the front-most screen. On iPad it opens as a centred popover.
@MainActor enum SharePresenter {
    static func share(photo url: URL, preview: UIImage?) {
        // A readable file name instead of the internal "render.jpg".
        let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(AppConfig.appName) \(stamp).\(url.pathExtension)")
        try? FileManager.default.removeItem(at: copy)
        let ready = (try? FileManager.default.copyItem(at: url, to: copy)) != nil
        present(PhotoItem(url: ready ? copy : url, preview: preview))
    }
    static func share(link: URL) { present(link) }

    private static func present(_ item: Any) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              var top = scene.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            pop.permittedArrowDirections = []
        }
        top.present(sheet, animated: true)
    }

    private final class PhotoItem: NSObject, UIActivityItemSource {
        let url: URL, preview: UIImage?
        init(url: URL, preview: UIImage?) { self.url = url; self.preview = preview }
        func activityViewControllerPlaceholderItem(_ c: UIActivityViewController) -> Any { url }
        func activityViewController(_ c: UIActivityViewController, itemForActivityType t: UIActivity.ActivityType?) -> Any? { url }
        func activityViewControllerLinkMetadata(_ c: UIActivityViewController) -> LPLinkMetadata? {
            let m = LPLinkMetadata()
            m.title = url.deletingPathExtension().lastPathComponent
            if let preview { m.imageProvider = NSItemProvider(object: preview); m.iconProvider = NSItemProvider(object: preview) }
            return m
        }
    }
}
