import XCTest

final class TabClickUITests: XCTestCase {
    /// This uses XCTest's real accessibility-based taps on a native TabBar.
    /// It proves the isolated UIKit delegate-to-player hookup and reselect;
    /// it is not an end-to-end launch of Rowe, and requires hosted iPhone CI.
    @MainActor
    func testRealTabButtonsStartOneAuthoredTimelinePerTapIncludingReselect() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        let names = ["Home", "Classes", "Pinboard", "Tasks", "Calendar"]
        var counts = [Int](repeating: 0, count: names.count)

        func expect(_ index: Int, suffix: String) {
            let label = "tab=\(index) callbacks=\(counts.map { String($0) }.joined(separator: ",")) \(suffix)"
            let status = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                               "iconse-click-status", label)).firstMatch
            let found = status.waitForExistence(timeout: 8)
            if !found {
                let actual = app.staticTexts["iconse-click-status"].firstMatch
                XCTFail("Expected \(label); actual: \(actual.exists ? actual.label : "missing status label")")
            }
        }

        expect(0, suffix: "initial idle")
        // Five concepts, and then a tap on the already selected Home tab.
        // Each previous one-shot has really finished before the next click.
        for index in [1, 2, 3, 4, 0, 0] {
            let id = "iconse-probe-tab-\(index)"
            let candidate = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                               id, names[index])).firstMatch
            XCTAssertTrue(candidate.waitForExistence(timeout: 5), "Native \(names[index]) tab is inaccessible")
            XCTAssertTrue(candidate.isHittable)
            counts[index] += 1
            candidate.tap()
            expect(index, suffix: "moved=true rest=true idle=true selected=true others=true")
        }
    }
}
