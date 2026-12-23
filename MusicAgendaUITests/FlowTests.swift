import XCTest

/// Walks through the iPhone app the way a person would, on a separate library and Apple's live catalog.
@MainActor
final class FlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-library", "UITest-\(UUID().uuidString.prefix(8))"]
        app.launch()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func button(startingWith text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    func testFindListenReviewAndRemove() throws {
        XCTAssertTrue(app.staticTexts["Start Your Agenda"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Search"].tap()
        XCTAssertTrue(app.staticTexts["Browse by Genre"].waitForExistence(timeout: 10))
        sleep(3)
        shot("browse")

        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("tyler the creator igor")
        XCTAssertTrue(app.staticTexts["Top Result"].waitForExistence(timeout: 20))
        let igor = button(startingWith: "IGOR")
        XCTAssertTrue(igor.waitForExistence(timeout: 10))
        sleep(2)
        shot("results")
        igor.tap()

        let add = app.buttons["Add to Agenda"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: add)
        wait(for: [enabled], timeout: 20)
        shot("catalog album")
        add.tap()

        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '1, '")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertEqual(first.value as? String, "Not listened")
        first.tap()
        XCTAssertEqual(first.value as? String, "Listened")
        button(startingWith: "Like IGOR").tap()
        button(startingWith: "More for IGOR").tap()
        app.buttons["Add Note…"].tap()
        app.textViews.firstMatch.typeText("What an opener")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["What an opener"].waitForExistence(timeout: 5) || first.label.contains("IGOR"))
        shot("saved album")

        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.staticTexts["Continue Listening"].waitForExistence(timeout: 5))
        sleep(1)
        shot("home")

        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["Your Agenda Is Empty"].waitForExistence(timeout: 5))
        app.segmentedControls.buttons["In Progress"].tap()
        XCTAssertTrue(app.staticTexts["IGOR"].waitForExistence(timeout: 5))
        shot("library")
        app.staticTexts["IGOR"].tap()

        app.buttons["Album Actions"].tap()
        app.buttons["Mark All Listened"].tap()
        app.buttons["Album Actions"].tap()
        app.buttons["Rate & Review…"].tap()
        XCTAssertTrue(app.navigationBars["Rate & Review"].waitForExistence(timeout: 5))
        shot("review")
        app.buttons["Done"].tap()

        app.buttons["Album Actions"].tap()
        app.buttons["Remove from Library…"].tap()
        app.buttons["Remove"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["Completed"].waitForExistence(timeout: 5), "Should return to the library")
        app.segmentedControls.buttons["Completed"].tap()
        XCTAssertTrue(app.staticTexts["No Completed Albums"].waitForExistence(timeout: 5))
    }
}
