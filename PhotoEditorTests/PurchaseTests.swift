import CoreImage
import StoreKit
import StoreKitTest
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import PhotoEditor

@MainActor final class PurchaseTests: XCTestCase {
    /// Trial shown → purchase → Pro → subscription ends → no second trial.
    func testTrialPurchaseAndExpiry() async throws {
        let url = try XCTUnwrap(Bundle(for: PurchaseTests.self).url(forResource: "PhotoEditorTest", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState(); session.disableDialogs = true; session.clearTransactions()
        let m = PurchaseManager()
        await m.loadProduct()
        try XCTSkipIf(m.products.isEmpty, "The StoreKit test store returns no products from the command line. Run this test from Xcode (⌘U).")
        await m.refresh()
        XCTAssertFalse(m.isPro)
        XCTAssertEqual(m.plans, Plan.allCases)
        XCTAssertEqual(m.trials, [.weekly: 3])
        XCTAssertTrue(m.price(.weekly).contains("6.99"), m.price(.weekly))
        guard case .success = await m.purchase(.weekly) else { XCTFail("purchase failed"); return }
        XCTAssertTrue(m.isPro)
        try session.expireSubscription(productIdentifier: AppConfig.weeklyProductID)
        try await Task.sleep(for: .seconds(1))
        await m.refresh(); await m.loadProduct()
        XCTAssertFalse(m.isPro, "expired subscription must not stay Pro")
        XCTAssertNil(m.trials[.weekly], "the trial is offered only once")
        for plan in [Plan.monthly, .yearly] {
            session.clearTransactions(); await m.refresh(); XCTAssertFalse(m.isPro)
            guard case .success = await m.purchase(plan) else { XCTFail("\(plan)"); return }
            XCTAssertTrue(m.isPro, "\(plan)")
        }
        session.clearTransactions()
    }

    /// Before the store answers: three plans in dollars, savings compared with paying weekly.
    func testPlansBeforeTheStoreAnswers() {
        let m = PurchaseManager()
        XCTAssertEqual(m.plans, [.weekly, .monthly, .yearly])
        XCTAssertEqual(m.plans.map(m.price), ["$6.99", "$14.99", "$39.99"])
        XCTAssertEqual(m.plans.map(m.saving), [nil, 50, 88])
        XCTAssertEqual(Set(Plan.allCases.map(\.productID)).count, 3)
    }
}

final class ImportTests: XCTestCase {
    /// 48-megapixel photo with a rotation flag, as an iPhone writes it.
    func testHugeRotatedPhoto() throws {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let big = UIGraphicsImageRenderer(size: CGSize(width: 8064, height: 6048), format: f).image { c in
            UIColor.blue.setFill(); c.fill(CGRect(x: 0, y: 0, width: 8064, height: 6048))
            UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 4032, height: 6048))
        }.cgImage!
        let data = NSMutableData()
        let dst = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dst, big, [kCGImagePropertyOrientation: 6] as CFDictionary)      // rotate 90° clockwise
        XCTAssertTrue(CGImageDestinationFinalize(dst))
        let t = Date()
        let img = try XCTUnwrap(ImageFile.load(data as Data, maxPixel: ImageFile.workingSize))
        XCTAssertEqual(img.height, ImageFile.workingSize); XCTAssertLessThan(img.width, img.height)
        var s = EditState(); s[.brightness] = 20; s.filter = .drama; s.frame = .blur; s.geometry.rotateRight()
        let out = try XCTUnwrap(RenderEngine.render(img, s, face: nil))
        XCTAssertGreaterThan(out.width, out.height)
        XCTAssertLessThan(Date().timeIntervalSince(t), 12)
    }

    func testGarbageIsRejected() {
        XCTAssertNil(ImageFile.load(Data("not a photo".utf8), maxPixel: 1000))
        XCTAssertNil(ImageFile.load(Data(), maxPixel: 1000))
    }

    /// Tiny, very wide and transparent pictures go through the whole pipeline.
    func testUnusualSizes() throws {
        for (w, h) in [(1, 1), (3, 900), (2400, 40), (64, 64)] {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
            let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { c in UIColor.orange.withAlphaComponent(0.5).setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }.cgImage!
            for k in FilterKind.allCases { for fr in FrameKind.allCases {
                var s = EditState(); s.filter = k; s.frame = fr; s.geometry.apply(.r1x1, imageSize: CGSize(width: w, height: h))
                XCTAssertNotNil(RenderEngine.render(img, s, face: nil), "\(w)x\(h) \(k) \(fr)")
            } }
        }
    }
}
