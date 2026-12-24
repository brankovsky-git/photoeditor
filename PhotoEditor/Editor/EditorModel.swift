import CoreImage
import SwiftUI

struct BrushStroke {
    var points: [CGPoint]       // normalized source coordinates
    var width: CGFloat          // relative to the source width
}

@MainActor @Observable final class EditorModel {
    enum Overlay: Equatable { case none, removing, saving, saved, savedInProjects, failed, notice(String) }
    enum ExportIssue { case denied, failed }
    enum FaceStatus { case unknown, searching, found, missing }

    // What the panels show
    var tool: EditorTool? { didSet { if tool != oldValue { toolChanged() } } }
    var adjustKind: AdjustKind = .brightness
    var retouchKind: RetouchKind = .smooth
    var removeMode: RemoveMode = .brush { didSet { if removeMode != oldValue { strokes = []; selectedPeople = [] } } }
    var brushSize: Double = 47
    var strokes: [BrushStroke] = []
    private(set) var people: [PersonRegion] = []
    private(set) var peopleLoaded = false
    var selectedPeople: Set<Int> = []
    var overlay: Overlay = .none
    /// The last save failed: the panel offers a retry.
    var needsRetry = false
    /// The project is saved, but the picture did not get into Photos: the panel offers to repeat only the export.
    var exportIssue: ExportIssue?
    /// The last saved change was made with free tools only.
    private(set) var savedFreeEdit = false

    private(set) var state: EditState
    private(set) var preview: UIImage?
    private(set) var filterThumbs: [FilterKind: UIImage] = [:]
    private(set) var faceStatus: FaceStatus = .unknown
    private(set) var subjectStatus: FaceStatus = .unknown
    private(set) var sourceSize: CGSize
    private(set) var projectID: UUID?

    private var history: [EditState]
    private var index = 0
    private var savedState: EditState

    @ObservationIgnored private var source: CGImage
    @ObservationIgnored private var proxy: CGImage
    @ObservationIgnored private var sources: [Int: Data] = [:]     // encoded photo per revision, for undo
    @ObservationIgnored private var loadedRevision = 0
    @ObservationIgnored private var lastRevision = 0
    @ObservationIgnored private var face: FaceMap?
    @ObservationIgnored private var subject: CIImage?
    @ObservationIgnored private var colorCommit: Task<Void, Never>?
    @ObservationIgnored private var rendering = false
    @ObservationIgnored private var dirty = false
    /// Adds the finished file to Photos; replaced in tests.
    @ObservationIgnored var addToPhotos: (URL) async throws -> Void = { try await PhotoLibrary.save($0) }

    /// `sources` and `revisions` belong to a saved project; see `OpenedProject`.
    init(photo: CGImage, state: EditState = EditState(), projectID: UUID? = nil, sources: [Int: Data] = [:], revisions: [Int] = []) {
        source = photo
        proxy = Self.makeProxy(photo)
        sourceSize = CGSize(width: photo.width, height: photo.height)
        self.state = state
        self.projectID = projectID
        self.sources = sources
        // One step per removal, so that each one can be undone after reopening. The other settings stay as saved.
        let steps = revisions.last == state.revision ? revisions : [state.revision]
        history = steps.map { r in var s = state; s.revision = r; return s }
        index = steps.count - 1
        loadedRevision = state.revision
        lastRevision = steps.max() ?? state.revision
        savedState = state
        preview = UIImage(cgImage: proxy)
        requestRender()
        if !state.retouch.isEmpty { findFace() }
        if state.background != nil { findSubject() }
    }

    convenience init(_ p: OpenedProject, id: UUID) {
        self.init(photo: p.photo, state: p.state, projectID: id, sources: p.sources, revisions: p.revisions)
    }

    // MARK: State for the UI

    var canUndo: Bool { index > 0 || !strokes.isEmpty }
    var canRedo: Bool { index < history.count - 1 }
    var canSave: Bool { tool != nil && overlay == .none }
    var hasUnsavedChanges: Bool { state != savedState }
    var canRemove: Bool {
        switch removeMode {
        case .people: !selectedPeople.isEmpty
        case .brush: !strokes.isEmpty
        case .background: true
        }
    }
    /// Size of the picture on the canvas for the current tool.
    var canvasSize: CGSize {
        if tool == .crop { return state.geometry.orientedSize(sourceSize) }
        if let p = preview, showsFrame, state.frame != .none { return p.size }
        return state.geometry.outputSize(sourceSize)
    }
    private var showsFrame: Bool { tool != .crop && tool != .remove }

