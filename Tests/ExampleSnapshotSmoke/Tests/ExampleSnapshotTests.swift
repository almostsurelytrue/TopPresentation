import XCTest

final class ExampleSnapshotTests: XCTestCase {
    @MainActor
    private func launchExample() -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "com.toppresentation.TopPresentationExample")
        app.launch()
        return app
    }

    @MainActor
    func testHeroOpensAndReturnsToItsThumbnail() {
        let app = launchExample()
        let thumbnail = app.buttons["sample.hero"]
        let artwork = app.buttons["sample.hero.close"]
        XCTAssertTrue(thumbnail.waitForExistence(timeout: 5))
        let start = thumbnail.frame
        for tapOutside in [false, true] {
            thumbnail.tap()
            XCTAssertTrue(artwork.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(artwork.frame.width, start.width)
            XCTAssertTrue(app.frame.contains(artwork.frame))
            if tapOutside {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
            } else {
                artwork.tap()
            }
            XCTAssertTrue(thumbnail.waitForExistence(timeout: 5))
            XCTAssertEqual(thumbnail.frame, start)
        }
    }

    @MainActor
    func testHeroHitches() {
        let app = launchExample()
        let thumbnail = app.buttons["sample.hero"]
        let artwork = app.buttons["sample.hero.close"]
        XCTAssertTrue(thumbnail.waitForExistence(timeout: 5))
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTHitchMetric(application: app)], options: options) {
            thumbnail.tap()
            artwork.tap()
        }
        XCTAssertTrue(thumbnail.waitForExistence(timeout: 5))
    }

    @MainActor
    func testMenuAndSlidersReopenFromTheirButtons() {
        let app = launchExample()
        func dismiss() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.12)).tap()
        }

        let menu = app.buttons["sample.glassMenu"]
        let photos = app.buttons.matching(NSPredicate(format: "label == 'Photos'")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        let menuFrame = menu.frame
        for _ in 0 ..< 2 {
            menu.tap()
            XCTAssertTrue(photos.waitForExistence(timeout: 5))
            dismiss()
            XCTAssertTrue(photos.waitForNonExistence(timeout: 5))
            XCTAssertTrue(menu.waitForExistence(timeout: 5))
            XCTAssertEqual(menu.frame, menuFrame)
        }

        for identifier in ["sample.glassSlider", "sample.continuousGlassSlider"] {
            let launcher = app.buttons[identifier]
            let start = launcher.frame
            let slider = app.sliders["glassSlider.control"]
            launcher.tap()
            XCTAssertTrue(slider.waitForExistence(timeout: 5))
            XCTAssertTrue(app.frame.contains(slider.frame))
            let previousValue = slider.value as? String
            slider.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).press(
                forDuration: 0.1,
                thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.5))
            )
            let newValue = slider.value as? String
            XCTAssertNotNil(newValue)
            XCTAssertNotEqual(newValue, previousValue)
            dismiss()
            XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
            XCTAssertTrue(launcher.waitForExistence(timeout: 5))
            XCTAssertEqual(launcher.frame, start)
            launcher.tap()
            XCTAssertTrue(slider.waitForExistence(timeout: 5))
            XCTAssertEqual(slider.value as? String, newValue)
            dismiss()
            XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
            XCTAssertTrue(launcher.waitForExistence(timeout: 5))
            XCTAssertEqual(launcher.frame, start)
        }
    }

    @MainActor
    func testHoldingPlusSelectsArtworkWithoutOpeningTheMenu() {
        let app = launchExample()
        let plus = app.buttons["sample.glassMenu"]
        let close = app.buttons["sample.photos.close"]
        let photos = app.buttons.matching(NSPredicate(format: "label == 'Photos'")).firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        let start = plus.frame
        plus.press(forDuration: 0.6)
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertFalse(photos.exists)
        XCTAssertEqual(close.frame.midX, start.midX, accuracy: 1)
        XCTAssertEqual(close.frame.midY, start.midY, accuracy: 1)
        app.buttons["Morning"].tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["sample.hero"].label.contains("Morning selected"))
        XCTAssertEqual(plus.frame, start)

        plus.tap()
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        XCTAssertFalse(close.exists)
        photos.tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 5))

        plus.press(forDuration: 0.6)
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertFalse(photos.exists)
        close.tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        XCTAssertEqual(plus.frame, start)
    }

    @MainActor
    private func key(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.keys.matching(NSPredicate(format: "label ==[c] %@", name)).firstMatch
    }

    @MainActor
    private func focusComposer(in app: XCUIApplication) -> XCUIElement {
        let field = app.descendants(matching: .any).matching(identifier: "sample.messageField").firstMatch
        let key = key("a", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        // A hardware keyboard can leave a keyboard element with no onscreen keys.
        // Have XCTest bring them up, then restore the empty field with a real tap.
        if !key.wait(for: \.isHittable, toEqual: true, timeout: 2) {
            field.typeText(" ")
            let delete = app.keys["delete"]
            XCTAssertTrue(delete.wait(for: \.isHittable, toEqual: true, timeout: 5))
            delete.tap()
        }
        XCTAssertTrue(key.wait(for: \.isHittable, toEqual: true, timeout: 5))
        return field
    }

    @MainActor
    func testPhotoPickerHitchesWithKeyboard() {
        let app = launchExample()
        _ = focusComposer(in: app)
        let plus = app.buttons["sample.glassMenu"]
        let close = app.buttons["sample.photos.close"]
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTHitchMetric(application: app)], options: options) {
            plus.press(forDuration: 0.6)
            close.tap()
        }
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
    }

    @MainActor
    func testHoldingPlusKeepsTheKeyboardAndDraft() {
        let app = launchExample()
        let field = focusComposer(in: app)
        let plus = app.buttons["sample.glassMenu"]
        let close = app.buttons["sample.photos.close"]
        let key = key("a", in: app)
        key.tap()
        let draft = field.value as? String
        XCTAssertEqual(draft?.lowercased(), "a")
        let start = plus.frame
        let keyFrame = key.frame
        // The live keys are excluded from accessibility while the picker is open.
        let coveredKey = app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: keyFrame.midX, dy: keyFrame.midY)
        )
        for select in [false, true] {
            plus.press(forDuration: 0.6)
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            XCTAssertEqual(close.frame.midX, start.midX, accuracy: 1)
            XCTAssertEqual(close.frame.midY, start.midY, accuracy: 1)
            if select {
                app.buttons["Morning"].tap()
            } else {
                coveredKey.tap()
            }
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertTrue(key.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(field.value as? String, draft)
            XCTAssertEqual(key.frame, keyFrame)
            XCTAssertEqual(plus.frame, start)
        }
        XCTAssertTrue(app.buttons["sample.hero"].label.contains("Morning selected"))
        key.tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), "aa")
    }

    @MainActor
    func testComposerExpandsForTypingAndReturnsAfterSending() {
        let app = launchExample()
        let field = app.descendants(matching: .any).matching(identifier: "sample.messageField").firstMatch
        let menu = app.buttons["sample.glassMenu"]
        let detail = app.buttons["sample.glassSlider"]
        let level = app.buttons["sample.continuousGlassSlider"]
        let send = app.buttons["sample.send"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let compactDetail = detail.frame
        let compactLevel = level.frame
        XCTAssertEqual(field.frame.midY, menu.frame.midY, accuracy: 1)
        XCTAssertFalse(send.exists)

        field.tap()
        XCTAssertLessThan(field.frame.maxY, menu.frame.minY)
        XCTAssertLessThan(detail.frame.minX, compactDetail.minX)
        XCTAssertFalse(send.exists)
        // XCTest can start with a hardware keyboard. Its first text injection
        // brings the software keyboard up. Wait for a real key before continuing.
        field.typeText(" ")
        XCTAssertFalse(send.exists)
        XCTAssertTrue(key("h", in: app).wait(for: \.isHittable, toEqual: true, timeout: 5))
        for letter in "hello" {
            key(String(letter), in: app).tap()
        }
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertEqual(send.frame.midX, compactLevel.midX, accuracy: 1)
        XCTAssertLessThanOrEqual(level.frame.maxX, send.frame.minX)

        let draft = field.value as? String
        level.tap()
        let slider = app.sliders["glassSlider.control"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        let outside = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.14))
        outside.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        outside.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, draft)
        XCTAssertLessThan(field.frame.maxY, menu.frame.minY)

        send.tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["sample.hero"].label.lowercased().contains("sent “hello”"))
        XCTAssertEqual(detail.frame, compactDetail)
        XCTAssertEqual(level.frame, compactLevel)
    }

    @MainActor
    func testMenuSliderAndRotationPreserveKeyboard() {
        let app = launchExample()
        let field = focusComposer(in: app)
        func typeOnKeyboard(expecting text: String) {
            let key = key(String(text.suffix(1)), in: app)
            XCTAssertTrue(key.wait(for: \.isHittable, toEqual: true, timeout: 5))
            key.tap()
            XCTAssertEqual((field.value as? String)?.lowercased(), text)
        }
        typeOnKeyboard(expecting: "a")
        let thumbnail = app.buttons["sample.hero"]
        let sourceFrame = thumbnail.frame
        thumbnail.tap()
        let artwork = app.buttons["sample.hero.close"]
        XCTAssertTrue(artwork.waitForExistence(timeout: 5))
        artwork.tap()
        XCTAssertTrue(thumbnail.waitForExistence(timeout: 5))
        XCTAssertEqual(thumbnail.frame, sourceFrame)
        typeOnKeyboard(expecting: "an")

        app.buttons["sample.glassMenu"].tap()
        var photos: XCUIElement {
            app.buttons.matching(NSPredicate(format: "label == 'Photos'")).firstMatch
        }
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Example attachment menu over keyboard snapshot"
        attachment.lifetime = .keepAlways
        add(attachment)
        photos.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        typeOnKeyboard(expecting: "ant")

        app.buttons["sample.glassSlider"].tap()
        let slider = app.sliders["glassSlider.control"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        let previousValue = slider.value as? String
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
        )
        XCTAssertNotEqual(slider.value as? String, previousValue)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.15)).tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
        typeOnKeyboard(expecting: "anti")

        app.buttons["sample.glassMenu"].tap()
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(photos.waitForNonExistence(timeout: 5))
        typeOnKeyboard(expecting: "antic")
    }
}
