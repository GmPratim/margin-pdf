import XCTest

final class MarginUITests: XCTestCase {
  @MainActor func testOpenPanelAndPrivacySettings() {
    let app = XCUIApplication()
    app.launch()
    defer { app.terminate() }
    let choose = app.buttons["Choose a PDF"].firstMatch
    XCTAssertTrue(choose.waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["Recent PDFs"].exists)
    choose.click()
    let cancel = app.buttons["Cancel"].firstMatch
    XCTAssertTrue(cancel.waitForExistence(timeout: 10))
    app.typeKey(.escape, modifierFlags: [])
    app.typeKey(",", modifierFlags: .command)
    let preferences = app.windows["Margin Settings"]
    XCTAssertTrue(preferences.waitForExistence(timeout: 5))
    XCTAssertTrue(preferences.checkBoxes["Hide my name from new annotations"].exists)
    app.typeKey("w", modifierFlags: .command)
    app.typeKey("o", modifierFlags: .command)
    XCTAssertTrue(cancel.waitForExistence(timeout: 5))
    app.typeKey(.escape, modifierFlags: [])
  }
}
