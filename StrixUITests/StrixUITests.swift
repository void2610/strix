//
//  StrixUITests.swift
//  StrixUITests
//
//  Created by Shuya Izumi on 2026/04/07.
//

import XCTest

final class StrixUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
    }

    @MainActor
    func testSearchSuggestionTapExecutesSearchAndKeepsQuery() throws {
        let app = XCUIApplication()
        app.launch()

        // 検索タブへ移動（動画は再生しないため無音）
        let searchTab = app.tabBars.buttons["検索"]
        XCTAssertTrue(searchTab.waitForExistence(timeout: 10))
        searchTab.tap()

        // 検索バーに入力してサジェストを表示
        let searchField = app.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 10))
        searchField.tap()
        searchField.typeText("SwiftUI")

        let firstSuggestion = app.buttons["search.suggestion.0"]
        XCTAssertTrue(firstSuggestion.waitForExistence(timeout: 10), "サジェスト候補が表示されない")
        let tappedTitle = firstSuggestion.label

        // サジェストを 1 回タップ（キーボードの検索は押さない）
        firstSuggestion.tap()

        // 検索結果が表示され、検索欄の文面が空にリセットされていないこと
        let resultsList = app.collectionViews["search.resultsList"]
        let resultsTable = app.tables["search.resultsList"]
        let resultsAppeared = resultsList.waitForExistence(timeout: 15) || resultsTable.waitForExistence(timeout: 1)
        XCTAssertTrue(resultsAppeared, "サジェストタップ後に検索結果リストが表示されない")

        // 1 秒待ってもサジェストが再出現せず、検索欄の文面も残っていること
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertFalse(app.buttons["search.suggestion.0"].exists, "検索後にサジェストが再出現している")
        let fieldValue = searchField.value as? String ?? ""
        XCTAssertFalse(fieldValue.isEmpty, "検索欄の文面が空にリセットされた")
        if !tappedTitle.isEmpty {
            XCTAssertEqual(fieldValue, tappedTitle)
        }
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
