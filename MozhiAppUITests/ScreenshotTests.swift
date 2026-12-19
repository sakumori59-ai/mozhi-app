import XCTest

/// Screenshot self-check (0.4.11): walks the app
/// the way iuL's recordings do and keeps one
/// PNG per screen as a test attachment, so a
/// Codemagic run (workflow ios-screenshots)
/// produces a full visual pass without iuL
/// installing anything. The server is
/// unreachable in the simulator by design —
/// 「服务器没连上」 states are expected content,
/// not failures. No network is used.
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-uiTestingScreenshots"]
        app.launch()
    }

    func testScreenshotWalk() throws {
        // 01 主聊天列表 (launch lands here).
        let menuButton = app.buttons["打开侧边菜单"]
        XCTAssertTrue(menuButton.waitForExistence(timeout: 15),
                      "top bar menu button should appear")
        settle()
        snap("01-主聊天列表")

        // 02/03 侧边菜单 + 滚动后 (0.4.11 fix:
        // the menu must scroll; the scrolled shot
        // proves content below the fold moved).
        menuButton.tap()
        XCTAssertTrue(app.staticTexts["选项卡"].waitForExistence(timeout: 5))
        settle()
        snap("02-侧边菜单")
        swipeUpInDrawer()
        settle()
        snap("03-侧边菜单滚动后")

        // Back to the list, then into a chat.
        tapDrawerRow("主聊天")
        settle()
        openFirstConversation()
        let optionsButton = app.buttons["对话选项"]
        XCTAssertTrue(optionsButton.waitForExistence(timeout: 10),
                      "chat page should open")
        settle()
        snap("04-聊天页")

        // 05 ••• 菜单 (custom 260pt card).
        optionsButton.tap()
        settle()
        snap("05-对话菜单")
        // Tap away to close the card.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.55)).tap()
        settle()

        // 06–10 状态页五页签.
        let avatarButton = app.buttons["看莫栀的状态"]
        XCTAssertTrue(avatarButton.waitForExistence(timeout: 5))
        avatarButton.tap()
        XCTAssertTrue(app.buttons["动态记录"].waitForExistence(timeout: 5))
        settle()
        snap("06-状态页-动态记录")
        app.buttons["批准"].tap()
        settle()
        snap("07-状态页-批准")
        app.buttons["电脑"].tap()
        settle()
        snap("08-状态页-电脑")
        app.buttons["近期"].tap()
        settle()
        snap("09-状态页-近期")
        app.buttons["身份"].tap()
        settle()
        snap("10-状态页-身份")
        app.buttons["关闭"].tap()
        settle()

        // 11 左边缘滑出侧边菜单 (0.4.11 fix:
        // edge swipe from chat opens the menu).
        edgeSwipeOpen()
        settle()
        snap("11-聊天页左边缘滑出菜单")
        tapDrawerRow("主聊天")
        settle()

        // 12–15 四个标签页 via the tab bar.
        app.buttons["动态"].tap()
        settle()
        snap("12-动态")
        app.buttons["点子"].tap()
        settle()
        snap("13-点子")
        app.buttons["目标"].tap()
        settle()
        snap("14-目标")
        app.buttons["资源库"].tap()
        settle()
        snap("15-资源库")
    }

    // MARK: - Helpers

    /// Keep a full-screen PNG as a named test
    /// attachment (exported by CI).
    private func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Let animations (drawer slide, menu card,
    /// tab switch) finish before the shot.
    private func settle() {
        Thread.sleep(forTimeInterval: 0.7)
    }

    /// Drawer rows are Buttons whose label merges
    /// title + subtitle; match by prefix.
    private func tapDrawerRow(_ title: String) {
        let row = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        if row.waitForExistence(timeout: 5) {
            row.tap()
        }
    }

    /// Vertical swipe inside the drawer area
    /// (left 314pt of the screen).
    private func swipeUpInDrawer() {
        let start = app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.35, dy: 0.75))
        let end = app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.35, dy: 0.35))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// Left-edge rightward drag: opens the side
    /// menu from the chat page.
    private func edgeSwipeOpen() {
        let start = app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        let end = app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// Open the first conversation in the list.
    /// The greeting thread is seeded on first
    /// launch, so a row exists; fall back to a
    /// coordinate tap on the first row area.
    private func openFirstConversation() {
        let options = app.buttons["对话选项"]
        let greeting = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "宝宝")).firstMatch
        if greeting.waitForExistence(timeout: 5) {
            greeting.tap()
            if options.waitForExistence(timeout: 4) { return }
        }
        // Row tap selected but did not push (seen
        // on CI): fall back to creating a chat via
        // the compose button, which always opens
        // the chat page.
        let compose = app.buttons["新对话"]
        if compose.waitForExistence(timeout: 5) {
            compose.tap()
            if options.waitForExistence(timeout: 6) { return }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30)).tap()
        _ = options.waitForExistence(timeout: 6)
    }
}
