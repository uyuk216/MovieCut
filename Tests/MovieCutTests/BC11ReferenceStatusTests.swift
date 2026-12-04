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

    /// 同じパスのまま中身が変わったら、再確定(再取得)で新しい状態を拾う(画面側は前面復帰で同じ入口を呼ぶ)。
    func testSamePathContentChangeIsPickedUpOnRecheck() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("bc11-05-\(UUID().uuidString).cube")
        defer { try? FileManager.default.removeItem(at: f) }
        let cube = "LUT_3D_SIZE 2\n" + (0..<8).map { i in "\(i & 1) \((i >> 1) & 1) \((i >> 2) & 1)" }.joined(separator: "\n") + "\n"
        try Data(cube.utf8).write(to: f)
        let before = await ReferenceFileStatus.lut(f.path)
        XCTAssertEqual(before, .ok)
        try Data("broken now, and longer than before".utf8).write(to: f)
        let after = await ReferenceFileStatus.lut(f.path)
        XCTAssertEqual(after, .invalid)
    }
}
