import XCTest
@testable import MovieCutCore

/// マルチカムクリップの「使っていないアングル」の素材(`multicam.angles[].clip.src`)が、
/// 欠落検出・再リンク・パッケージ化・未使用判定・プロキシ収集から漏れないこと。速度・音声アングルの素材量の判定も。
final class MulticamHiddenAngleTests: XCTestCase {
    /// 2 アングル(カメラ1 = /m/a.mp4、カメラ2 = /m/b.mp4)のマルチカムクリップ。素材はどちらも 10 秒。
    private func mc(id: String = "mc", active: Int = 0, audio: Int = 0, sync: Double = 0.5,
                    offset: Double = 0, duration: Double = 3, srcDuration: Double = 10) -> Clip {
        func cam(_ src: String) -> Clip {
            var c = Clip(); c.id = src; c.type = .video; c.src = src; c.duration = duration; c.srcDuration = srcDuration
            return c
        }
        let angles = [MulticamAngle(name: "カメラ1", clip: cam("/m/a.mp4"), syncOffset: 0),
                      MulticamAngle(name: "カメラ2", clip: cam("/m/b.mp4"), syncOffset: sync)]
        var c = Clip(); c.id = id; c.type = .video; c.start = 0; c.duration = duration; c.offset = offset; c.srcDuration = srcDuration
        c.src = angles[active].clip.src
        c.multicam = MulticamClipInfo(angles: angles, activeAngle: active, audioAngle: audio)
        return c
    }
    private func project(_ c: Clip) -> Project {
        var p = Project(); p.tracks = [Track(name: "L1")]; p.tracks[0].clips = [c]
        return p
    }

    // MARK: 共通の列挙

    func testAllSourcesListsActiveThenHiddenAnglesWithoutDuplicates() {
        XCTAssertEqual(Multicam.allSources(of: mc(active: 1)), ["/m/b.mp4", "/m/a.mp4"])
        var plain = Clip(); plain.type = .video; plain.src = "/m/x.mp4"
        XCTAssertEqual(Multicam.allSources(of: plain), ["/m/x.mp4"])
    }

    // MARK: 欠落検出・再リンク(指摘2)

    func testFindReportsMissingHiddenAngle() {
        let p = project(mc(active: 0))
        let found = MissingMedia.find(in: p, exists: { $0 != "/m/b.mp4" })
        XCTAssertEqual(found.map(\.path), ["/m/b.mp4"], "使っていないアングルの欠落も出る")
        XCTAssertEqual(found.first?.clipId, "mc")
        XCTAssertEqual(MissingMedia.find(in: p, exists: { _ in false }).map(\.path), ["/m/a.mp4", "/m/b.mp4"], "有効アングルとの二重計上なし")
    }

    func testRelinkCountsHiddenAngles() {
        let p = project(mc(active: 0))
        let cand = ["b.mp4": [MissingMedia.Candidate(path: "/n/b.mp4")], "a.mp4": [MissingMedia.Candidate(path: "/n/a.mp4")]]
        let ex: (String) -> Bool = { $0.hasPrefix("/n/") }
        let r = MissingMedia.relink(p, candidates: cand, exists: ex)
        XCTAssertEqual(r.relinked, 2, "有効アングル 1 + 使っていないアングル 1")
        XCTAssertEqual(r.stillMissing, 0)
        XCTAssertEqual(r.project.tracks[0].clips[0].src, "/n/a.mp4")
        XCTAssertEqual(r.project.tracks[0].clips[0].multicam?.angles.map { $0.clip.src }, ["/n/a.mp4", "/n/b.mp4"])
        // 使っていないアングルだけ見つからない
        let r2 = MissingMedia.relink(p, candidates: ["a.mp4": cand["a.mp4"]!], exists: ex)
        XCTAssertEqual(r2.relinked, 1)
        XCTAssertEqual(r2.stillMissing, 1)
    }

    // MARK: パッケージ化(指摘3)

    func testPackageCopiesAndRewritesHiddenAngles() {
        let plan = MediaPackage.plan(project(mc(active: 0)), exists: { _ in true })
        XCTAssertEqual(Set(plan.copies.map(\.from)), ["/m/a.mp4", "/m/b.mp4"])
        let out = plan.project.tracks[0].clips[0]
        XCTAssertEqual(out.src, "media/a.mp4")
        XCTAssertEqual(out.multicam?.angles.map { $0.clip.src }, ["media/a.mp4", "media/b.mp4"])
        XCTAssertEqual(plan.copies.count, 2)
    }

    func testPackageSkipsMissingHiddenAngleAndKeepsItsPath() {
        let plan = MediaPackage.plan(project(mc(active: 0)), exists: { $0 != "/m/b.mp4" })
        XCTAssertEqual(plan.skipped, ["/m/b.mp4"])
        XCTAssertEqual(plan.project.tracks[0].clips[0].multicam?.angles.map { $0.clip.src }, ["media/a.mp4", "/m/b.mp4"])
    }

