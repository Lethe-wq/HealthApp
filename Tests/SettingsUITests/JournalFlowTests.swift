import XCTest

@MainActor
final class JournalFlowTests: XCTestCase {
    private func journal(setup: Bool = false, largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-didOfferSetup", setup ? "NO" : "YES"]
        if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"] }
        app.launch()
        return app
    }

    func testMealShortcutsAndPersonalization() {
        let app = journal()
        app.buttons["复用餐食"].tap()
        XCTAssertTrue(app.staticTexts["常吃套餐"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["关闭"].tap()
        app.buttons["AI 文字"].tap()
        XCTAssertTrue(app.buttons["餐具参考"].firstMatch.waitForExistence(timeout: 4))
    }

    func testNutritionReview() {
        let app = journal()
        app.tabBars.buttons["趋势"].tap()
        app.segmentedControls.buttons["饮食"].tap()
        XCTAssertTrue(app.buttons["记录日历"].waitForExistence(timeout: 3))
        app.buttons["记录日历"].tap()
        XCTAssertTrue(app.navigationBars["记录日历"].waitForExistence(timeout: 3))
    }

    func testQuickEntryAndNutritionDetails() {
        let app = journal()
        app.buttons["营养详情"].tap()
        XCTAssertTrue(app.buttons["收起详情"].waitForExistence(timeout: 2))
        app.buttons["收起详情"].tap()
        app.buttons["手动记录"].tap()
        XCTAssertTrue(app.navigationBars["手动添加食物"].waitForExistence(timeout: 4))
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["记录一餐"].waitForExistence(timeout: 3))
        app.buttons["取消"].tap()
        app.buttons["复用餐食"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["早餐"].waitForExistence(timeout: 3))
    }

    func testTrendTabsAndWeeklyReview() {
        let app = journal()
        app.tabBars.buttons["趋势"].tap()
        app.segmentedControls.buttons["饮食"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["30 天"].waitForExistence(timeout: 3))
        app.segmentedControls.buttons["身体"].tap()
        app.segmentedControls.buttons["活动"].tap()
        app.segmentedControls.buttons["总览"].tap()
        XCTAssertTrue(app.buttons["weeklyReport"].waitForExistence(timeout: 3))
        app.buttons["weeklyReport"].tap()
        XCTAssertTrue(app.navigationBars["减脂周报"].waitForExistence(timeout: 3))
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "核对完整日")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["请先在今天页确认餐食。"].waitForExistence(timeout: 2) || app.switches.count > 0)
    }

    func testWeeklyDetailsAndHistory() {
        let app = journal()
        app.tabBars.buttons["趋势"].tap()
        app.buttons["weeklyReport"].tap()
        let next = app.buttons["下一周"]
        XCTAssertTrue(next.waitForExistence(timeout: 4))
        XCTAssertFalse(next.isEnabled)
        app.buttons["weeklyProtein"].tap()
        XCTAssertTrue(app.navigationBars["逐日回看"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.segmentedControls.buttons["蛋白质"].isSelected)
        app.segmentedControls.buttons["热量"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["热量"].isSelected)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["上一周"].tap()
        XCTAssertTrue(next.isEnabled)
        app.buttons["weeklyGoal"].tap()
        XCTAssertTrue(app.navigationBars["历史目标"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["查看并确认热量目标"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["历史周报"].tap()
        XCTAssertTrue(app.navigationBars["历史周报"].waitForExistence(timeout: 3))
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "period-")).firstMatch.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 3))
        XCTAssertFalse(next.isEnabled)
        app.buttons["weeklyAI"].tap()
        XCTAssertTrue(app.navigationBars["AI 复盘"].waitForExistence(timeout: 3))
    }

    func testWeeklySwipesAndLargeText() {
        let app = journal(largeText: true)
        app.tabBars.buttons["趋势"].tap()
        app.buttons["weeklyReport"].tap()
        XCTAssertTrue(app.navigationBars["减脂周报"].waitForExistence(timeout: 4))
        app.swipeRight()
        XCTAssertTrue(app.buttons["下一周"].isEnabled)
        app.swipeLeft()
        XCTAssertFalse(app.buttons["下一周"].isEnabled)
        app.swipeUp()
        XCTAssertTrue(app.buttons["weeklyAI"].isHittable)
    }

    func testTrainingOpensLibraryAndFilters() {
        let app = journal()
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.buttons["开始全身力量"].waitForExistence(timeout: 2))
        app.buttons["动作库"].tap()
        XCTAssertTrue(app.buttons["全部肌群"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["全部器械"].exists)
    }

    func testManualGoalSetupDoesNotRequireProfile() {
        let app = journal(setup: true)
        app.buttons["手动填写"].tap()
        XCTAssertTrue(app.staticTexts["热量（千卡）"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["年龄（岁）"].exists)
    }
}
