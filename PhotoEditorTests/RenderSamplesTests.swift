import UIKit
import XCTest
@testable import PhotoEditor

/// Renders every retouch tool, filter and removal at full strength; pictures are attached to the test report.
final class RenderSamplesTests: XCTestCase {
    private func store(_ img: CGImage?, _ name: String) {
        guard let img else { XCTFail(name); return }
        let ui = ImageFile.thumbnail(img, maxPixel: 900)
        let a = XCTAttachment(image: ui); a.name = name; a.lifetime = .keepAlways; add(a)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? ui.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    func testRetouch() throws {
        let photo = try XCTUnwrap(UIImage(named: "sample_hoops")?.cgImage)
        var face = try XCTUnwrap(VisionService.faces(in: photo))
        face.body = VisionService.bodySkin(in: photo, boxes: face.boxes)
        XCTAssertNotNil(face.body)
        let crop = CGRect(x: 90, y: 150, width: 720, height: 660)
        store(photo.cropping(to: crop), "r0_original")
        for k in RetouchKind.allCases {
            var s = EditState(); s[k] = 100
            store(RenderEngine.render(photo, s, face: face)?.cropping(to: crop), "r_" + k.rawValue)
        }
    }

    func testFilters() throws {
        let photo = try XCTUnwrap(UIImage(named: "sample_flowers")?.cgImage)
        for k in FilterKind.allCases { var s = EditState(); s.filter = k; store(RenderEngine.render(photo, s, face: nil), "f_" + k.rawValue) }
    }

    func testStudioLightAndVHS() throws {
        let photo = try XCTUnwrap(UIImage(named: "sample_beret")?.cgImage)
        for p in StudioLight.Preset.allCases { var s = EditState(); s.light = StudioLight(preset: p); store(RenderEngine.render(photo, s, face: nil), "l_" + p.rawValue) }
        for k in VHSEffect.Kind.allCases { var s = EditState(); s.vhs = VHSEffect(kind: k); store(RenderEngine.render(photo, s, face: nil), "v_" + k.rawValue) }
    }

    func testPeople() throws {
        let photo = try XCTUnwrap(UIImage(named: "sample_people")?.cgImage)
        let people = VisionService.people(in: photo)
        for p in people { store(p.mask, "p_mask\(p.id)") }
        XCTAssertFalse(people.isEmpty)
        store(ObjectRemover.remove(people.map(\.mask), from: photo), "p_removed_all")
        if let p = people.first { store(ObjectRemover.remove([p.mask], avoiding: people.dropFirst().map(\.mask), from: photo), "p_removed_one") }
    }

    func testBackground() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Foreground segmentation needs the Neural Engine: run this one on a device.")
        #endif
        let photo = try XCTUnwrap(UIImage(named: "sample_hoops")?.cgImage)
        store(VisionService.removeBackground(photo), "b_removed")
    }
}