    var badge: (text: String, warning: Bool)? {
        func signed(_ v: Double) -> String { v > 0 ? "+\(Int(v))" : "\(Int(v))" }
        switch tool {
        case .adjust: return (signed(state[adjustKind]), false)
        case .retouch: return faceStatus == .missing ? ("NO FACE FOUND", true) : (signed(state[retouchKind]), false)
        case .filters: return ("\(Int(state.filterIntensity))", false)
        case .remove: return (removeMode.title.uppercased(), false)
        case .frame: return (state.frame == .none ? "0" : "\(Int(state.frameWidth))", false)
        case .background: return subjectStatus == .missing ? ("NO SUBJECT FOUND", true) : (state.background?.title.uppercased() ?? "ORIGINAL", false)
        case .light: return (state.light.map { "\(Int($0.intensity))" } ?? "OFF", false)
        case .vhs: return (state.vhs?.kind.title.uppercased() ?? "OFF", false)
        case .crop, nil: return nil
        }
    }
    var photoTag: String? {
        if needsRetry { return "SAVE / FAILED" }
        if exportIssue != nil { return "SAVED / PROJECTS" }
        switch tool {
        case nil: return "PORTRAIT / 01"
        case .filters: return "FILTER / \(state.filter.title.uppercased())"
        case .crop: return "CROP / \(state.geometry.ratio.rawValue.uppercased())"
        case .frame: return "FRAME / \(state.frame.title.uppercased())"
        case .adjust where state[adjustKind] == 0: return "PORTRAIT / 01"
        default: return nil
        }
    }

    // MARK: Editing

    /// Live change (slider being dragged). Call `commit()` when the gesture ends.
    func update(_ change: (inout EditState) -> Void) {
        // Work on a copy: the closure may read `state` itself, and Swift traps on overlapping access.
        var next = state
        change(&next)
        state = next
        requestRender()
    }
    func commit() {
        guard state != history[index] else { return }
        history = Array(history[...index]) + [state]
        index += 1
        needsRetry = false; exportIssue = nil
    }
    func apply(_ change: (inout EditState) -> Void) { update(change); commit() }

    /// The system color panel reports every movement: the picture follows at once, the history gets one step.
    func pickColor(_ hex: String) {
        update { $0.background = .color(hex) }
        colorCommit?.cancel()
        colorCommit = Task {
            try? await Task.sleep(for: .seconds(0.6))
            if !Task.isCancelled { commit() }
        }
    }

    func undo() {
        if !strokes.isEmpty { strokes.removeLast(); return }
        guard index > 0 else { return }
        index -= 1; restore()
    }
    func redo() {
        guard canRedo else { return }
        index += 1; restore()
    }
    private func restore() {
        state = history[index]
        exportIssue = nil
        if state.revision != loadedRevision, let data = sources[state.revision],
           let img = ImageFile.load(data, maxPixel: ImageFile.workingSize) { setSource(img, revision: state.revision) }
        requestRender()
        if tool == .filters { makeFilterThumbs() }
        if state.background != nil { findSubject() }
    }

    private func setSource(_ img: CGImage, revision: Int) {
        source = img
        proxy = Self.makeProxy(img)
        sourceSize = CGSize(width: img.width, height: img.height)
        loadedRevision = revision
        face = nil; faceStatus = .unknown
        subject = nil; subjectStatus = .unknown
        people = []; peopleLoaded = false; selectedPeople = []; strokes = []
        if tool == .retouch || !state.retouch.isEmpty { findFace() }
        if tool == .remove { findPeople() }
        if tool == .background || state.background != nil { findSubject() }
    }

    private func toolChanged() {
        needsRetry = false; exportIssue = nil
        strokes = []; selectedPeople = []
        switch tool {
        case .retouch: findFace()
        case .remove: findPeople()
        case .filters: makeFilterThumbs()
        case .background: findSubject()
        default: break
        }
        requestRender()
    }

    // MARK: Rendering – always the latest state, never more than one job at a time

