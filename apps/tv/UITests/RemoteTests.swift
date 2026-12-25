// Drives every screen with the Siri Remote and nothing else, so a focus trap, a dead button or a Back press that
// leaves the app fails here. Set TEST_RUNNER_LL_DEMO_DIR to apps/mac/Tests/GroundworkCoreTests/Fixtures (see the README);
// TEST_RUNNER_LL_SHOTS also saves a picture of each screen to that folder.

import XCTest

@MainActor
final class RemoteTests: XCTestCase {
    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared
    private let env = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        continueAfterFailure = false
        guard let demo = env["LL_DEMO_DIR"] else { throw XCTSkip("Set TEST_RUNNER_LL_DEMO_DIR to the sample files' folder.") }
        app = XCUIApplication()
        app.launchEnvironment["LL_DEMO_DIR"] = demo
        app.launchArguments = ["-showroom.ambientMinutes", "0", "-showroom.presentOnOpen", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["hero-open"].waitForExistence(timeout: 20))
    }

    // MARK: Helpers

    private func shot(_ name: String, after wait: TimeInterval = 1) {
        RunLoop.current.run(until: Date().addingTimeInterval(wait))
        guard let folder = env["LL_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
    private func press(_ b: XCUIRemote.Button, _ times: Int = 1) { for _ in 0..<times { remote.press(b); RunLoop.current.run(until: Date().addingTimeInterval(0.35)) } }
    private var focused: XCUIElement { app.descendants(matching: .any).element(matching: NSPredicate(format: "hasFocus == true")) }

    /// Steers the focus to an element the way a person would: up or down to its row, then along the row.
    private func focus(_ e: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(e) isn't on screen", file: file, line: line)
        for _ in 0..<24 {
            if e.hasFocus { return }
            let here = focused
            guard here.exists else { press(.down); continue }
            let a = here.frame, b = e.frame
            if b.minY >= a.maxY - 4 { press(.down) } else if b.maxY <= a.minY + 4 { press(.up) }
            else if b.midX > a.midX { press(.right) } else { press(.left) }
        }
        XCTFail("The remote can't reach \(e)", file: file, line: line)
    }
    private func select(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        focus(app.buttons[id].firstMatch, file: file, line: line); press(.select)
    }
    private func gone(_ e: XCUIElement) -> Bool { e.waitForNonExistence(timeout: 6) }
    /// A full screen viewer. The screen under it stays in the element tree, so the viewer itself is what to look for.
    private var viewer: XCUIElement { app.descendants(matching: .any)["viewer"].firstMatch }
    private func openMain() { select("hero-open"); XCTAssertTrue(app.buttons["section-Showcase"].waitForExistence(timeout: 10)) }
    /// Back goes to the tab bar from inside a tab, and leaves the app from the Home tab, so it's only pressed when it's needed.
    private func tab(_ name: String) {
        let bar = app.tabBars.buttons
        func onBar() -> Bool { bar.matching(NSPredicate(format: "hasFocus == true")).count > 0 }
        for _ in 0..<3 where !onBar() { press(.menu); RunLoop.current.run(until: Date().addingTimeInterval(0.6)) }
        focus(bar[name]); press(.select)
    }

    // MARK: Tests

    func testHomeAndTabs() {
        shot("home", after: 22)
        press(.down); shot("home-2"); press(.down); shot("home-3"); press(.down); shot("home-4"); press(.down, 2); shot("home-5")
        tab("Projects"); shot("projects", after: 2)
        press(.down); press(.right); press(.select); press(.down); shot("projects-filtered")
        tab("Catalog"); shot("catalog", after: 5)
        press(.down, 4); shot("catalog-2", after: 6)
        press(.select); shot("catalog-detail", after: 4)
        press(.menu)
        tab("Settings"); shot("settings", after: 2); press(.down, 5); shot("settings-2"); press(.down, 5); shot("settings-3")
        tab("Search"); shot("search")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testLeadAndVisit() {
        let lead = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Dana Whitfield'")).firstMatch
        focus(lead); press(.select)
        XCTAssertTrue(app.staticTexts["Dana Whitfield"].waitForExistence(timeout: 5)); shot("lead")
        press(.menu)
        XCTAssertTrue(lead.waitForExistence(timeout: 5))
    }

    func testStudioSections() {
        openMain(); shot("studio-showcase", after: 14)
        press(.down, 2); shot("studio-showcase-2", after: 5)
        press(.down); XCTAssertEqual(app.buttons.matching(NSPredicate(format: "hasFocus == true AND label CONTAINS 'Photo'")).count, 1, "The site photos aren't reachable")
        press(.down); shot("studio-showcase-3", after: 4)
        press(.menu)
    }

    func testViewersAlwaysLetGo() {
        openMain()
        let home = app.buttons["section-Showcase"]
        func visit(_ name: String, _ steps: () -> Void) {
            press(.select); XCTAssertTrue(viewer.waitForExistence(timeout: 6), "\(name) didn't open"); steps()
            press(.menu); XCTAssertTrue(gone(viewer) && home.exists, "Back didn't leave \(name)")
        }
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        focus(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Before & After'")).firstMatch)
        visit("the wipe") { shot("wipe", after: 6); press(.right, 3); shot("wipe-moved"); press(.select); shot("wipe-side"); press(.playPause); shot("wipe-play") }
        focus(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Compare Options'")).firstMatch)
        visit("option compare") { shot("options", after: 6) }
        press(.down)
        visit("the gallery") { shot("gallery", after: 5); press(.select); shot("gallery-zoom", after: 2) }
        select("section-Property"); shot("property", after: 6)
        focus(app.buttons["door-Explore in 3D"])
        visit("3D") { shot("scene", after: 9); press(.right, 3); press(.up, 2); shot("scene-orbit"); press(.select); press(.up, 3); shot("scene-walk", after: 2); remote.press(.select, forDuration: 1.2); shot("scene-evening", after: 5) }
        focus(app.buttons["door-Site Plan"])
        visit("the plan") { shot("plan", after: 4); press(.select); press(.right, 2); shot("plan-zoom") }
        focus(app.buttons["door-map"])
        visit("the map") { shot("map", after: 5) }
    }

    func testBriefProposalAndDesign() {
        openMain()
        select("section-Site Brief"); shot("brief", after: 4); press(.down, 2); shot("brief-2", after: 2)
        press(.menu)
        select("section-Proposal"); shot("proposal", after: 6); press(.down, 2); shot("proposal-2", after: 2); press(.down, 2); shot("proposal-3", after: 1)
        press(.menu)
        select("section-Design with AI"); shot("design", after: 4); press(.down, 3); shot("design-2", after: 1)
        press(.menu)
        XCTAssertTrue(app.buttons["section-Showcase"].waitForExistence(timeout: 5))
        press(.menu)
        XCTAssertTrue(app.buttons["hero-open"].waitForExistence(timeout: 6))
    }

    func testPresentationHidesTheOffice() {
        openMain()
        func headerShowsStage() -> Bool { app.staticTexts.matching(NSPredicate(format: "label == 'Proposal Sent'")).allElementsBoundByIndex.contains { $0.frame.midY < 200 && $0.frame.minY > 0 } }
        XCTAssertTrue(app.buttons["section-Design with AI"].exists && headerShowsStage())
        select("present"); shot("presenting")
        XCTAssertTrue(gone(app.buttons["section-Design with AI"]))
        // Home is still in the tree under the project and shows the stage lower down, so only this screen's header counts.
        XCTAssertFalse(headerShowsStage())
        select("section-Proposal"); shot("presenting-proposal", after: 3)
        press(.menu)
        XCTAssertTrue(app.buttons["Keep Presenting"].firstMatch.waitForExistence(timeout: 5)); shot("presenting-leave")
        // An accidental second press has to keep presenting.
        press(.select); XCTAssertTrue(app.buttons["Keep Presenting"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["section-Design with AI"].exists)
    }

    func testAmbient() {
        press(.playPause); XCTAssertTrue(viewer.waitForExistence(timeout: 6)); shot("ambient-start", after: 3)
        shot("ambient", after: 24); shot("ambient-2", after: 13)
        press(.playPause); XCTAssertTrue(gone(viewer), "Play/Pause didn't close it")
        press(.playPause); XCTAssertTrue(viewer.waitForExistence(timeout: 6))
        press(.menu); XCTAssertTrue(gone(viewer), "Back didn't close it")
        XCTAssertTrue(app.buttons["hero-open"].waitForExistence(timeout: 6))
    }
}
