import XCTest
import SwiftUI
import UniformTypeIdentifiers
import MovieCutCore
@testable import MovieCut

/// 「開く」で他社形式(.prproj)を渡したときの変換と、他社形式への保存の拒否。
@MainActor
final class ForeignFormatDocumentTests: XCTestCase {
    /// Core テストと同じフィクスチャを相対パスで読む。
    private func prprojData() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MovieCutCoreTests/Fixtures/prproj-basic.prproj")
        return try Data(contentsOf: url)
    }

    func testOpeningPrprojConvertsAndQueuesReport() throws {
        let data = try prprojData()
        let expected = try PrprojImporter.parse(data: data).project
        let doc = try ProjectDocument(contentType: .prproj, data: data)
        let p = doc.model.project
        XCTAssertEqual(p.width, expected.width)
        XCTAssertEqual(p.height, expected.height)
        XCTAssertEqual(p.allClips.count, expected.allClips.count)
        XCTAssertGreaterThan(p.allClips.count, 0)
        let report = try XCTUnwrap(doc.model.pendingImportReport)
        XCTAssertEqual(report.title, "Premiere Pro プロジェクトを読み込みました")
        XCTAssertFalse(report.lines.isEmpty)
    }

    func testSnapshotRefusesForeignFormats() throws {
        let data = try prprojData()
        let doc = try ProjectDocument(contentType: .prproj, data: data)
        for t in [UTType.prproj, .otio, .ymmp, .xml, .edl, .exo] {
            XCTAssertThrowsError(try doc.snapshot(contentType: t), "\(t.identifier) へは保存しない")
        }
        XCTAssertNoThrow(try doc.snapshot(contentType: .mcpjc))
    }
}
