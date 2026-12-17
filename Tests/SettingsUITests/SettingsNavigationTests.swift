import XCTest

@MainActor
final class SettingsNavigationTests: XCTestCase {
    private func openSettings() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-didOfferSetup", "YES"]
        app.launch()
        let gear = app.buttons["设置"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 3))
        return app
    }

    private func swipeBack(_ app: XCUIApplication) {
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.42))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.42))
        edge.press(forDuration: 0.05, thenDragTo: end)
    }

    func testEditorAndSettingsReturnOneLevelAtATime() {
        let app = openSettings()
        app.buttons["个人资料"].tap()
        XCTAssertTrue(app.navigationBars["个人资料"].waitForExistence(timeout: 3))
        swipeBack(app)
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 3))
        swipeBack(app)
        XCTAssertTrue(app.navigationBars["今日饮食"].waitForExistence(timeout: 3))
    }

    func testSwipeFromNestedKeyEditorReturnsToProvider() {
        let app = openSettings()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "AI 服务")).firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "API Key")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["API Key"].waitForExistence(timeout: 3))
        swipeBack(app)
        XCTAssertTrue(app.navigationBars["AI 服务"].waitForExistence(timeout: 3))
        swipeBack(app)
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 3))
    }

    func testSwipeProtectsUnsavedPreferences() {
        let app = openSettings()
        app.buttons["饮食偏好与忌口"].tap()
        let input = app.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 3))
        input.tap()
        input.typeText("test")
        swipeBack(app)
        XCTAssertTrue(app.buttons["继续编辑"].waitForExistence(timeout: 3))
        app.buttons["继续编辑"].tap()
        XCTAssertTrue((input.value as? String)?.contains("test") == true)
        swipeBack(app)
        app.buttons["放弃修改"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 3))
    }
}
