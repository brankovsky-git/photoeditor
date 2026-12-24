import XCTest

/// Walks through the app the way a person does, on the real store and the real photo library of the simulator.
final class E2ETests: XCTestCase {
    private var app: XCUIApplication!
    private let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = true }

    // MARK: Helpers

    @MainActor private func launch(_ args: [String] = [], review: Bool = false) {
        app = XCUIApplication()
        app.launchArguments = args + (review ? [] : ["-reviewAsked", "YES"])     // the rating card has its own tests
        app.launch()
    }
    @MainActor private func editor(_ tool: String? = nil, photo: String? = nil, extra: [String] = []) {
        launch(["-start", "editor"] + (tool.map { ["-tool", $0] } ?? []) + (photo.map { ["-photo", $0] } ?? []) + extra)
        XCTAssertTrue(app.buttons["tool_adjust"].waitForExistence(timeout: 12), "editor did not open")
    }
    private func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    @MainActor private func tap(_ id: String, _ timeout: Double = 5, file: StaticString = #filePath, line: UInt = #line) {
        let b = app.buttons[id].firstMatch
        guard b.waitForExistence(timeout: timeout) else { XCTFail("no button \(id)", file: file, line: line); return }
        if id.hasPrefix("tool_") { reveal(b) }
        XCTAssertTrue(b.isHittable, "\(id) is covered", file: file, line: line)
        b.tap()
    }
    /// The tool bar scrolls on a phone.
    @MainActor private func reveal(_ b: XCUIElement) {
        let window = app.windows.firstMatch.frame
        for _ in 0..<4 where !b.isHittable || b.frame.midX > window.maxX - 20 || b.frame.midX < 20 {
            let y = b.frame.midY / window.height, left = b.frame.midX > window.midX
            let from = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.7 : 0.3, dy: y))
            from.press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.25 : 0.75, dy: y)))
            pause(0.5)
        }
    }
    @MainActor private var badge: String { app.staticTexts["badge"].firstMatch.exists ? app.staticTexts["badge"].firstMatch.label : "-" }

    /// Drags the slider with this title to a position between 0 and 1.
    @MainActor private func slide(_ title: String, to x: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let q = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND elementType != %d", title, XCUIElement.ElementType.button.rawValue))
        let s = q.allElementsBoundByIndex.max { $0.frame.width < $1.frame.width }
        guard let s, s.frame.width > 150 else { XCTFail("no slider \(title)", file: file, line: line); return }
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(forDuration: 0.05, thenDragTo: s.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.7)))
    }
    @MainActor private func answerAlert(_ names: [String], timeout: Double = 4) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            for n in names where board.buttons[n].exists { 
                // A tap during the appearing animation can get lost: repeat until the alert is gone.
                pause(0.6)
                for _ in 0..<3 where board.buttons[n].exists { board.buttons[n].tap(); pause(1) }
                return
            }
            pause(0.3)
        }
    }

    /// The build agent copies only .png files, so the text travels under that extension.
    private func report(_ text: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        try? text.write(toFile: dir + "/report.png", atomically: true, encoding: .utf8)
    }
    private func latestCrash() -> String {
        guard let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] else { return "no host home" }
        let dir = URL(fileURLWithPath: home + "/Library/Logs/DiagnosticReports")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        guard let last = files.filter({ $0.lastPathComponent.hasPrefix("PhotoEditor-") }).max(by: { date($0) < date($1) }) else { return "no crash file" }
        return last.lastPathComponent + "\n" + ((try? String(contentsOf: last, encoding: .utf8)) ?? "unreadable")
    }

    // MARK: First launch

    @MainActor func test01_FirstLaunchThenStraightToHome() {
        launch(["-hasOnboarded", "NO"])
        for _ in 0..<7 where !app.buttons["closePaywall"].exists {
            if app.buttons["continue"].waitForExistence(timeout: 4) { app.buttons["continue"].tap() }
            pause(1.6)
        }
        XCTAssertTrue(app.buttons["buy"].exists)
        tap("closePaywall")
        XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 5))
        launch()
        XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 8), "onboarding must not come back")
        XCTAssertFalse(app.buttons["continue"].exists)
    }

    @MainActor private var ratingCard: Bool { [app!, board].contains { $0.buttons["Not Now"].exists } }

    /// Seconds until the rating card shows up, nil if it does not.
    @MainActor private func waitForRating(_ limit: Double) -> Double? {
        let start = Date()
        while Date().timeIntervalSince(start) < limit {
            if ratingCard { return Date().timeIntervalSince(start) }
            pause(1)
        }
        return nil
    }

    /// No rating card during onboarding; it comes once, a minute after onboarding is finished.
    @MainActor func test19_RatingAfterAMinuteInside() {
        launch(["-hasOnboarded", "NO", "-reviewAsked", "NO", "-secondsInApp", "0"], review: true)
        for _ in 0..<3 { tap("continue", 8); pause(2); XCTAssertFalse(ratingCard, "rating card during onboarding") }
        XCTAssertTrue(app.buttons["closePaywall"].waitForExistence(timeout: 5))
        tap("closePaywall")
        let t = waitForRating(100); snap("e19_rating")
        XCTAssertNotNil(t, "no rating card")
        XCTAssertGreaterThan(t ?? 0, 50, "too early")
        XCTAssertLessThan(t ?? 0, 80, "too late")
    }

    /// The real minute, spent in the editor (a full-screen cover on top of Home).
    @MainActor func test20_RatingCardInsideTheEditor() {
        launch(["-start", "editor", "-tool", "adjust", "-reviewAsked", "NO", "-secondsInApp", "0"], review: true)
        XCTAssertTrue(app.buttons["tool_adjust"].waitForExistence(timeout: 12))
        let t = waitForRating(100); snap("e20_rating"); report("editor: \(t ?? -1) s")
        XCTAssertNotNil(t)
        for host in [app!, board] where host.buttons["Not Now"].exists { host.buttons["Not Now"].tap(); break }
        pause(2); XCTAssertFalse(ratingCard)
        XCTAssertNil(waitForRating(8), "asked twice")
        tap("tool_filters")
    }

    @MainActor private func leaveAndReturn() {
        XCUIDevice.shared.press(.home); pause(2); app.activate(); pause(2.5)
    }

    /// Without a subscription the paywall opens on every return, and the edit underneath survives.
    @MainActor func test21_PaywallOnReturn() {
        editor("adjust"); slide("Brightness", to: 0.9); let b = badge
        for i in 0..<2 {
            leaveAndReturn(); snap("e21_return\(i)")
            XCTAssertTrue(app.buttons["buy"].exists, "no paywall, return \(i)")
            leaveAndReturn()                                     // already open: must not stack a second one
            tap("closePaywall"); pause(1.5)
            XCTAssertFalse(app.buttons["buy"].exists, "second paywall underneath")
            XCTAssertEqual(badge, b); XCTAssertTrue(app.buttons["save"].isHittable)
        }
        launch(["-start", "home"]); XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 8))
        tap("add"); pause(1); leaveAndReturn()
        XCTAssertTrue(app.buttons["buy"].exists, "over a dialog"); tap("closePaywall")
        launch(["-start", "onboarding1"]); XCTAssertTrue(app.buttons["continue"].waitForExistence(timeout: 8)); leaveAndReturn()
        XCTAssertFalse(app.buttons["buy"].exists, "not during onboarding")
        editor("adjust", extra: ["-pro", "yes"]); leaveAndReturn()
        XCTAssertFalse(app.buttons["buy"].exists, "subscribers never see it")
    }

    @MainActor func test22_PaywallAfterUnlock() throws {
        editor("adjust")
        let lock = NSSelectorFromString("pressLockButton")
        try XCTSkipUnless(XCUIDevice.shared.responds(to: lock), "no lock button here")
        XCUIDevice.shared.perform(lock); pause(3); snap("e22_locked")
        XCUIDevice.shared.press(.home); pause(1.5)
        if !app.buttons["buy"].exists {
            board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.995))
                .press(forDuration: 0.05, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)), withVelocity: .fast, thenHoldForDuration: 0)
            pause(3)
        }
        snap("e22_unlocked")
        XCTAssertTrue(app.buttons["buy"].waitForExistence(timeout: 5))
        tap("closePaywall"); pause(1); XCTAssertTrue(app.buttons["save"].isHittable)
    }

    // MARK: Gallery → edit → save → reopen → relaunch

    @MainActor func test02_GalleryEditSaveReopen() {
        app = XCUIApplication(); app.resetAuthorizationStatus(for: .photos)
        launch(["-hasOnboarded", "YES"])
        tap("editPhoto", 8)
        answerAlert(["Allow Full Access", "Allow Access to All Photos"], timeout: 5)
        pause(2.5); snap("e02_picker")
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        let found = photo.waitForExistence(timeout: 25)      // the first launch of the system picker can be slow
        pause(1); snap("e02_picker_loaded")
        // On iPad the sidebar has a small "Photos" icon too: take a real thumbnail.
        let thumb = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).allElementsBoundByIndex.first { $0.frame.width > 70 && $0.isHittable }
        if let thumb { thumb.tap() } else {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45)).tap()
        }
        let imported = app.buttons["tool_adjust"].waitForExistence(timeout: 20)
        if !imported { snap("e02_not_imported") }
        XCTAssertTrue(imported, "photo was not imported (photo in picker: \(found))")
        XCTAssertFalse(app.buttons["save"].isEnabled, "nothing to save before a tool is chosen")
        snap("e02_imported")
        tap("tool_adjust")
        slide("Brightness", to: 0.8)
        let value = badge
        XCTAssertTrue(value.hasPrefix("+"), value)
        tap("save")
        answerAlert(["Allow Full Access", "Allow", "Add Photos Only", "OK"], timeout: 2)
        pause(3.5)
        XCTAssertFalse(app.staticTexts["Photo was not saved"].exists)
        tap("back")
        XCTAssertTrue(app.buttons["Open project"].firstMatch.waitForExistence(timeout: 6), "saved project is missing on Home")

        launch(["-hasOnboarded", "YES"])            // survives a restart
        XCTAssertTrue(app.buttons["Open project"].firstMatch.waitForExistence(timeout: 8))
        snap("e02_home")
        app.buttons["Open project"].firstMatch.tap()
        tap("tool_adjust", 12); pause(0.5)
        XCTAssertEqual(badge, value, "the recipe must be restored")
        slide("Brightness", to: 0.3)
        XCTAssertTrue(badge.hasPrefix("-"), badge)
        tap("save"); pause(3.5)
        let before = app.buttons["Open project"].exists
        _ = before
        tap("back")
        tap("seeAll")
        XCTAssertTrue(app.buttons["more_1"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["more_2"].exists, "saving an opened project must update it, not add another one")
        // clean up after ourselves
        tap("more_1"); tap("Delete"); tap("dialogPrimary"); pause(0.8)
        XCTAssertTrue(app.staticTexts["It's empty here..."].exists)
    }

    // MARK: Tools

    @MainActor func test03_AdjustEveryTool() {
        editor("adjust")
        tap("Undo")                                  // the debug start applies +25
        for (i, n) in ["Brightness", "Saturation", "Exposure", "Contrast", "Highlights", "Shadows"].enumerated() {
            tap(n)
            XCTAssertEqual(badge, "0", n)
            slide(n, to: i % 2 == 0 ? 0.95 : 0.05)
            let b = badge
            XCTAssertTrue(b.hasPrefix(i % 2 == 0 ? "+" : "-"), "\(n) \(b)")
        }
        pause(1); snap("e03_all_adjust")
        for _ in 0..<6 { tap("Undo") }
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
        for _ in 0..<6 { tap("Redo") }
        XCTAssertFalse(app.buttons["Redo"].isEnabled)
        tap("Brightness"); XCTAssertTrue(badge.hasPrefix("+"))
    }

    @MainActor func test04_RetouchEveryTool() {
        editor("retouch", extra: ["-pro", "yes"]); pause(2)
        tap("Undo")
        for n in ["Smooth", "Details", "Brighten", "Wrinkles", "Eyes", "Whiten", "Tan"] {
            tap(n); slide(n, to: 0.9)
            XCTAssertTrue(badge.hasPrefix("+"), "\(n) \(badge)")
        }
        pause(1.5); snap("e04_all_retouch")
        for n in ["Light", "Deep"] { tap(n); pause(1); snap("e04_tan_" + n) }
    }

    @MainActor func test05_FiltersAndFrames() {
        editor("filters"); pause(1.5)
        for n in ["Original", "Natural", "Matte", "Soft", "Studio", "Drama"] {
            tap(n); XCTAssertEqual(badge, "100"); pause(0.4)
        }
        slide("Intensity", to: 0.4)
        XCTAssertNotEqual(badge, "100")
        snap("e05_drama40")
        tap("tool_frame")
        for n in ["White", "Black", "Cream", "Lime", "Blur"] { tap(n); pause(0.4) }
        slide("Width", to: 0.9); pause(0.8); snap("e05_blur_frame")
        tap("None"); XCTAssertEqual(badge, "0")
    }

    @MainActor func test06_CropRotateFlip() {
        editor("crop", extra: ["-pro", "yes"]); pause(1)
        for r in ["Free", "1:1", "4:3", "9:16", "16:9", "2:3", "3:2", "3:4"] { tap(r); pause(0.25) }
        for a in ["Rotate R", "Flip H", "Flip V", "Rotate L", "Rotate R"] { tap(a); pause(0.4) }
        snap("e06_rotated")
        tap("Free")
        let w = app.windows.firstMatch
        w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).press(forDuration: 0.1, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.35)))
        tap("tool_adjust"); pause(1); snap("e06_result")
        tap("tool_remove"); tap("Brush"); pause(0.5)
        // brush coordinates must follow the rotation
        w.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.32)).press(forDuration: 0.1, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32)))
        snap("e06_brush_on_rotated")
        tap("removeButton"); pause(6); snap("e06_removed_on_rotated")
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
    }

    @MainActor func test06b_DragEveryCropCorner() {
        editor("crop"); pause(1)
        for ratio in ["Free", "1:1", "9:16"] {
            tap(ratio); pause(0.4)
            for i in 0..<4 {
                let c = app.descendants(matching: .any)["cropCorner_\(i)"].firstMatch
                XCTAssertTrue(c.waitForExistence(timeout: 3), "corner \(i)")
                let before = c.frame
                let dx: CGFloat = i % 2 == 0 ? 40 : -40, dy: CGFloat = i < 2 ? 50 : -50
                let from = c.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: dx, dy: dy))); pause(0.3)
                XCTAssertEqual(app.state, .runningForeground, "crash at \(ratio), corner \(i)")
                guard app.state == .runningForeground else { return }
                XCTAssertNotEqual(before, c.frame, "\(ratio), corner \(i) did not move")
            }
            snap("e06b_" + ratio.replacingOccurrences(of: ":", with: "x"))
        }
        tap("tool_adjust"); pause(1); snap("e06b_result")
    }

    @MainActor func test07_RemovePeople() {
        editor("remove", photo: "sample_people", extra: ["-mode", "people", "-pro", "yes"])
        XCTAssertTrue(app.buttons["Person 1"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["removeButton"].isEnabled)
        app.buttons["Person 1"].tap(); pause(0.4)
        XCTAssertTrue(app.staticTexts["1 person selected"].exists); snap("e07_selected")
        tap("removeButton"); pause(7); snap("e07_removed")
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
        tap("Undo"); pause(3); snap("e07_undone")
        XCTAssertTrue(app.buttons["Person 1"].waitForExistence(timeout: 10), "people must be found again after undo")
    }

    @MainActor func test08_BackgroundNeverBlocks() {
        editor("remove", extra: ["-mode", "background", "-pro", "yes"])
        tap("removeButton"); pause(6); snap("e08_background")
        tap("People"); tap("Brush"); tap("tool_adjust")
        XCTAssertNotEqual(badge, "-")
    }

    // MARK: Leaving, limits, dialogs

    @MainActor func test09_UnsavedChanges() {
        editor("adjust")
        tap("back")
        XCTAssertTrue(app.staticTexts["Leave without saving?"].waitForExistence(timeout: 3)); snap("e09_discard")
        tap("dialogSecondary"); pause(0.5)
        XCTAssertTrue(app.buttons["tool_adjust"].isHittable)
        tap("back"); tap("dialogPrimary")
        XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 5))
    }

    /// Free tools save without limits; a paid edit left from an old subscription asks for Pro.
    @MainActor func test10_FreeToolsAreUnlimited() {
        editor("filters")
        for i in 0..<4 {
            tap(["Matte", "Soft", "Studio", "Drama"][i]); tap("save")
            answerAlert(["Allow Full Access", "Allow", "Add Photos Only"], timeout: 1.5); pause(3)
            XCTAssertFalse(app.buttons["closePaywall"].exists, "save \(i)")
        }
        editor("vhs"); tap("save")
        XCTAssertTrue(app.buttons["closePaywall"].waitForExistence(timeout: 5)); tap("closePaywall"); pause(0.8)
        XCTAssertEqual(badge, "TAPE", "edits must survive the paywall")
    }

    /// Exactly the paid functions of the design are marked and locked: sheet → paywall. Subscribers see no marks.
    @MainActor func test10b_PaidToolsAreLocked() {
        editor("adjust"); snap("e10b_bar")
        for (tool, paid) in [("adjust", false), ("filters", false), ("retouch", true), ("remove", true), ("background", true), ("light", true), ("vhs", true), ("crop", false), ("frame", false)] {
            XCTAssertEqual(app.buttons["tool_" + tool].value as? String == "Pro", paid, tool)
        }
        func locked(_ id: String, _ title: String) {
            tap(id); XCTAssertTrue(app.staticTexts[title + " is a Pro tool"].waitForExistence(timeout: 3), id); pause(0.4); snap("e10b_lock_" + id)
            tap("dialogSecondary"); pause(0.6)
        }
        locked("tool_retouch", "Retouch"); locked("tool_remove", "Remove"); locked("tool_background", "Change Background"); locked("tool_light", "Studio Light"); locked("tool_vhs", "VHS"); snap("e10b_bar_end")
        tap("tool_remove"); tap("dialogPrimary")
        XCTAssertTrue(app.buttons["buy"].waitForExistence(timeout: 5)); pause(1); snap("e10b_paywall")
        tap("closePaywall"); pause(1); XCTAssertTrue(app.buttons["save"].isHittable)
        editor("adjust", extra: ["-pro", "yes"])
        for t in ["retouch", "remove", "background", "light", "vhs"] { XCTAssertNotEqual(app.buttons["tool_" + t].value as? String, "Pro") }
    }

    /// The four new tools with a subscription, saved and undone.
    @MainActor func test10c_NewProTools() {
        editor("adjust", extra: ["-pro", "yes", "-subject", "oval"])
        tap("Undo")
        tap("tool_background"); pause(2.5); XCTAssertEqual(badge, "ORIGINAL")
        tap("Color"); pause(1); snap("e10c_color"); tap("Color FF7A59"); pause(0.6)
        tap("Gradient"); tap("Violet"); pause(1); snap("e10c_gradient")
        tap("Clear"); pause(1); snap("e10c_clear"); XCTAssertEqual(badge, "CLEAR")
        tap("Undo"); XCTAssertEqual(badge, "GRADIENT"); tap("Original"); XCTAssertEqual(badge, "ORIGINAL")
        tap("tool_light"); XCTAssertEqual(badge, "OFF")
        for n in ["Natural", "Studio", "Soft box", "Rim", "Warm"] { tap(n); pause(0.7); snap("e10c_light_" + n) }
        slide("Intensity", to: 0.95); slide("Softness", to: 0.2)
        let lamp = app.descendants(matching: .any)["lamp"].firstMatch; XCTAssertTrue(lamp.exists)
        lamp.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).press(forDuration: 0.1, thenDragTo: lamp.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35)))
        pause(1); snap("e10c_light_moved"); tap("None"); XCTAssertEqual(badge, "OFF")
        tap("tool_vhs")
        for n in ["Tape", "Glitch", "Camcorder"] { tap(n); XCTAssertEqual(badge, n.uppercased()); pause(0.8); snap("e10c_vhs_" + n) }
        slide("Distortion", to: 1); slide("Noise", to: 1); pause(1); snap("e10c_vhs_max")
        app.switches["stamp"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); pause(1); snap("e10c_vhs_nostamp")
        tap("save"); answerAlert(["Allow Full Access", "Allow", "Add Photos Only"], timeout: 2); pause(3)
        XCTAssertFalse(app.buttons["closePaywall"].exists)
    }

    @MainActor func test11_ProjectsScreen() {
        launch(["-start", "projects", "-samples"])
        XCTAssertTrue(app.buttons["more_1"].waitForExistence(timeout: 8))
        tap("Yesterday"); pause(0.4); XCTAssertTrue(app.buttons["more_2"].exists); XCTAssertFalse(app.buttons["more_3"].exists)
        tap("Today"); pause(0.4); XCTAssertTrue(app.buttons["more_4"].exists)
        tap("All")
        tap("more_1"); tap("Share"); pause(6); snap("e11_share")
        if UIDevice.current.userInterfaceIdiom == .phone, app.buttons["header.closeButton"].exists {
            XCTAssertGreaterThan(app.buttons["header.closeButton"].frame.minY, app.frame.height * 0.2, "share sheet is misplaced")
        }
        let close = app.buttons["header.closeButton"].exists ? app.buttons["header.closeButton"] : app.buttons["Close"].firstMatch
        if close.exists { close.tap() } else { app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.13)).tap() }
        pause(1.2)
        tap("more_1"); tap("Edit photo")
        XCTAssertTrue(app.buttons["tool_adjust"].waitForExistence(timeout: 10)); tap("back")
        tap("back")
        XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 5))
    }

    @MainActor func test12_Settings() {
        launch(["-start", "settings"])
        XCTAssertTrue(app.buttons["Contact Us"].waitForExistence(timeout: 8))
        tap("Contact Us"); pause(1.5); snap("e12_contact")
        if app.alerts.buttons["OK"].exists { app.alerts.buttons["OK"].tap() } else { app.activate() }
        pause(0.8)
        tap("Share app"); pause(2); snap("e12_share")
        let close = app.buttons["header.closeButton"].exists ? app.buttons["header.closeButton"] : app.buttons["Close"].firstMatch
        if close.exists { close.tap() } else { app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.13)).tap() }
        pause(1.2)
        for link in ["Terms of Use", "Privacy Policy"] { tap(link); pause(2.5); app.activate(); pause(2.5)
            tap("closePaywall"); pause(1)                         // coming back from Safari opens the paywall, as from anywhere else
            XCTAssertTrue(app.buttons[link].isHittable, link)
        }
        tap("getPro"); tap("closePaywall"); pause(0.6)
        tap("back"); XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 4))
    }

    @MainActor func test13_CameraWithoutCamera() {
        launch(["-start", "home"])
        tap("add", 8); tap("Take a photo")
        answerAlert(["Allow", "OK"], timeout: 3); pause(1.5); snap("e13_camera")
        tap("dialogSecondary")
        XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 5))
    }

    @MainActor func test14_PhotosDenied() {
        app = XCUIApplication(); app.resetAuthorizationStatus(for: .photos)
        launch(["-start", "home"])
        tap("editPhoto", 8)
        answerAlert(["Don’t Allow", "Don't Allow"], timeout: 6)
        XCTAssertTrue(app.staticTexts["No access to photos."].waitForExistence(timeout: 5)); snap("e14_denied")
        tap("dialogSecondary"); pause(0.5)
        XCTAssertTrue(app.buttons["editPhoto"].isHittable)
        app.resetAuthorizationStatus(for: .photos)
    }

    @MainActor func test15_PickerCancelled() {
        app = XCUIApplication(); app.resetAuthorizationStatus(for: .photos)
        launch(["-start", "home"])
        tap("editPhoto", 8)
        answerAlert(["Allow Full Access", "Allow Access to All Photos"], timeout: 6); pause(2)
        let c = app.buttons["Cancel"].firstMatch.exists ? app.buttons["Cancel"].firstMatch : app.buttons["Close"].firstMatch
        XCTAssertTrue(c.waitForExistence(timeout: 5)); c.tap()
        XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 5)); pause(0.8)
        XCTAssertTrue(app.buttons["editPhoto"].isHittable)
    }

    /// No connection to the store: a clear message, and the paywall stays usable.
    @MainActor func test18_BuyWhenStoreIsUnavailable() throws {
        launch(["-start", "paywall"])
        XCTAssertTrue(app.buttons["buy"].waitForExistence(timeout: 8)); pause(1)
        tap("buy")
        let ok = app.alerts.buttons["OK"]
        guard ok.waitForExistence(timeout: 15) else { throw XCTSkip("the store answered, nothing to check here") }
        snap("e18_store_unavailable"); ok.tap(); pause(0.6)
        XCTAssertTrue(app.buttons["buy"].isEnabled); XCTAssertTrue(app.buttons["buy"].isHittable)
        tap("closePaywall"); XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 4))
    }

    /// iPad: rotating in the middle of an edit keeps everything.
    @MainActor func test16_RotationKeepsEdits() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPhone is portrait only")
        editor("adjust"); slide("Brightness", to: 0.9)
        let b = badge
        XCUIDevice.shared.orientation = .landscapeRight; pause(2)
        XCTAssertEqual(badge, b); snap("e16_landscape")
        tap("tool_crop"); tap("1:1"); tap("tool_adjust")
        XCUIDevice.shared.orientation = .portrait; pause(2)
        XCTAssertEqual(badge, b); XCTAssertTrue(app.buttons["save"].isHittable)
    }

    /// 220 random taps and drags in the editor: must neither crash nor freeze.
    @MainActor func test17_Monkey() {
        editor("adjust")
        var seed: UInt64 = 20261223
        func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 33) / CGFloat(UInt64(1) << 31) }
        let w = app.windows.firstMatch
        var trail: [String] = []
        for i in 0..<220 {
            let ax = 0.03 + 0.94 * rnd(), ay = 0.14 + 0.82 * rnd()
            let p = w.coordinate(withNormalizedOffset: CGVector(dx: ax, dy: ay))
            if i % 4 == 0 {
                let bx = 0.05 + 0.9 * rnd(), by = 0.15 + 0.7 * rnd()
                trail.append(String(format: "%d drag %.3f,%.3f → %.3f,%.3f", i, ax, ay, bx, by))
                p.press(forDuration: 0.03, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: bx, dy: by)))
            } else { trail.append(String(format: "%d tap %.3f,%.3f", i, ax, ay)); p.tap() }
            guard app.state != .runningForeground else { continue }
            pause(2)
            let state = app.state.rawValue                       // 1 = not running (crash), 2–3 = background
            report("state \(state)\n" + trail.suffix(12).joined(separator: "\n") + "\n\n" + latestCrash())
            snap("e17_left")
            XCTAssertNotEqual(state, XCUIApplication.State.notRunning.rawValue, "crash after action \(i): \(trail.suffix(3))")
            if state == XCUIApplication.State.notRunning.rawValue { return }
            app.activate(); pause(1)                              // a system gesture sent the app to the background
        }
        pause(8); snap("e17_after_monkey")
        tap("tool_adjust")
        XCTAssertNotEqual(badge, "-")
    }
}
