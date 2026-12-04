import XCTest
@testable import MovieCut

/// BC11-19: 位置合わせガイドの % 欄は、Return でもフォーカスが外れたときでも確定する。不正入力は元に戻す。
final class BC11MatchGuidePercentFieldTests: XCTestCase {
    func testTypedPercentIsCommitted() {
        XCTAssertEqual(MatchGuidePercentField.resolve(text: "42.5", shown: "30.0"), .value(42.5))
    }

    func testUntouchedFieldIsNotCommitted() {
        let shown = MatchGuidePercentField.format(0.3)
        XCTAssertEqual(shown, "30.0")
        XCTAssertEqual(MatchGuidePercentField.resolve(text: shown, shown: shown), .unchanged)
    }

    func testInvalidInputIsRejectedSoTheFieldRevertsToTheOldValue() {
        XCTAssertEqual(MatchGuidePercentField.resolve(text: "abc", shown: "30.0"), .invalid)
        XCTAssertEqual(MatchGuidePercentField.resolve(text: "", shown: "30.0"), .invalid)
    }
}
