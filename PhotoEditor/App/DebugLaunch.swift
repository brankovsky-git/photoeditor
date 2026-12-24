#if DEBUG
import UIKit

/// Launch arguments used by the UI tour (and handy while designing):
///   -start splash|onboarding1…3|paywall|home|projects|settings|import|review|menu|delete|photosDenied|cameraDenied|source|editor
///   -samples            fills the library with the photos from the Figma file
///   -tool adjust|filters|retouch|crop|remove|frame   -mode people|brush|background   -photo sample_people
///   -editorState removing|saved|failed|retry|export
enum DebugLaunch {
    private static let args = ProcessInfo.processInfo.arguments

    static func value(_ key: String) -> String? {
        guard let i = args.firstIndex(of: "-" + key), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    static var start: String? { value("start") }
    static var samples: Bool { args.contains("-samples") }

    static func makeStore() -> ProjectStore {
        guard start != nil || samples else { return ProjectStore() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("UITour", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        let store = ProjectStore(directory: dir)
        if samples {
            let names = ["sample_petal", "sample_violet", "sample_eye", "sample_beret", "sample_amber",
                         "sample_flowers", "sample_hoops", "sample_neon"]
            for (i, name) in names.enumerated() {
                guard let image = UIImage(named: name)?.cgImage else { continue }
                store.addSample(image, date: Date().addingTimeInterval(i < 2 ? -86_400 : Double(i)))
            }
        }
        return store
    }

    static var photo: CGImage? { UIImage(named: value("photo") ?? "sample_beret")?.cgImage }
}
#endif
