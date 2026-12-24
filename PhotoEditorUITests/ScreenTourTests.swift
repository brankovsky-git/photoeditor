import XCTest

/// Opens every screen and state and saves a screenshot. iPads are also shot in landscape.
final class ScreenTourTests: XCTestCase {
    private let screens: [(name: String, args: [String])] = [
        ("01_splash", ["-start", "splash"]),
        ("02_onboarding1", ["-start", "onboarding1"]), ("03_onboarding2", ["-start", "onboarding2"]), ("04_onboarding3", ["-start", "onboarding3"]),
        ("05_paywall", ["-start", "onboardingPaywall"]),
        ("06_home", ["-start", "home", "-samples"]), ("07_home_empty", ["-start", "home"]), ("08_source", ["-start", "source", "-samples"]),
        ("09_projects", ["-start", "projects", "-samples"]), ("10_menu", ["-start", "menu", "-samples"]), ("11_delete", ["-start", "delete", "-samples"]),
        ("12_photos_denied", ["-start", "photosDenied", "-samples"]), ("13_camera_denied", ["-start", "cameraDenied"]),
        ("14_settings", ["-start", "settings"]), ("15_settings_pro", ["-start", "settings", "-pro", "yes"]),
        ("16_import", ["-start", "import", "-photo", "sample_flowers"]), ("17_review", ["-start", "review"]),
        ("20_editor_empty", ["-start", "editor"]), ("21_adjust", ["-start", "editor", "-tool", "adjust"]), ("22_filters", ["-start", "editor", "-tool", "filters"]),
        ("23_retouch", ["-start", "editor", "-tool", "retouch"]), ("24_retouch_noface", ["-start", "editor", "-tool", "retouch", "-photo", "app_logo"]),
        ("25_crop", ["-start", "editor", "-tool", "crop"]), ("26_people", ["-start", "editor", "-tool", "remove", "-mode", "people", "-photo", "sample_people", "-pro", "yes"]),
        ("27_brush", ["-start", "editor", "-tool", "remove", "-mode", "brush"]), ("28_background", ["-start", "editor", "-tool", "remove", "-mode", "background"]),
        ("34_change_background", ["-start", "editor", "-tool", "background", "-subject", "oval", "-pro", "yes"]),
        ("35_light", ["-start", "editor", "-tool", "light", "-pro", "yes"]), ("36_vhs", ["-start", "editor", "-tool", "vhs", "-pro", "yes"]),
        ("29_frame", ["-start", "editor", "-tool", "frame"]),
        ("30_removing", ["-start", "editor", "-tool", "remove", "-mode", "brush", "-editorState", "removing"]),
        ("31_saved", ["-start", "editor", "-tool", "adjust", "-editorState", "saved"]), ("32_failed", ["-start", "editor", "-tool", "adjust", "-editorState", "failed"]),
        ("33_retry", ["-start", "editor", "-tool", "remove", "-editorState", "retry"]),
        ("37_export", ["-start", "editor", "-tool", "adjust", "-editorState", "export"]),
    ]

    override func setUp() { continueAfterFailure = true }

