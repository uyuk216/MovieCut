import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11 バッチB: 失敗なのに成功表示になる群の回帰テスト。
@MainActor
final class BC11BatchBFailureDisplayTests: XCTestCase {
    private func tmp(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("bc11b-\(UUID().uuidString)-\(name)")
    }

    // MARK: BC11-24

    func testReviewCommentExportJSONFailureIsNotReportedAsSuccess() {
        let m = ProjectModel(project: Project.new())
        let url = tmp("rc.json")
        defer { try? FileManager.default.removeItem(at: url) }
        let ok = m.writeReviewComments(to: url, jsonData: { nil })
        XCTAssertFalse(ok)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotNil(m.errorMessage)
        XCTAssertFalse((m.statusText ?? "").contains("書き出しました"))
    }

    func testReviewCommentExportSuccessStillReportsSuccess() {
        let m = ProjectModel(project: Project.new())
        let url = tmp("rc.json")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(m.writeReviewComments(to: url))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue((m.statusText ?? "").contains("書き出しました"))
    }
}
