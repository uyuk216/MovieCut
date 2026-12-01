import XCTest
@testable import MovieCutCore

/// 第6波 N-9: パッケージ保存はアトミックに(失敗しても既存・保存先が壊れない)。
final class Wave6PackageAtomicTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wave6-pkg-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func makeSource(_ name: String, _ content: String) throws -> String {
        let url = tmp.appendingPathComponent(name)
        try Data(content.utf8).write(to: url)
        return url.path
    }

    private func project(withSrc src: String) -> Project {
        var p = Project()
        var t = Track(name: "L1")
        var c = Clip(); c.type = .video; c.src = src; c.start = 0; c.duration = 2
        t.clips = [c]
        p.tracks = [t]
        return p
    }

    private func siblings(of folder: URL) -> [String] {
        let parent = folder.deletingLastPathComponent()
        return (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
    }

    func testFailedWriteLeavesExistingPackageUntouched() throws {
        let src = try makeSource("a.mp4", "AAAA")
        let folder = tmp.appendingPathComponent("作品パッケージ")
        // まず正常なパッケージを置く。
        let plan1 = MediaPackage.plan(project(withSrc: src))
        _ = try MediaPackage.write(plan1, to: folder, projectName: "作品")
        let projectFile = folder.appendingPathComponent("作品.mcpjc")
        let before = try Data(contentsOf: projectFile)

        // 次に、コピー元が消えた計画で書き直す(計画は存在するものとして立てる)。
        let plan2 = MediaPackage.plan(project(withSrc: src), exists: { _ in true })
        try FileManager.default.removeItem(atPath: src)
        XCTAssertThrowsError(try MediaPackage.write(plan2, to: folder, projectName: "作品"))

        // 既存のパッケージはそのまま残り、一時フォルダの残骸も無い。
        XCTAssertEqual(try Data(contentsOf: projectFile), before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("media/a.mp4").path))
        XCTAssertEqual(siblings(of: folder).filter { $0.contains(".tmp-") || $0.contains(".old-") }, [])
    }

    func testWriteReplacesExistingPackage() throws {
        let srcA = try makeSource("a.mp4", "AAAA")
        let srcB = try makeSource("b.mp4", "BBBBBB")
        let folder = tmp.appendingPathComponent("パッケージ")
        _ = try MediaPackage.write(MediaPackage.plan(project(withSrc: srcA)), to: folder, projectName: "作品")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("media/a.mp4").path))

        let file = try MediaPackage.write(MediaPackage.plan(project(withSrc: srcB)), to: folder, projectName: "作品")
        XCTAssertEqual(file, folder.appendingPathComponent("作品.mcpjc"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("media/b.mp4").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("media/a.mp4").path),
                       "入れ替え後は前の素材が残らない")
        XCTAssertEqual(siblings(of: folder).filter { $0.contains(".tmp-") || $0.contains(".old-") }, [])
        // プロジェクトが読み戻せて、参照が新しい素材を指す。
        let back = try Project.load(from: file)
        XCTAssertEqual(back.tracks[0].clips[0].src, "media/b.mp4")
    }

    func testFailedWriteToNewFolderLeavesNothing() throws {
        let src = try makeSource("a.mp4", "AAAA")
        let folder = tmp.appendingPathComponent("新規パッケージ")
        let plan = MediaPackage.plan(project(withSrc: src), exists: { _ in true })
        try FileManager.default.removeItem(atPath: src)
        XCTAssertThrowsError(try MediaPackage.write(plan, to: folder, projectName: "作品"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(siblings(of: folder).filter { $0.contains(".tmp-") || $0.contains(".old-") }, [])
    }

    /// 精査で追加: パッケージでない既存フォルダ(関係ないファイル入り)は入れ替えない。
    func testRefusesToReplaceNonPackageFolder() throws {
        let folder = tmp.appendingPathComponent("書類")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let keep = folder.appendingPathComponent("大事.txt")
        try Data("keep".utf8).write(to: keep)
        let src = try makeSource("a.wav", "A")
        XCTAssertThrowsError(try MediaPackage.write(MediaPackage.plan(project(withSrc: src)), to: folder, projectName: "作品")) { e in
            XCTAssertEqual(e as? MediaPackageError, .notAPackage(path: folder.path))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path), "関係ないファイルは残る")
    }
}