    @MainActor func testTour() {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        for landscape in pad ? [false, true] : [false] {
            XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
            for s in screens {
                let app = XCUIApplication()
                app.launchArguments = s.args + ["-reviewAsked", "YES"]
                app.launch()
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), s.name)
                Thread.sleep(forTimeInterval: s.args.contains("editor") ? 2.6 : 1.2)
                snap(s.name + (landscape ? "_L" : ""))
                app.terminate()
            }
        }
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor func testUndoWithoutRemoval() {
        let app = XCUIApplication()
        app.launchArguments = ["-start", "editor", "-tool", "adjust"] + ["-reviewAsked", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 10))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["Redo"].isEnabled)
        app.buttons["tool_filters"].tap()
        XCTAssertTrue(app.buttons["Matte"].waitForExistence(timeout: 3))
    }

    /// Onboarding and both paywall variants only: a quick visual check for every device.
    @MainActor func testStoryScreens() {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        for landscape in pad ? [false, true] : [false] {
            XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
            for (name, args) in [("50_onb", ["-start", "onboarding1"]), ("51_trial", ["-start", "onboardingPaywall"]), ("52_no_trial", ["-start", "onboardingPaywall", "-trial", "none"])] {
                let app = XCUIApplication(); app.launchArguments = args + ["-reviewAsked", "YES"]; app.launch()
                let main = app.buttons[name == "50_onb" ? "continue" : "buy"]
                XCTAssertTrue(main.waitForExistence(timeout: 10)); XCTAssertTrue(main.isHittable)
                if name != "50_onb" {
                    let terms = app.staticTexts["planTerms"]
                    XCTAssertEqual(terms.label.contains("free"), name == "51_trial", terms.label)
                    for (plan, price) in [("yearly", "$39.99/year"), ("monthly", "$14.99/month"), ("weekly", "$6.99/week")] {
                        let cell = app.buttons["plan_" + plan]
                        XCTAssertTrue(cell.isHittable, plan); cell.tap(); Thread.sleep(forTimeInterval: 0.4)
                        XCTAssertTrue(cell.isSelected, plan)
                        XCTAssertTrue(terms.label.contains(price), terms.label)
                        XCTAssertEqual(main.label.contains("Trial"), name == "51_trial" && plan == "weekly", main.label)
                        if plan == "yearly" { snap("53_yearly_" + name + (landscape ? "_L" : "")) }
                    }
                    for id in ["closePaywall", "Restore", "Terms", "Privacy"] { XCTAssertTrue(app.buttons[id].isHittable, id) }
                }
                Thread.sleep(forTimeInterval: 1); snap(name + (landscape ? "_L" : "")); snap(name + "_b" + (landscape ? "_L" : ""))
                app.terminate()
            }
        }
        XCUIDevice.shared.orientation = .portrait
    }

    /// Every dialog can be closed and leaves a working screen behind.
    @MainActor func testDialogsDoNotBlockTheScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-start", "home", "-samples"] + ["-reviewAsked", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["add"].waitForExistence(timeout: 10))
        app.buttons["add"].tap()
        app.buttons["Cancel"].tap()
        app.buttons["seeAll"].tap()
        XCTAssertTrue(app.buttons["more_1"].waitForExistence(timeout: 4))
        app.buttons["more_1"].tap(); app.buttons["Duplicate"].tap()
        app.buttons["more_1"].tap(); app.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["dialogPrimary"].waitForExistence(timeout: 3))
        app.buttons["dialogPrimary"].tap()
        app.buttons["Yesterday"].tap()
        app.buttons["back"].tap()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 3))
        app.buttons["settings"].tap()
        app.buttons["getPro"].tap()
        XCTAssertTrue(app.buttons["buy"].waitForExistence(timeout: 4))
        for id in ["buy", "closePaywall", "Restore", "Terms", "Privacy"] { XCTAssertTrue(app.buttons[id].isHittable, id) }
        app.buttons["closePaywall"].tap()
        XCTAssertTrue(app.buttons["back"].waitForExistence(timeout: 3))
    }

    /// Onboarding from the first launch to Home, then edit and save a project.
    @MainActor func testOnboardingAndSave() {
        var app = XCUIApplication()
        app.launchArguments = ["-start", "onboarding1"] + ["-reviewAsked", "YES"]
        app.launch()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<6 where !app.buttons["closePaywall"].exists {
            if app.buttons["continue"].exists { app.buttons["continue"].tap() }
            Thread.sleep(forTimeInterval: 1.8)
        }
        XCTAssertTrue(app.buttons["closePaywall"].waitForExistence(timeout: 5))
        app.buttons["closePaywall"].tap()
        XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 5))

        app = XCUIApplication()
        app.launchArguments = ["-start", "editor", "-tool", "adjust"] + ["-reviewAsked", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 10))
        app.buttons["save"].tap()
        for name in ["Allow", "Add Photos Only", "OK"] where board.buttons[name].waitForExistence(timeout: 2) { board.buttons[name].tap(); break }
        Thread.sleep(forTimeInterval: 1); snap("43_saving")
        Thread.sleep(forTimeInterval: 3); snap("44_after_save")
        XCTAssertFalse(app.staticTexts["Photo was not saved"].exists)
        app.buttons["back"].tap()
        XCTAssertTrue(app.buttons["editPhoto"].waitForExistence(timeout: 5), "saved work must not ask for confirmation")
        snap("45_home_after_save")
    }

    /// Paint, remove, undo – the main flow end to end.
    @MainActor func testBrushRemoval() {
        let app = XCUIApplication()
        app.launchArguments = ["-start", "editor", "-tool", "remove", "-mode", "brush"] + ["-reviewAsked", "YES"]
        app.launch()
        let c = app.windows.firstMatch
        XCTAssertTrue(app.buttons["removeButton"].waitForExistence(timeout: 10))
        c.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.30)).press(forDuration: 0.1, thenDragTo: c.coordinate(withNormalizedOffset: CGVector(dx: 0.38, dy: 0.34)))
        snap("40_painted")
        app.buttons["removeButton"].tap()
        Thread.sleep(forTimeInterval: 6)
        snap("41_removed")
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
        XCTAssertTrue(app.buttons["Undo"].isHittable, "the screen must react again after the status card is gone")
        app.buttons["Undo"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        snap("42_undone")
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
        XCTAssertTrue(app.buttons["Redo"].isEnabled)
    }
}
