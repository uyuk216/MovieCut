import XCTest
@testable import MovieCut

/// BC11-14: 数値欄は、触っていない(丸めた表示のままの)ときに確定しない。入力した値そのものが確定対象。
final class BC11NumFieldCommitTests: XCTestCase {
    private let clamp: (Double) -> Double = { max(0, min(10, $0)) }

    func testUntouchedRoundedDisplayDoesNotCommit() {
        // 値 0.12345 は 0.123 と表示される。触らずにフォーカスが外れても確定しない
        let shown = NumField.format(0.12345, decimals: 3)
        XCTAssertEqual(NumField.resolveCommit(text: shown, shown: shown, clamp: clamp), .unchanged)
    }

    func testTypedValueCommitsAsTyped() {
        let r = NumField.resolveCommit(text: "0.12345", shown: "0.123", clamp: clamp)
        XCTAssertEqual(r, .value(0.12345), "丸めずに、入力した値そのものを渡す")
    }

    func testOutOfRangeIsClampedAndInvalidIsRejected() {
        XCTAssertEqual(NumField.resolveCommit(text: "99", shown: "1", clamp: clamp), .value(10))
        XCTAssertEqual(NumField.resolveCommit(text: "abc", shown: "1", clamp: clamp), .invalid)
        XCTAssertEqual(NumField.resolveCommit(text: "nan", shown: "1", clamp: clamp), .invalid)
    }

    func testSecondResolveAfterCommitIsNoOp() {
        // Return で確定 → shown が確定後の表示に更新される → 続くフォーカス解除は何もしない
        guard case .value(let v) = NumField.resolveCommit(text: "2.5", shown: "1", clamp: clamp) else { return XCTFail() }
        let shown = NumField.format(v, decimals: 2)
        XCTAssertEqual(NumField.resolveCommit(text: shown, shown: shown, clamp: clamp), .unchanged)
    }
}
