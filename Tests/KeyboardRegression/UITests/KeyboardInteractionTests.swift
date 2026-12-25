import XCTest

final nonisolated class KeyboardInteractionTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPresentationWithoutKeyboardIsInteractive() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["source.present"].tap()
        let action = app.buttons["overlay.action"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        action.tap()
        XCTAssertEqual(action.label, "Overlay action: 1")
        app.buttons["overlay.close"].tap()
        XCTAssertTrue(app.buttons["source.present"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testKeyboardTapsAreBlockedUntilDismissal() {
        let app = XCUIApplication()
        app.launchArguments = ["--retain-on-outside-tap"]
        app.launch()
        let field = app.textFields["source.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let key = app.keys["q"]
        XCTAssertTrue(key.waitForExistence(timeout: 5), "Enable the simulator software keyboard")
        key.tap()
        XCTAssertEqual(field.value as? String, "q")
        let keyFrame = key.frame
        let keyboardPoint = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: keyFrame.midX, dy: keyFrame.midY))

        app.buttons["source.present"].tap()
        let action = app.buttons["overlay.action"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        // Tap the same physical key position; accessibility alone can bypass
        // hit testing and windowLevel alone says nothing about remote surfaces.
        for _ in 0 ..< 3 {
            keyboardPoint.tap()
        }
        // The globe and dictation dock use UIKit's special hit-test route.
        // Touch both bottom corners as well as an ordinary letter key.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.955)).tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.955)).tap()
        XCTAssertTrue(action.exists)
        XCTAssertEqual(app.staticTexts["overlay.input"].label, "Input: q")
        action.tap()
        XCTAssertEqual(action.label, "Overlay action: 1")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Content covers keyboard and receives taps"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["overlay.close"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "q")
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        keyboardPoint.tap()
        XCTAssertEqual(field.value as? String, "qq", "Typing resumes without refocusing")
    }

    @MainActor
    func testKeyboardAppearingAfterPresentationIsAlsoBlocked() {
        let app = XCUIApplication()
        app.launchArguments = ["--retain-on-outside-tap", "--keyboard-after-presentation"]
        app.launch()
        app.textFields["source.text"].tap()
        let key = app.keys["q"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        let keyFrame = key.frame
        let keyboardPoint = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: keyFrame.midX, dy: keyFrame.midY))
        app.buttons["source.hideKeyboard"].tap()
        XCTAssertTrue(key.waitForNonExistence(timeout: 5))
        app.buttons["source.present"].tap()
        let action = app.buttons["overlay.action"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        // Wait for the deferred source focus and keyboard animation to finish.
        let ready = expectation(description: "Keyboard shown after presentation")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { ready.fulfill() }
        wait(for: [ready], timeout: 4)
        for _ in 0 ..< 3 {
            keyboardPoint.tap()
        }
        action.tap()
        XCTAssertEqual(action.label, "Overlay action: 1")
        XCTAssertEqual(app.staticTexts["overlay.input"].label, "Input: q")
        app.buttons["overlay.close"].tap()
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        XCTAssertEqual(app.textFields["source.text"].value as? String, "qq")
    }

    @MainActor
    func testKeyboardTapDismissesWithoutTypingThrough() {
        let app = XCUIApplication()
        app.launch()
        let field = app.textFields["source.text"]
        field.tap()
        let key = app.keys["q"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        let frame = key.frame
        let point = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        app.buttons["source.present"].tap()
        XCTAssertTrue(app.buttons["overlay.close"].waitForExistence(timeout: 5))
        point.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "q")
        point.tap()
        XCTAssertEqual(field.value as? String, "qq")
    }
}
