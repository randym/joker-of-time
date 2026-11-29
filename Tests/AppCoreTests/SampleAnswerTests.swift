import XCTest
@testable import AppCore

/// A sample prompt answers nothing, by its buttons or its close button; an asked prompt posts its answer. A sample's
/// buttons are the real prompt's: a sample stop-work prompt that posted would clock the user out on its Return, from a
/// screenshot capture or the Develop menu.
final class SampleAnswerTests: XCTestCase {
    func testASampleAnswersNothingWhereAnAskedPromptPostsItsAnswer() {
        let center = NotificationCenter()
        let clockOut = Notification.Name("SampleAnswerTests.ClockOut")
        let heard = HeardAnswers()
        center.addObserver(heard, selector: #selector(HeardAnswers.answerPosted), name: clockOut, object: nil)

        PromptShowing.sample.answer(clockOut, on: center)
        XCTAssertEqual(heard.count, 0)

        PromptShowing.asked.answer(clockOut, on: center)
        XCTAssertEqual(heard.count, 1)
    }
}

/// Counts the answers posted: a post is delivered before it returns, so the count is read straight after.
private final class HeardAnswers: NSObject {
    private(set) var count = 0

    @objc func answerPosted() {
        count += 1
    }
}
