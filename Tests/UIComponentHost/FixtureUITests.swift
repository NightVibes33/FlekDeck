import XCTest
import CoreGraphics

final class FixtureUITests: XCTestCase {
    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func assertLabel(_ element: XCUIElement, _ expected: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let condition = NSPredicate(format: "exists == true AND label == %@", expected)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: condition, object: element)], timeout: 12),
                       .completed, "Expected \(expected)", file: file, line: line)
    }

    private func assertValue(_ element: XCUIElement, _ expected: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let condition = NSPredicate(format: "exists == true AND value == %@", expected)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: condition, object: element)], timeout: 12),
                       .completed, "Expected switch value \(expected)", file: file, line: line)
    }

    private func openMenuItem(_ title: String, in app: XCUIApplication) {
        let menu = app.buttons["fixture-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        menu.tap()
        let item = app.descendants(matching: .any).matching(identifier: title).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 12), "Missing menu item: \(title)")
        item.tap()
    }

    private func cancelPlainTextPicker(in app: XCUIApplication, checkpoint: String) {
        openMenuItem("Open text picker", in: app)
        // UIDocumentPicker is system-hosted. Its Cancel is normally exposed
        // through the presenting app's accessibility tree. Fail honestly if the
        // selected simulator runtime does not expose that control.
        let cancel = app.buttons.matching(NSPredicate(format: "label == %@", "Cancel")).firstMatch
        guard cancel.waitForExistence(timeout: 20) else {
            capture("\(checkpoint)-picker-not-accessible")
            XCTFail("Native picker Cancel is not exposed on this simulator")
            return
        }
        capture(checkpoint)
        cancel.tap()
    }

    func testCardAndNativeDialogs() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let language = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments = language + ["--reset-card-fixture"]
        app.launch()

        let toggle = app.switches["fixture-background-toggle"]
        let card = app.buttons["fixture-card"]
        assertLabel(app.staticTexts["window-ready"], "Alternate window ready")
        XCTAssertTrue(card.waitForExistence(timeout: 12))
        assertValue(toggle, "1")
        let onFrame = card.frame
        XCTAssertGreaterThan(onFrame.width, 100)
        XCTAssertGreaterThan(onFrame.height, 80)
        capture("01-card-backgrounds-on")
        toggle.tap()
        assertValue(toggle, "0")
        let offFrame = card.frame
        XCTAssertEqual(onFrame.size.width, offFrame.size.width, accuracy: 1)
        XCTAssertEqual(onFrame.size.height, offFrame.size.height, accuracy: 1)
        // Tap away from the icon itself to verify the invisible background
        // doesn't remove the card's full-size hit target.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.45)).tap()
        assertLabel(app.staticTexts["tap-count"], "Card taps: 1")
        capture("02-card-backgrounds-off")
        app.terminate()
        app.launchArguments = language
        app.launch()
        assertValue(toggle, "0")
        assertLabel(app.staticTexts["window-ready"], "Alternate window ready")
        capture("03-card-preference-after-relaunch")

        openMenuItem("Open note dialog", in: app)
        let alert = app.alerts["Fixture note"]
        XCTAssertTrue(alert.waitForExistence(timeout: 12), "Expected actual native text alert")
        let field = alert.textFields.firstMatch
        XCTAssertTrue(field.exists)
        field.tap()
        field.typeText("fixture alpha")
        capture("04-native-text-alert")
        alert.buttons["OK"].tap()
        assertLabel(app.staticTexts["accepted-result"], "Accepted: fixture alpha (1)")

        openMenuItem("Open note dialog", in: app)
        XCTAssertTrue(alert.waitForExistence(timeout: 12))
        alert.buttons["Cancel"].tap()
        assertLabel(app.staticTexts["cancelled-result"], "Cancelled: 1")
        assertLabel(app.staticTexts["accepted-result"], "Accepted: fixture alpha (1)")
        capture("05-native-text-alert-cancelled")

        cancelPlainTextPicker(in: app, checkpoint: "06-native-plaintext-picker")
        assertLabel(app.staticTexts["picker-result"], "Picker dismissals: 1, selections: 0")
        cancelPlainTextPicker(in: app, checkpoint: "07-native-plaintext-picker-reopened")
        assertLabel(app.staticTexts["picker-result"], "Picker dismissals: 2, selections: 0")
        capture("08-final-fixture-results")
    }
}