    // MARK: 未使用メディア(指摘4)

    func testHiddenAngleIsNotUnused() {
        var p = project(mc(active: 0))
        p.mediaPool = ["/m/a.mp4", "/m/b.mp4", "/m/orphan.mp4"]
        XCTAssertEqual(UnusedMedia.find(in: p).map(\.path), ["/m/orphan.mp4"])
        UnusedMedia.removeAll(from: &p)
        XCTAssertEqual(p.mediaPool, ["/m/a.mp4", "/m/b.mp4"], "アングル素材は未使用整理で消えない")
    }

    func testAdoptRemovedDoesNotRegisterHiddenAngleAsRemoved() {
        let old = project(mc(active: 0))
        var new = old
        new.tracks[0].clips = []
        UnusedMedia.adoptRemoved(from: old, into: &new)
        XCTAssertEqual(Set(new.mediaPool), ["/m/a.mp4", "/m/b.mp4"], "クリップごと消えたら、アングル素材も未使用として覚える")
        // 有効アングルを切り替えても(クリップは残る)、どれも使用中のまま
        var swapped = old
        swapped.tracks[0].clips[0] = Multicam.switchedClip(old.tracks[0].clips[0], to: 1).clip
        var after = swapped
        UnusedMedia.adoptRemoved(from: old, into: &after)
        XCTAssertTrue(after.mediaPool.isEmpty)
    }

    // MARK: プロキシ収集

    func testProxySourcesIncludeHiddenAngles() {
        XCTAssertEqual(ProxySources.videoPaths(in: project(mc(active: 0))), ["/m/a.mp4", "/m/b.mp4"])
    }

    // MARK: 素材量の判定(指摘5)

    func testSwitchAccountsForSpeedBeforeJudgingFootage() {
        // 速度 2 倍: 長さ 3 秒で素材を 6 秒使う。offset 3 → カメラ2は 3.5〜9.5(10 秒素材に収まる)
        var c = mc(active: 0, offset: 3, duration: 3)
        c.speed = 2; c.duration = 3
        XCTAssertEqual(Multicam.switchedClip(c, to: 1).outcome, .switched)
        // offset 4 → カメラ2は 4.5〜10.5 で足りない(duration だけ見ると 4.5+3=7.5 で通ってしまう)
        c.offset = 4
        XCTAssertEqual(Multicam.switchedClip(c, to: 1).outcome, .noFootage)
        // 逆再生でも使う範囲は同じ [offset, offset + 素材量]
        c.reverse = true
        XCTAssertEqual(Multicam.switchedClip(c, to: 1).outcome, .noFootage)
    }

    func testSpeedSlowerThanOneNeedsLessFootage() {
        // 速度 0.5: 長さ 3 秒で素材は 1.5 秒しか使わない。offset 8 → カメラ2は 8.5〜10 で足りる(duration だと 11.5 で断られる)
        var c = mc(active: 0, offset: 8, duration: 3)
        c.speed = 0.5
        XCTAssertEqual(Multicam.switchedClip(c, to: 1).outcome, .switched)
    }

    // MARK: 音声アングルの素材が足りない区間(指摘6)

    func testAudioResolvedUsesAudioAngleWhenFootageExists() {
        let c = mc(active: 0, audio: 1, sync: 0.5, offset: 1)
        let x = Multicam.audioResolved(c)
        XCTAssertEqual(x?.src, "/m/b.mp4")
        XCTAssertEqual(x?.offset ?? -1, 1.5, accuracy: 1e-9)
    }

    func testAudioResolvedIsSilentInsteadOfShiftingWhenAudioFootageStartsLater() {
        // 音声アングルは基準より 0.5 秒前から始まる(sync = -0.5)。offset 0.2 → 素材時刻 -0.3 は存在しない。
        // 0 に丸めると全体が 0.3 秒ずれて鳴るので、音は出さない(nil)。
        let c = mc(active: 0, audio: 1, sync: -0.5, offset: 0.2)
        XCTAssertNil(Multicam.audioResolved(c), "足りない区間があるなら、ずらして鳴らさない")
        // ちょうど足りるなら解決できる
        XCTAssertEqual(Multicam.audioResolved(mc(active: 0, audio: 1, sync: -0.5, offset: 0.5))?.offset ?? -1, 0, accuracy: 1e-9)
        // 音声アングル = 有効アングルなら従来どおり c のまま
        XCTAssertEqual(Multicam.audioResolved(mc(active: 1, audio: 1, sync: -0.5, offset: 0.2))?.offset, 0.2)
    }

    func testAudibleClipsDropsUnresolvableAudioAngle() {
        let p = project(mc(active: 0, audio: 1, sync: -0.5, offset: 0.2))
        XCTAssertTrue(CompoundEditing.audibleClips(in: p).isEmpty)
        let ok = project(mc(active: 0, audio: 1, sync: 0.5, offset: 0.2))
        XCTAssertEqual(CompoundEditing.audibleClips(in: ok).first?.src, "/m/b.mp4")
    }
}
