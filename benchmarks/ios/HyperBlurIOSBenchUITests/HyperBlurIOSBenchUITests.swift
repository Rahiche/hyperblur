import XCTest

final class HyperBlurIOSBenchUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testHyperBlurBenchmarkAndLiquidGlassShowcase() throws {
        let app = XCUIApplication()
        app.launch()

        let summaryLabel = app.staticTexts["benchSummaryLabel"]
        XCTAssertTrue(
            summaryLabel.waitForExistence(timeout: 15.0),
            "benchSummaryLabel did not appear after launching HyperBlurIOSBench"
        )

        let donePredicate = NSPredicate(format: "label CONTAINS 'DONE'")
        let expectation = XCTNSPredicateExpectation(predicate: donePredicate, object: summaryLabel)
        let waitResult = XCTWaiter.wait(for: [expectation], timeout: 25.0)

        let summaryText = summaryLabel.label
        NSLog("HYPERBLUR_IOS_BENCH: UI_TEST_CAPTURED_SUMMARY:\n%@", summaryText)

        let textAttachment = XCTAttachment(string: summaryText)
        textAttachment.name = "HyperBlur_iOS_Benchmark_Summary"
        textAttachment.lifetime = .keepAlways
        add(textAttachment)

        XCTAssertEqual(
            waitResult,
            .completed,
            "Benchmark did not finish with DONE within 25s. Last label text:\n\(summaryText)"
        )
        XCTAssertTrue(summaryText.contains("DONE"), "Summary label must contain DONE")
        XCTAssertTrue(summaryText.contains("MPS Gaussian"), "Summary label must contain MPS Gaussian baseline")
        XCTAssertTrue(summaryText.contains("T-BN-RC4"), "Summary label must contain HyperBlur T-BN-RC4 result")

        // Let the live 120Hz Liquid Glass animation glide smoothly for 3s, capture a crisp screenshot,
        // then continue running for 7 more seconds (10s total) for a clean Firebase Test Lab video recording.
        Thread.sleep(forTimeInterval: 3.0)

        let screenshotAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshotAttachment.name = "HyperBlur_iOS_LiquidGlass_Scoreboard"
        screenshotAttachment.lifetime = .keepAlways
        add(screenshotAttachment)

        Thread.sleep(forTimeInterval: 7.0)

        XCTAssertTrue(app.state == .runningForeground, "App should remain running smoothly in foreground")
    }
}
