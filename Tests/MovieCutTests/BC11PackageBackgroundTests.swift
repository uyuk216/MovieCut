import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-04: パッケージ作成の計画づくりとコピーを、メインスレッドの外で実行できる形にする。
private final class FlagBox: @unchecked Sendable {
    private let lock = NSLock(); private var v: [Bool] = []
    func add(_ b: Bool) { lock.lock(); v.append(b); lock.unlock() }
    var values: [Bool] { lock.lock(); defer { lock.unlock() }; return v }
}

final class BC11PackageBackgroundTests: XCTestCase {
    func testBuildPackageCopiesMediaOffMainThread() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("bc11-04-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let src = tmp.appendingPathComponent("a.mp4")
        try Data("x".utf8).write(to: src)
        var p = Project.new()
        var c = Clip(); c.id = "v"; c.type = .video; c.src = src.path; c.start = 0; c.duration = 5
        p.tracks[0].clips = [c]
        let dest = tmp.appendingPathComponent("out パッケージ")
        // 本番の入口(saveAsPackage が使う buildPackageInBackground)経由で、buildPackage 自身が走ったスレッドを記録する
        let flags = FlagBox()
        ProjectModel.packageThreadProbe = { flags.add($0) }
        defer { ProjectModel.packageThreadProbe = nil }
        let plan = try await ProjectModel.buildPackageInBackground(p, folder: dest, name: "out", projectDir: nil, legacyProxyDirectory: URL(fileURLWithPath: "/tmp/none")).get()
        XCTAssertEqual(flags.values.count, 1)
        XCTAssertFalse(flags.values.contains(true), "buildPackage がメインスレッドで走っている")
        XCTAssertEqual(plan.copies.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("media/a.mp4").path))
    }

    func testBuildPackageThrowsWhenFolderCannotBeCreated() async {
        let p = Project.new()
        let bad = URL(fileURLWithPath: "/dev/null/x")
        let threw = await Task.detached { (try? ProjectModel.buildPackage(p, folder: bad, name: "n", projectDir: nil, legacyProxyDirectory: URL(fileURLWithPath: "/tmp/none"))) == nil }.value
        XCTAssertTrue(threw)
    }
}
