import CoreGraphics
import CoreImage
import UIKit
import XCTest
@testable import PhotoEditor

final class LogicTests: XCTestCase {
    private func near(_ a: CGPoint, _ b: CGPoint, _ m: String = "") {
        XCTAssertEqual(a.x, b.x, accuracy: 1e-6, m); XCTAssertEqual(a.y, b.y, accuracy: 1e-6, m)
    }

    /// Whatever the order of rotations and flips, a tap on the screen must land on the right source pixel.
    func testGeometryRoundTrip() {
        let ops: [(inout Geometry) -> Void] = [{ $0.rotateLeft() }, { $0.rotateRight() }, { $0.flipHorizontal() }, { $0.flipVertical() }]
        for a in ops { for b in ops { for c in ops {
            var g = Geometry(); g.rect = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6)
            a(&g); b(&g); c(&g)
            for p in [CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.9, y: 0.1)] { near(g.toSource(g.toView(p)), p) }
            XCTAssertTrue(CGRect(x: -1e-9, y: -1e-9, width: 1.000001, height: 1.000001).contains(g.rect))
        } } }
        var v = Geometry(); v.flipVertical()
        near(v.toView(CGPoint(x: 0.2, y: 0.3)), CGPoint(x: 0.2, y: 0.7), "vertical flip")
        var r = Geometry(); r.rotateRight()
        near(r.toView(CGPoint(x: 0, y: 0)), CGPoint(x: 1, y: 0), "clockwise: top-left goes to top-right")
    }

    /// Left half red, right half blue, top strip green – enough to see any orientation mistake.
    private func testImage(_ w: Int = 120, _ h: Int = 80) -> CGImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { c in
            UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
            UIColor.blue.setFill(); c.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))
            UIColor.green.setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h / 5))
        }.cgImage!
    }
    private func pixel(_ img: CGImage, _ x: CGFloat, _ y: CGFloat) -> [Int] {
        var p = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: RenderEngine.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .none
        c.draw(img, in: CGRect(x: -x * CGFloat(img.width), y: -(1 - y) * CGFloat(img.height), width: CGFloat(img.width), height: CGFloat(img.height)))
        return p.map(Int.init)
    }

    /// The renderer and the coordinate mapping used by overlays must agree.
    func testRendererMatchesMapping() throws {
        let src = testImage()
        for turns in 0..<4 { for mirrored in [false, true] {
            var s = EditState(); s.geometry.turns = turns; s.geometry.mirrored = mirrored
            let out = try XCTUnwrap(RenderEngine.render(src, s, face: nil))
            XCTAssertEqual(out.width, turns % 2 == 0 ? 120 : 80)
            for p in [CGPoint(x: 0.2, y: 0.6), CGPoint(x: 0.8, y: 0.6), CGPoint(x: 0.3, y: 0.1)] {
                let v = s.geometry.toView(p), a = pixel(src, p.x, p.y), b = pixel(out, v.x, v.y)
                for i in 0..<3 { XCTAssertEqual(a[i], b[i], accuracy: 6, "turns \(turns) mirrored \(mirrored)") }
            }
        } }
    }

    func testRatiosFitTheImage() {
        for r in CropRatio.allCases where r.value != nil {
            for size in [CGSize(width: 3000, height: 4000), CGSize(width: 4000, height: 2250)] {
                var g = Geometry(); g.apply(r, imageSize: size)
                let o = g.outputSize(size)
                XCTAssertEqual(o.width / o.height, r.value!, accuracy: 0.001)
                XCTAssertLessThanOrEqual(max(g.rect.width, g.rect.height), 1.000001)
            }
        }
    }

    func testAdjustDirections() throws {
        let gray = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { c in UIColor(white: 0.45, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 40, height: 40)) }.cgImage!
        func value(_ k: AdjustKind, _ v: Double) throws -> Int {
            var s = EditState(); s[k] = v
            return pixel(try XCTUnwrap(RenderEngine.render(gray, s, face: nil)), 0.5, 0.5)[0]
        }
        for k in [AdjustKind.brightness, .exposure, .shadows] { XCTAssertGreaterThan(try value(k, 60), try value(k, -60) + 10, k.title) }
        XCTAssertEqual(try value(.brightness, 0), 115, accuracy: 3)
    }

    /// The removed object must disappear and pixels outside the mask must stay untouched.
    func testObjectRemoval() throws {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let img = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300), format: f).image { c in
            UIColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
            UIColor.red.setFill(); c.cgContext.fillEllipse(in: CGRect(x: 120, y: 60, width: 60, height: 60))
        }.cgImage!
        let mask = try XCTUnwrap(Masks.make(aspect: 1) { c, s in c.fillEllipse(in: CGRect(x: 0.38 * s.width, y: 0.18 * s.height, width: 0.24 * s.width, height: 0.24 * s.height)) })
        let out = try XCTUnwrap(ObjectRemover.remove([mask], from: img))
        let inside = pixel(out, 0.5, 0.3), bg = pixel(img, 0.1, 0.9)
        for i in 0..<3 { XCTAssertEqual(inside[i], bg[i], accuracy: 6); XCTAssertEqual(pixel(out, 0.1, 0.9)[i], bg[i], accuracy: 1) }
    }

    func testProjectStoreLifecycle() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore(directory: dir), img = testImage()
        var s = EditState(); s[.contrast] = 30; s.filter = .drama
        let p = try store.commit(staged: ProjectStore.stage(source: img, state: s, render: img), id: nil)
        XCTAssertEqual(store.open(p)?.state, s)
        s[.contrast] = -10
        try store.commit(staged: ProjectStore.stage(source: img, state: s, render: img), id: p.id)
        XCTAssertEqual(store.projects.count, 1)
        store.duplicate(p)
        XCTAssertEqual(store.projects.count, 2)
        let reloaded = ProjectStore(directory: dir)
        XCTAssertEqual(reloaded.projects.count, 2)
        XCTAssertEqual(reloaded.open(p)?.state, s)
        reloaded.delete(p)
        XCTAssertEqual(ProjectStore(directory: dir).projects.count, 1)
    }

    func testFontsAreRegistered() {
        for n in ["PlusJakartaSans-Regular", "PlusJakartaSans-Medium", "PlusJakartaSans-SemiBold", "PlusJakartaSans-Bold", "PlusJakartaSans-ExtraBold",
                  "IBMPlexMono-Regular", "IBMPlexMono-Medium", "IBMPlexMono-SemiBold", "InstrumentSerif-Regular", "InstrumentSerif-Italic"] {
            XCTAssertNotNil(UIFont(name: n, size: 12), n)
        }
    }

    /// Reading the model inside a change used to crash (exclusive access violation) – e.g. dragging a crop corner.
    @MainActor func testChangeMayReadTheModel() {
        let m = EditorModel(photo: testImage())
        m.tool = .crop
        m.apply { $0.geometry.rect.size.width = m.state.geometry.rect.width * 0.5 }
        XCTAssertEqual(m.state.geometry.rect.width, 0.5, accuracy: 1e-9)
    }

    /// Retouch, Remove, Background, Light and VHS are paid; everything else saves for free.
    func testPaidTools() {
        XCTAssertEqual(EditorTool.allCases.filter(\.isPro), [.retouch, .remove, .background, .light, .vhs])
        var s = EditState()
        s[.brightness] = 10; s.filter = .drama; s.frame = .lime; s.geometry.rotateLeft()
        XCTAssertFalse(s.usesProTools)
        let paid: [(inout EditState) -> Void] = [{ $0[.smooth] = 10 }, { $0[.tan] = 10 }, { $0.revision = 1 },
                                                 { $0.background = .clear }, { $0.light = StudioLight() }, { $0.vhs = VHSEffect() }]
        for change in paid { var p = s; change(&p); XCTAssertTrue(p.usesProTools) }
    }

    /// Projects saved before the new tools existed must still open, and new ones must survive a round trip.
    func testOldAndNewRecipesDecode() throws {
        var s = EditState(); s.filter = .matte; s.revision = 2
        let old = try JSONEncoder().encode(s)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("vhs"), "unused tools leave no trace in the file")
        XCTAssertEqual(try JSONDecoder().decode(EditState.self, from: old), s)
        s.vhs = VHSEffect(kind: .glitch); s.light = StudioLight(preset: .rim); s.background = .photo(Data([1, 2, 3])); s.tanShade = .deep
        XCTAssertEqual(try JSONDecoder().decode(EditState.self, from: JSONEncoder().encode(s)), s)
    }

    /// Glitch really moves rows, the effect is repeatable, and the size stays.
    func testVHSShiftsRows() throws {
        let src = testImage(400, 320)
        var s = EditState(); s.vhs = VHSEffect(kind: .glitch, distortion: 100, noise: 0, stamp: false)
        let a = try XCTUnwrap(RenderEngine.render(src, s, face: nil)), b = try XCTUnwrap(RenderEngine.render(src, s, face: nil))
        XCTAssertEqual(a.width, 400); XCTAssertEqual(a.height, 320)
        XCTAssertEqual(a.dataProvider?.data as Data?, b.dataProvider?.data as Data?)
        // The border between red and blue is in the middle of the source; in shifted rows it is elsewhere.
        let edges = Set(stride(from: 0.25, to: 0.98, by: 0.02).map { y in (0..<100).first { pixel(a, (CGFloat($0) + 0.5) / 100, y)[2] > 110 } ?? -1 })
        XCTAssertGreaterThan(edges.count, 2)
    }

    /// The new background must not turn with the photo: sunset is orange at the top left of the result, whatever the rotation.
    func testBackgroundIgnoresRotation() throws {
        let src = testImage()
        let nobody = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 120, height: 80))
        for turns in 0..<4 { for mirrored in [false, true] {
            var s = EditState(); s.geometry.turns = turns; s.geometry.mirrored = mirrored; s.background = .gradient(.sunset)
            let out = try XCTUnwrap(RenderEngine.render(src, s, face: nil, subject: nobody))
            XCTAssertEqual(out.width, turns % 2 == 0 ? 120 : 80)
            let a = pixel(out, 0.04, 0.04), b = pixel(out, 0.96, 0.96)
            XCTAssertLessThan(a[1], 145, "\(turns) \(mirrored)"); XCTAssertGreaterThan(b[1], 175, "\(turns) \(mirrored)")
        } }
        var c = EditState(); c.background = .clear
        XCTAssertTrue(ImageFile.hasAlpha(try XCTUnwrap(RenderEngine.render(src, c, face: nil, subject: nobody))))
        XCTAssertFalse(ImageFile.hasAlpha(try XCTUnwrap(RenderEngine.render(src, c, face: nil))), "no subject: the photo stays as it is")
    }

    @MainActor func testUndoRedo() {
        let m = EditorModel(photo: testImage())
        m.tool = .adjust
        m.apply { $0[.brightness] = 20 }; m.apply { $0[.contrast] = 40 }
        m.undo(); XCTAssertEqual(m.state[.contrast], 0); XCTAssertEqual(m.state[.brightness], 20)
        m.redo(); XCTAssertEqual(m.state[.contrast], 40)
        m.undo(); m.undo(); XCTAssertFalse(m.canUndo); XCTAssertFalse(m.hasUnsavedChanges)
        m.apply { $0.filter = .soft }; XCTAssertFalse(m.canRedo)
    }

    // MARK: Saving

    private func tempStore() -> (ProjectStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (ProjectStore(directory: dir), dir)
    }

    /// Remove, save, reopen: the removal can be undone, and the original comes back byte for byte.
    @MainActor func testRemovalCanBeUndoneAfterReopening() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        let before = try XCTUnwrap(ImageFile.encode(testImage(), quality: 0.97)?.data)
        let after = try XCTUnwrap(ImageFile.encode(testImage(60, 40), quality: 0.97)?.data)
        var s = EditState(); s.revision = 2; s[.contrast] = 30          // revision 1 was undone before saving
        let p = try store.commit(staged: ProjectStore.stage(sources: [(0, before), (2, after)], state: s, render: testImage()), id: nil)

        let saved = try XCTUnwrap(store.open(p))
        XCTAssertEqual(saved.revisions, [0, 2]); XCTAssertEqual(saved.photo.width, 60)
        let m = EditorModel(saved, id: p.id); m.addToPhotos = { _ in }
        XCTAssertFalse(m.hasUnsavedChanges); XCTAssertTrue(m.canUndo); XCTAssertFalse(m.canRedo)
        m.undo()
        XCTAssertEqual(m.sourceSize.width, 120); XCTAssertEqual(m.state.revision, 0); XCTAssertEqual(m.state[.contrast], 30)
        m.redo(); XCTAssertEqual(m.sourceSize.width, 60)

        var ok = await m.save(to: store); XCTAssertTrue(ok)             // saving again keeps the original
        XCTAssertEqual(store.open(p)?.sources[0], before)
        m.undo(); ok = await m.save(to: store); XCTAssertTrue(ok)
        let undone = try XCTUnwrap(store.open(p))
        XCTAssertEqual(undone.sources, [0: before]); XCTAssertEqual(undone.state.revision, 0); XCTAssertEqual(store.projects.count, 1)
    }

    /// Projects of earlier versions hold the removals in source and still open.
    func testProjectsOfEarlierVersionsOpen() throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        var s = EditState(); s.revision = 2; s.filter = .matte
        let staged = try ProjectStore.stage(source: testImage(), state: s, render: testImage())
        try FileManager.default.removeItem(at: staged.appendingPathComponent("revisions.json"))
        let old = try XCTUnwrap(store.open(try store.commit(staged: staged, id: nil)))
        XCTAssertEqual(old.revisions, [0]); XCTAssertEqual(old.state.revision, 0); XCTAssertEqual(old.state.filter, .matte)
    }

    /// No access to Photos: the project is saved, and only the export is repeated.
    @MainActor func testExportIsSeparateFromSaving() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        let m = EditorModel(photo: testImage()); m.tool = .adjust; m.apply { $0[.brightness] = 20 }
        m.addToPhotos = { _ in throw PhotoLibrary.SaveError.denied }
        var ok = await m.save(to: store)
        XCTAssertFalse(ok); XCTAssertEqual(m.exportIssue, .denied); XCTAssertFalse(m.needsRetry)
        XCTAssertEqual(store.projects.count, 1); XCTAssertFalse(m.hasUnsavedChanges)
        let date = store.projects[0].updatedAt
        var exported: URL?
        m.addToPhotos = { exported = $0 }
        ok = await m.retryExport(from: store)
        XCTAssertTrue(ok); XCTAssertNil(m.exportIssue); XCTAssertEqual(exported, store.renderURL(store.projects[0]))
        XCTAssertEqual(store.projects.map(\.updatedAt), [date], "the project is not saved again")
        XCTAssertTrue(m.savedFreeEdit)
    }

    /// The rating card needs a real edit made with free tools.
    @MainActor func testOnlyFreeEditsLeadToTheRatingCard() async {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        let m = EditorModel(photo: testImage()); m.addToPhotos = { _ in }; m.tool = .adjust
        _ = await m.save(to: store); XCTAssertFalse(m.savedFreeEdit, "nothing was edited")
        m.apply { $0.vhs = VHSEffect() }
        _ = await m.save(to: store); XCTAssertFalse(m.savedFreeEdit, "a paid tool")
        m.apply { $0.vhs = nil; $0.filter = .matte }
        _ = await m.save(to: store); XCTAssertTrue(m.savedFreeEdit)
    }
}