    private func requestRender() {
        guard !rendering else { dirty = true; return }
        rendering = true
        let job = (proxy, state, face, subject, RenderEngine.Options(geometry: tool != .crop, frame: showsFrame))
        Task {
            let img = await Task.detached(priority: .userInitiated) { RenderEngine.render(job.0, job.1, face: job.2, subject: job.3, options: job.4) }.value
            if let img { preview = UIImage(cgImage: img) }
            rendering = false
            if dirty { dirty = false; requestRender() }
        }
    }

    private func makeFilterThumbs() {
        let recipe = state
        let small = ImageFile.thumbnail(proxy, maxPixel: 260).cgImage ?? proxy
        Task {
            let out = await Task.detached(priority: .utility) { () -> [FilterKind: UIImage] in
                var r: [FilterKind: UIImage] = [:], s = recipe
                s.frame = .none; s.retouch = [:]; s.background = nil; s.light = nil; s.vhs = nil
                for k in FilterKind.allCases {
                    s.filter = k; s.filterIntensity = 100
                    if let c = RenderEngine.render(small, s, face: nil) { r[k] = UIImage(cgImage: c) }
                }
                return r
            }.value
            filterThumbs = out
        }
    }

    private func findFace() {
        guard faceStatus == .unknown else { return }
        faceStatus = .searching
        let img = proxy, rev = loadedRevision
        Task {
            let map = await Task.detached(priority: .userInitiated) { VisionService.faces(in: img) }.value
            guard rev == loadedRevision else { return }
            face = map
            faceStatus = map == nil ? .missing : .found
            requestRender()
            guard let boxes = map?.boxes else { return }
            let body = await Task.detached(priority: .utility) { VisionService.bodySkin(in: img, boxes: boxes) }.value
            guard rev == loadedRevision else { return }
            face?.body = body
            if state[.tan] > 0 { requestRender() }
        }
    }

    private func findSubject() {
        guard subjectStatus == .unknown else { return }
        subjectStatus = .searching
        let img = proxy, rev = loadedRevision
        Task {
            let mask = await Task.detached(priority: .userInitiated) { VisionService.subjectMask(img) }.value
            guard rev == loadedRevision else { return }
            subject = mask
            subjectStatus = mask == nil ? .missing : .found
            requestRender()
        }
    }

    private func findPeople() {
        guard !peopleLoaded else { return }
        let img = proxy, rev = loadedRevision
        Task {
            let found = await Task.detached(priority: .userInitiated) { VisionService.people(in: img) }.value
            guard rev == loadedRevision else { return }
            people = found
            peopleLoaded = true
        }
    }

    // MARK: Remove

