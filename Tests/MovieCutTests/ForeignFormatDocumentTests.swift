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

    func testOpeningEdlConvertsAndQueuesReport() throws {
        let text = """
        TITLE: 経由テスト
        FCM: NON-DROP FRAME

        001  REEL1    V     C        00:00:01:00 00:00:03:00 00:00:00:00 00:00:02:00
        * SOURCE FILE: /media/first.mp4
        """
        let doc = try ProjectDocument(contentType: .edl, data: Data(text.utf8))
        XCTAssertEqual(doc.model.project.allClips.count, 1)
        let report = try XCTUnwrap(doc.model.pendingImportReport)
        XCTAssertEqual(report.title, "EDLを読み込みました")
        XCTAssertFalse(report.lines.isEmpty)
    }

    func testOpeningExoConvertsAndQueuesReport() throws {
        let text = """
        [exedit]
        width=640
        height=360
        rate=30
        scale=1
        length=30
        audio_rate=44100
        audio_ch=2
        [0]
        start=1
        end=30
        layer=1
        overlay=1
        camera=0
        [0.0]
        _name=画像ファイル
        file=C:\\素材\\bg.png
        [0.1]
        _name=標準描画
        X=0
        Y=0
        Z=0
        拡大率=100
        透明度=0
        回転=0
        blend=0
        """
        let data = try XCTUnwrap(text.data(using: .shiftJIS))
        let doc = try ProjectDocument(contentType: .exo, data: data)
        XCTAssertEqual(doc.model.project.allClips.count, 1)
        let report = try XCTUnwrap(doc.model.pendingImportReport)
        XCTAssertEqual(report.title, "AviUtl プロジェクトを読み込みました")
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
