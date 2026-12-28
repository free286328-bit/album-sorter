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
        capture("start")
        XCTAssertTrue(ready, app.debugDescription)
    }

    /// 테스트 앨범을 만들어 촬영 시기를 정하는 화면까지 따라가 본다.
    func testAnalysisScreens() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["시작"].tap()
        XCTAssertTrue(app.staticTexts["앨범을 선택하세요."].waitForExistence(timeout: 30))
        app.buttons["테스트 앨범 만들기"].tap()
        let analyze = app.buttons["촬영 시기 알아보기"]
        XCTAssertTrue(analyze.waitForExistence(timeout: 30), app.debugDescription)
        analyze.tap()
        app.buttons["분석 시작"].tap()
        let finished = app.staticTexts["분석을 마쳤습니다."].waitForExistence(timeout: 120)
        capture("analysis")
        XCTAssertTrue(finished, app.debugDescription)
        let section = app.staticTexts["비슷한 장면끼리"]
        for _ in 0..<4 where !section.exists { app.swipeUp() }
        XCTAssertTrue(section.exists, app.debugDescription)
        let group = app.buttons.matching(NSPredicate(format: "label CONTAINS '정렬 가능'")).firstMatch
        // 목록은 화면에 보이는 줄만 만들므로 내려가며 찾는다.
        for _ in 0..<5 where !(group.exists && group.isHittable) { app.swipeUp() }
        XCTAssertTrue(group.exists && group.isHittable)
        group.tap()
        XCTAssertTrue(app.staticTexts["정할 시기"].waitForExistence(timeout: 30), app.debugDescription)
        capture("group")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '연도'")).firstMatch.tap()
        app.buttons["2023"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '2023-01-01 ~ 2023-12-31'")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        let save = app.buttons["1개에 적용"]
        for _ in 0..<3 where !save.isHittable { app.swipeUp() }
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))
        let ready = app.staticTexts["trusted-count"]
        for _ in 0..<5 where !ready.exists { app.swipeDown() }
        XCTAssertTrue(ready.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(ready.label.contains("1 / 12"), ready.label)
        let preview = app.buttons.matching(NSPredicate(format: "label CONTAINS '전체 순서 미리보기'")).firstMatch
        for _ in 0..<4 where !preview.isHittable { app.swipeDown() }
        preview.tap()
        XCTAssertTrue(app.switches.matching(NSPredicate(format: "label CONTAINS '바뀌는 위치만'")).firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        capture("dated")
    }

    private func capture(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
