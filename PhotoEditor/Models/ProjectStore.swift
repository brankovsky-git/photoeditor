import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

struct Project: Identifiable, Codable, Hashable {
    var id = UUID()
    var createdAt = Date()
    var updatedAt = Date()
}

/// A project read from disk: the photo to show, its recipe and everything needed to undo removals.
struct OpenedProject {
    /// The photo at `state.revision`.
    let photo: CGImage
    let state: EditState
    /// Encoded photo per revision, exactly as stored.
    let sources: [Int: Data]
    /// Oldest first; the last one is `state.revision`.
    let revisions: [Int]
}

/// Saved photos. Each project is a folder: source.* (the original), removal-N.* (the photo after removal N),
/// revisions.json (their order), state.json, render.*, thumb.jpg.
/// Projects of earlier versions have no revisions.json: their source already contains the removals.
@Observable final class ProjectStore {
    private(set) var projects: [Project] = []
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let thumbs = NSCache<NSString, UIImage>()

    init(directory: URL? = nil) {
        root = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL), let list = try? JSONDecoder().decode([Project].self, from: data) {
            projects = list.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    private var indexURL: URL { root.appendingPathComponent("index.json") }
    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func file(_ id: UUID, _ base: String) -> URL? {
        ["png", "jpg"].map { folder(id).appendingPathComponent("\(base).\($0)") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
    private func persist(_ list: [Project]) throws {
        try JSONEncoder().encode(list).write(to: indexURL, options: .atomic)
        projects = list.sorted { $0.updatedAt > $1.updatedAt }
    }

    // MARK: Reading

    func renderURL(_ p: Project) -> URL? { file(p.id, "render") }

    func thumbnail(_ p: Project) -> UIImage? {
        let key = "\(p.id)-\(p.updatedAt.timeIntervalSince1970)" as NSString
        if let hit = thumbs.object(forKey: key) { return hit }
        guard let img = UIImage(contentsOfFile: folder(p.id).appendingPathComponent("thumb.jpg").path) else { return nil }
        thumbs.setObject(img, forKey: key)
        return img
    }

    func open(_ p: Project) -> OpenedProject? {
        guard let url = file(p.id, "source"), let original = try? Data(contentsOf: url) else { return nil }
        let dir = folder(p.id)
        let recipe = try? Data(contentsOf: dir.appendingPathComponent("state.json"))
        var state = recipe.flatMap { try? JSONDecoder().decode(EditState.self, from: $0) } ?? EditState()
        var sources: [Int: Data] = [:], revisions: [Int] = []
        if let data = try? Data(contentsOf: dir.appendingPathComponent("revisions.json")),
           let list = try? JSONDecoder().decode([Int].self, from: data), let first = list.first, list.last == state.revision {
            sources[first] = original
            for r in list.dropFirst() { sources[r] = file(p.id, "removal-\(r)").flatMap { try? Data(contentsOf: $0) } }
            revisions = list.filter { sources[$0] != nil }
        } else {
            state.revision = 0                  // saved by an earlier version: removals are baked into source
            sources[0] = original
            revisions = [0]
        }
        guard let photo = sources[state.revision].flatMap({ ImageFile.load($0, maxPixel: ImageFile.workingSize) }) else { return nil }
        return OpenedProject(photo: photo, state: state, sources: sources, revisions: revisions)
    }

    // MARK: Writing

    /// Slow part of saving (encoding and writing). Safe to run in the background: it only touches a new temporary folder,
    /// so a failed save never damages an existing project.
    /// `sources`: the encoded photo of every revision that can still be undone, the original first.
    static func stage(sources: [(revision: Int, data: Data)], state: EditState, render: CGImage) throws -> URL {
        guard let original = sources.first else { throw CocoaError(.fileWriteUnknown) }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("project-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        do {
            try ImageFile.write(original.data, to: tmp, name: "source")
            for s in sources.dropFirst() { try ImageFile.write(s.data, to: tmp, name: "removal-\(s.revision)") }
            try JSONEncoder().encode(sources.map(\.revision)).write(to: tmp.appendingPathComponent("revisions.json"))
            try ImageFile.write(render, to: tmp, name: "render", quality: 0.95)       // this file also goes to Photos
            guard let data = ImageFile.thumbnail(render, maxPixel: 700).jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: tmp.appendingPathComponent("thumb.jpg"))
            try JSONEncoder().encode(state).write(to: tmp.appendingPathComponent("state.json"))
            return tmp
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }

    /// A photo without removals.
    static func stage(source: CGImage, state: EditState, render: CGImage) throws -> URL {
        guard let e = ImageFile.encode(source, quality: 0.97) else { throw CocoaError(.fileWriteUnknown) }
        return try stage(sources: [(state.revision, e.data)], state: state, render: render)
    }

    /// Fast part: swaps the staged folder in and updates the index.
    @discardableResult
    func commit(staged: URL, id: UUID?, date: Date = Date()) throws -> Project {
        let fm = FileManager.default
        var project = projects.first { $0.id == id } ?? Project(createdAt: date)
        project.updatedAt = date
        let dst = folder(project.id)
        if fm.fileExists(atPath: dst.path) { _ = try fm.replaceItemAt(dst, withItemAt: staged) } else { try fm.moveItem(at: staged, to: dst) }
        try persist(projects.filter { $0.id != project.id } + [project])
        return project
    }

    func duplicate(_ p: Project) {
        let copy = Project()
        guard (try? FileManager.default.copyItem(at: folder(p.id), to: folder(copy.id))) != nil else { return }
        try? persist(projects + [copy])
    }

    func delete(_ p: Project) {
        try? persist(projects.filter { $0.id != p.id })
        try? FileManager.default.removeItem(at: folder(p.id))
    }

    #if DEBUG
    func addSample(_ img: CGImage, date: Date) {
        guard let dir = try? Self.stage(source: img, state: EditState(), render: img) else { return }
        _ = try? commit(staged: dir, id: nil, date: date)
    }
    #endif
}

enum ImageFile {
    /// Longest side the editor works with (≈ 9 MP): sharp prints without memory pressure on older phones.
    static let workingSize = 3500

    static func load(_ url: URL, maxPixel: Int) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { decode($0, maxPixel) }
    }
    static func load(_ data: Data, maxPixel: Int) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { decode($0, maxPixel) }
    }
    /// Downsamples while decoding and bakes in the EXIF orientation.
    private static func decode(_ src: CGImageSource, _ maxPixel: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel] as CFDictionary)
    }

    static func hasAlpha(_ img: CGImage) -> Bool {
        ![.none, .noneSkipFirst, .noneSkipLast].contains(img.alphaInfo)
    }

    static func encode(_ img: CGImage, quality: Double) -> (data: Data, ext: String)? {
        let png = hasAlpha(img), out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, (png ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? (out as Data, png ? "png" : "jpg") : nil
    }
    static func write(_ img: CGImage, to dir: URL, name: String, quality: Double) throws {
        guard let e = encode(img, quality: quality) else { throw CocoaError(.fileWriteUnknown) }
        try e.data.write(to: dir.appendingPathComponent("\(name).\(e.ext)"))
    }
    /// Writes an already encoded photo byte for byte, so that saving again and again does not degrade it.
    static func write(_ data: Data, to dir: URL, name: String) throws {
        let ext = data.first == 0x89 ? "png" : "jpg"        // first byte of every PNG
        try data.write(to: dir.appendingPathComponent("\(name).\(ext)"))
    }

    static func thumbnail(_ img: CGImage, maxPixel: CGFloat) -> UIImage {
        let k = min(1, maxPixel / CGFloat(max(img.width, img.height)))
        let size = CGSize(width: max(1, CGFloat(img.width) * k), height: max(1, CGFloat(img.height) * k))
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).image { c in
            UIColor(named: "Surface")?.setFill(); c.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: img).draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
