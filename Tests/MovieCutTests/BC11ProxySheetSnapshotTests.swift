import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-08: プロキシ管理シートの描画用の写し。ファイル属性読みは作るときだけで、読む側では走らない。
@MainActor
final class BC11ProxySheetSnapshotTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("bc11-proxy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    private func makeModel(sources: [String]) -> ProjectModel {
        var p = Project.new()
        p.tracks[0].clips = sources.enumerated().map { i, src in
            var c = Clip(); c.id = "v\(i)"; c.type = .video; c.src = src; c.start = Double(i) * 2; c.duration = 2
            return c
        }
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.proxyDirectory = scratch.appendingPathComponent("proxies", isDirectory: true)
        return m
    }

    func testSnapshotReadsFileSizeOncePerGeneratedProxyAndNotOnRead() throws {
        let srcA = scratch.appendingPathComponent("a.mov"), srcB = scratch.appendingPathComponent("b.mov")
        try Data(repeating: 1, count: 10).write(to: srcA)
        try Data(repeating: 2, count: 10).write(to: srcB)
        let m = makeModel(sources: [srcA.path, srcB.path])
        // 素材 A にだけ、アプリ側の生成済みプロキシを置く
        try FileManager.default.createDirectory(at: m.proxyDirectory, withIntermediateDirectories: true)
        let proxyURL = try XCTUnwrap(ProxyStore.proxyURL(for: srcA, directory: m.proxyDirectory))
        try Data(repeating: 9, count: 2048).write(to: proxyURL)

        var sizeCalls = 0
        let snap = ProxySheetSnapshot.make(model: m, fileSize: { _ in sizeCalls += 1; return 2048 })
        XCTAssertEqual(snap.items.count, 2)
        XCTAssertEqual(sizeCalls, 1, "生成済みの 1 件だけサイズを読む")
        XCTAssertEqual(snap.generatedCount, 1)
        XCTAssertEqual(snap.legacyCount, 1, "アプリ側のプロキシ")
        XCTAssertTrue(snap.rows[srcA.path]?.statusLabel.contains("生成済み") ?? false)
        XCTAssertEqual(snap.rows[srcB.path]?.statusLabel, "未作成")
        // body が読む側(行の参照)では、何度読んでもファイル I/O は走らない
        for _ in 0..<50 { _ = snap.rows[srcA.path]?.statusLabel; _ = snap.rows[srcB.path]?.statusLabel }
        XCTAssertEqual(sizeCalls, 1)
    }

    func testSnapshotReflectsDeletionWhenRemade() throws {
        let src = scratch.appendingPathComponent("a.mov")
        try Data(repeating: 1, count: 10).write(to: src)
        let m = makeModel(sources: [src.path])
        try FileManager.default.createDirectory(at: m.proxyDirectory, withIntermediateDirectories: true)
        let proxyURL = try XCTUnwrap(ProxyStore.proxyURL(for: src, directory: m.proxyDirectory))
        try Data(repeating: 9, count: 100).write(to: proxyURL)
        XCTAssertEqual(ProxySheetSnapshot.make(model: m).generatedCount, 1)
        XCTAssertTrue(m.deleteGeneratedProxy(source: src.path))
        // 操作の直後に作り直した写しには、削除が反映される
        let after = ProxySheetSnapshot.make(model: m)
        XCTAssertEqual(after.generatedCount, 0)
        XCTAssertEqual(after.rows[src.path]?.statusLabel, "未作成")
    }
}
