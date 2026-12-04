import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-05: LUT・色調転写の参照ファイルの状態確認は、メインスレッドの外で行う(body から呼ばない)。
final class BC11ReferenceStatusTests: XCTestCase {
    @MainActor
    func testMissingPathResolvesWithoutBlockingMain() async {
        let lut = await ReferenceFileStatus.lut("/nonexistent/a.cube")
        let ref = await ReferenceFileStatus.colorTransfer("/nonexistent/a.png")
        XCTAssertEqual(lut, .missing)
        XCTAssertEqual(ref, .missing)
    }

    func testInvalidFileIsReported() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("bc11-05-\(UUID().uuidString)")
        try Data("not a cube".utf8).write(to: f)
        defer { try? FileManager.default.removeItem(at: f) }
        let lut = await ReferenceFileStatus.lut(f.path)
        let ref = await ReferenceFileStatus.colorTransfer(f.path)
        XCTAssertEqual(lut, .invalid)
        XCTAssertEqual(ref, .invalid)
    }
}
