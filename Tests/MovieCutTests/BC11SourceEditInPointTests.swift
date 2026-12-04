import XCTest
@testable import MovieCut

/// BC11-20: マッチフレームで開いた挿入・上書きシートは、素材を選び直しても開始位置を保つ。
final class BC11SourceEditInPointTests: XCTestCase {
    func testMatchFrameRequestKeepsInPointOnReselect() {
        XCTAssertTrue(SourceEditSheet.keepsInPointOnReselect(request: SourceEditRequest(path: "/a.mov", inPoint: 12.5)))
    }

    func testNormalRequestResetsInPointOnReselect() {
        XCTAssertFalse(SourceEditSheet.keepsInPointOnReselect(request: SourceEditRequest(path: "/a.mov", inPoint: nil)))
        XCTAssertFalse(SourceEditSheet.keepsInPointOnReselect(request: nil))
    }

    func testKeptInPointIsClampedIntoNewSourceDuration() {
        XCTAssertEqual(SourceEditSheet.clampedInPoint(12.5, duration: 5), 5 - 1.0 / 30, accuracy: 1e-9)
        XCTAssertEqual(SourceEditSheet.clampedInPoint(2, duration: 5), 2)
        XCTAssertEqual(SourceEditSheet.clampedInPoint(-1, duration: nil), 0)
    }
}
