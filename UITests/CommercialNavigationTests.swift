import XCTest

final class CommercialNavigationTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testOpenClosePaywallAndFreeSettingsEnglish() {
        let app = open(language: "en", locale: "en_US")
        verifyPaywall(in: app, headline: "See Your Progress Like Never Before", setting: "Explore Pro", file: "Paywall-en")
        let close = app.navigationBars.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.buttons["Explore Pro"].exists)
        let backup = app.staticTexts["Encrypted backup"]
        for _ in 0..<4 where !backup.exists { app.swipeUp() }
        XCTAssertTrue(backup.exists)
    }

    @MainActor
    func testOpenActualPaywallArabic() {
        let app = open(language: "ar", locale: "ar_IQ")
        verifyPaywall(in: app, headline: "شوف تطورك بطريقة جديدة", setting: "استكشف Pro", file: "Paywall-ar")
    }

    @MainActor
    private func open(language: String, locale: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        app.launch()
        let tab = app.tabBars.buttons[language == "ar" ? "الإعدادات" : "Settings"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        return app
    }

    @MainActor
    private func verifyPaywall(in app: XCUIApplication, headline: String, setting: String, file: String) {
        let button = app.buttons[setting]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        XCTAssertTrue(app.staticTexts[headline].waitForExistence(timeout: 10))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = file
        capture.lifetime = .keepAlways
        add(capture)
    }
}