    func removeSelection() {
        guard canRemove, overlay == .none else { return }
        let photo = source, mode = removeMode, lines = strokes
        let chosen = people.filter { selectedPeople.contains($0.id) }.map(\.mask)
        let others = people.filter { !selectedPeople.contains($0.id) }.map(\.mask)
        overlay = .removing
        Task {
            let started = Date()
            let result = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                switch mode {
                case .people: return ObjectRemover.remove(chosen, avoiding: others, from: photo)
                case .brush: return Self.mask(lines, for: photo).flatMap { ObjectRemover.remove([$0], from: photo) }
                case .background: return VisionService.removeBackground(photo)
                }
            }.value
            let left = 0.7 - Date().timeIntervalSince(started)      // no flashing on fast devices
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            guard let result else {
                await flash(.notice(mode == .background ? "No subject found." : "Nothing to fill from."))
                return
            }
            // Without both versions the removal could be neither undone nor saved.
            var old = sources[loadedRevision]
            if old == nil { old = await Self.encode(photo) }
            let new = await Self.encode(result)
            guard let old, let new else {
                await flash(.notice("Could not remove this."))
                return
            }
            sources[loadedRevision] = old
            lastRevision += 1
            sources[lastRevision] = new
            setSource(result, revision: lastRevision)
            apply { $0.revision = self.lastRevision }
            overlay = .none
        }
    }

    nonisolated private static func encode(_ img: CGImage) async -> Data? {
        await Task.detached(priority: .userInitiated) { ImageFile.encode(img, quality: 0.97)?.data }.value
    }
    nonisolated private static func mask(_ strokes: [BrushStroke], for img: CGImage) -> CGImage? {
        Masks.make(aspect: CGFloat(img.width) / CGFloat(img.height)) { c, size in
            c.setLineCap(.round); c.setLineJoin(.round)
            for s in strokes {
                guard let first = s.points.first else { continue }
                c.setLineWidth(s.width * size.width)
                c.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
                for p in s.points.dropFirst() { c.addLine(to: CGPoint(x: p.x * size.width, y: p.y * size.height)) }
                if s.points.count == 1 { c.addLine(to: CGPoint(x: first.x * size.width + 0.1, y: first.y * size.height)) }
                c.strokePath()
            }
        }
    }

    // MARK: Save

    /// Saves the project, then adds the picture to Photos. These are two results: without access to Photos the project is
    /// still saved, and `retryExport` repeats only the second part. Returns true when both succeeded.
    func save(to store: ProjectStore) async -> Bool {
        guard overlay == .none else { return false }
        overlay = .saving
        exportIssue = nil
        let photo = source, recipe = state, map = face, cutOut = subject, id = projectID, known = sources
        // The original and every removal that can still be undone.
        let revisions = history[...index].map(\.revision).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
        do {
            let work = Task.detached(priority: .userInitiated) { () throws -> (URL, [(revision: Int, data: Data)]) in
                var f = recipe.retouch.isEmpty ? nil : (map ?? VisionService.faces(in: photo))
                if recipe[.tan] > 0, f?.body == nil, let boxes = f?.boxes { f?.body = VisionService.bodySkin(in: photo, boxes: boxes) }
                let mask = recipe.background == nil ? nil : (VisionService.subjectMask(photo) ?? cutOut)     // sharper than the preview's
                guard let out = RenderEngine.render(photo, recipe, face: f, subject: mask) else { throw CocoaError(.fileWriteUnknown) }
                var files: [(revision: Int, data: Data)] = []
                for r in revisions {
                    let fresh = known[r] == nil && r == recipe.revision ? ImageFile.encode(photo, quality: 0.97)?.data : nil
                    guard let data = known[r] ?? fresh else { throw CocoaError(.fileWriteUnknown) }
                    files.append((r, data))
                }
                return (try ProjectStore.stage(sources: files, state: recipe, render: out), files)
            }
            let (staged, files) = try await work.value
            projectID = try store.commit(staged: staged, id: id).id
            for f in files { sources[f.revision] = f.data }
        } catch {
            await flash(.failed)
            needsRetry = true
            return false
        }
        if recipe != savedState { savedFreeEdit = !recipe.usesProTools && recipe != EditState() }
        savedState = recipe
        needsRetry = false
        return await export(from: store, onFailure: .savedInProjects)
    }

    /// Adds the saved picture to Photos once more; the project itself is not touched.
    func retryExport(from store: ProjectStore) async -> Bool {
        guard overlay == .none else { return false }
        overlay = .saving
        return await export(from: store, onFailure: .notice("Not added to Photos."))
    }

    private func export(from store: ProjectStore, onFailure: Overlay) async -> Bool {
        do {
            guard let project = store.projects.first(where: { $0.id == projectID }), let file = store.renderURL(project) else { throw CocoaError(.fileNoSuchFile) }
            try await addToPhotos(file)
            exportIssue = nil
            await flash(.saved)
            return true
        } catch {
            exportIssue = (error as? PhotoLibrary.SaveError) == .denied ? .denied : .failed
            await flash(onFailure)
            return false
        }
    }

    private func flash(_ o: Overlay) async {
        overlay = o
        UINotificationFeedbackGenerator().notificationOccurred(o == .saved ? .success : o == .savedInProjects ? .warning : .error)
        try? await Task.sleep(for: .seconds(1.6))
        overlay = .none
    }

    nonisolated private static func makeProxy(_ img: CGImage) -> CGImage {
        let side = 1500, m = max(img.width, img.height)
        guard m > side else { return img }
        let k = CGFloat(side) / CGFloat(m), w = Int(CGFloat(img.width) * k), h = Int(CGFloat(img.height) * k)
        let info: CGImageAlphaInfo = ImageFile.hasAlpha(img) ? .premultipliedLast : .noneSkipLast
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: RenderEngine.sRGB, bitmapInfo: info.rawValue) else { return img }
        c.interpolationQuality = .high
        c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage() ?? img
    }
}
