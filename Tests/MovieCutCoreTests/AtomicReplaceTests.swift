import XCTest
@testable import MovieCutCore

/// 項目4(B03): 上書き書き出しで、置けなかったときに既存の書き出し結果を失わない。
final class AtomicReplaceTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("atomic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testPlaceReplacesExistingAndConsumesPart() throws {
        let url = dir.appendingPathComponent("out.mp4"), part = dir.appendingPathComponent("p.part")
        try Data("old".utf8).write(to: url); try Data("new".utf8).write(to: part)
        try AtomicReplace.place(part, at: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
    }

    func testPlaceMovesWhenNoExisting() throws {
        let url = dir.appendingPathComponent("out.mp4"), part = dir.appendingPathComponent("p.part")
        try Data("new".utf8).write(to: part)
        try AtomicReplace.place(part, at: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "new")
    }

    func testFailureKeepsExistingFile() throws {
        let url = dir.appendingPathComponent("out.mp4")
        try Data("old".utf8).write(to: url)
        let missingPart = dir.appendingPathComponent("nope.part")   // 置くものが無い = 失敗する
        XCTAssertThrowsError(try AtomicReplace.place(missingPart, at: url))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "old", "失敗しても既存の書き出しは残る")
    }
}
