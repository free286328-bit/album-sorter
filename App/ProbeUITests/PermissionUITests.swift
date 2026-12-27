import XCTest

/// 실제 사용자처럼 허용 창을 눌러 사진 권한을 준다. PhotoLibraryTests보다 먼저 실행해야 한다.
final class PermissionUITests: XCTestCase {
    func testAllowFullPhotoAccess() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["시작"].tap()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons
            .matching(NSPredicate(format: "label CONTAINS[c] 'full access' OR label CONTAINS '전체 접근'")).firstMatch
        if allow.waitForExistence(timeout: 30) {
            allow.tap()
        } else {
            print(springboard.debugDescription)
        }

        let ready = app.staticTexts["앨범을 선택하세요."].waitForExistence(timeout: 30)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(ready, app.debugDescription)
    }
}
