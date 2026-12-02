import XCTest
@testable import MovieCutCore

/// 全体精査 A9-B1 の回帰テスト（Core）：
/// グループ方式マルチカム（project.multicams）の角度パスが、欠落検出・再リンク・
/// パッケージ化・未使用判定・プロキシ収集の4経路に追従すること。
/// 作成：2026-12-02 09:0x（統括。拡張 wire セッション走行中の間に読み取りのみで準備。作業クローンへは未配置）。
final class FullAuditArea9FixTests: XCTestCase {
    private func video(_ id: String, start: Double, dur: Double, offset: Double = 0, src: Double = 60) -> Clip {
        var c = Clip(); c.id = id; c.type = .video; c.src = "/x/\(id).mov"; c.start = start; c.duration = dur
        c.offset = offset; c.srcDuration = src
        return c
    }

    private func project3() -> Project {
        var p = Project.new()
        p.tracks[0].clips = [video("cam1", start: 0, dur: 20)]
        p.tracks[1].clips = [video("cam2", start: 0, dur: 20, offset: 1)]
        p.tracks[2].clips = [video("cam3", start: 2, dur: 20)]
        return p
    }

    /// 3角度のグループを作ったプロジェクト。角度の clip.src はタイムライン上の元クリップと同じパス。
    private func grouped() throws -> (Project, String) {
        guard case .created(let q, let gid) = Multicam.makeGroup(in: project3(), ids: ["cam1", "cam2", "cam3"], localLags: ["cam2": 0.5, "cam3": -0.25]) else {
            throw XCTSkip("グループが作れない")
        }
        return (q, gid)
    }

    private func removeTimelineClip(_ id: String, from p: inout Project) {
        for ti in p.tracks.indices {
            p.tracks[ti].clips.removeAll { $0.id == id }
        }
    }

    /// 1. グループ角度の src を存在しないパスにすると MissingMedia.find がそのパスを検出する。
    func testFindDetectsMissingGroupAngle() throws {
        var (p, gid) = try grouped()
        p.multicams[0].angles[1].clip.src = "/missing/angle2.mov"
        let found = MissingMedia.find(in: p, exists: { $0 != "/missing/angle2.mov" })
        let hits = found.filter { $0.path == "/missing/angle2.mov" }
        XCTAssertEqual(hits.count, 1, "角度の欠けが 1 件検出されること")
        XCTAssertEqual(hits.first?.clipId, gid, "clipId はグループ id")
        XCTAssertEqual(hits.first?.trackName, p.multicams[0].name, "trackName はグループ名")
    }

    /// 2. MissingMedia.relink でグループ角度の src が新しいパスへ書き換わる（グループ内で同じパスは 1 件として数える）。
    func testRelinkRewritesGroupAngle() throws {
        var (p, _) = try grouped()
        p.multicams[0].angles[1].clip.src = "/old/angle2.mov"
        let candidates = ["angle2.mov": [MissingMedia.Candidate(path: "/new/angle2.mov")]]
        let (q, relinked, still) = MissingMedia.relink(p, candidates: candidates, exists: { $0 != "/old/angle2.mov" })
        XCTAssertEqual(q.multicams[0].angles[1].clip.src, "/new/angle2.mov", "角度の src が差し替わること")
        XCTAssertEqual(relinked, 1, "グループ内の欠けは 1 件として数えること")
        XCTAssertEqual(still, 0)
        // タイムライン上の元クリップは触らない（角度だけが古いパスだったため）。
        XCTAssertEqual(q.tracks[1].clips.first { $0.id == "cam2" }?.src, "/x/cam2.mov")
    }

    /// 3. MediaPackage.plan でグループ角度の素材がコピー対象に入り、プロジェクト内のパスが相対パスへ書き換わる。
    func testPackageIncludesGroupAngle() throws {
        var (p, _) = try grouped()
        p.multicams[0].angles[1].clip.src = "/y/angle2.mov"
        let plan = MediaPackage.plan(p, exists: { _ in true }, size: { _ in 100 })
        XCTAssertTrue(plan.copies.contains { $0.from == "/y/angle2.mov" && $0.to == "media/angle2.mov" }, "角度の素材が同梱されること")
        XCTAssertEqual(plan.project.multicams[0].angles[1].clip.src, "media/angle2.mov", "角度のパスが相対パスへ書き換わること")
    }

    /// 4. 角度の元クリップをタイムラインから消しても、UnusedMedia.usedPaths にその素材が残る（＝未使用にならない）。
    func testUsedPathsKeepsGroupAngleAfterRemovingTimelineClip() throws {
        var (p, _) = try grouped()
        p.mediaPool = ["/x/cam2.mov"]
        removeTimelineClip("cam2", from: &p)
        XCTAssertTrue(UnusedMedia.usedPaths(in: p).contains("/x/cam2.mov"), "グループ角度が残っている素材は使用中")
        XCTAssertFalse(UnusedMedia.find(in: p).map(\.path).contains("/x/cam2.mov"), "未使用の一覧に出ないこと")
    }

    /// 5. ProxySources.collect にグループ角度の映像素材が含まれる（タイムライン上の元クリップを消しても残る）。
    func testProxyCollectIncludesGroupAngle() throws {
        var (p, _) = try grouped()
        removeTimelineClip("cam2", from: &p)
        let found = ProxySources.collect(in: p)
        let hit = found.first { $0.path == "/x/cam2.mov" }
        XCTAssertNotNil(hit, "グループ角度の素材が収集されること")
        XCTAssertEqual(hit?.contexts, [.topLevel])
    }
}
