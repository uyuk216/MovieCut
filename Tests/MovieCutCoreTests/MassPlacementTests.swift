import XCTest
@testable import MovieCutCore

/// T3 短い素材の量産配置: 等間隔配置(PitchLayout の計画→適用に載る)と、複数素材の一括配置(複製・固定長・ランダム順)。
final class MassPlacementTests: XCTestCase {
    private func clip(_ id: String, start: Double, dur: Double, src: Double = 5, type: ClipType = .audio) -> Clip {
        var c = Clip(); c.id = id; c.type = type; c.src = "\(id).wav"; c.start = start; c.duration = dur; c.srcDuration = src; c.offset = 0; c.volume = 1
        return c
    }
    private func project(_ clips: [Clip], markers: [Double] = []) -> Project {
        var p = Project.new()
        p.fps = 30
        p.tracks[0].clips = clips
        p.markers = markers.map { Marker(time: $0, name: "ビート") }
        return p
    }
    private func starts(_ p: Project, track: Int = 0) -> [Double] { p.tracks[track].clips.map(\.start).sorted() }

    // MARK: 等間隔

    func testIntervalSecondsPlacesAtEqualSteps() {
        let c = clip("a", start: 1, dur: 0.25)
        let p = project([c])
        let plan = MassPlacement.intervalPlan(clip: c, in: p, value: 0.5, unit: .seconds, count: 5)
        XCTAssertEqual(plan.steps.map(\.start), [1, 1.5, 2, 2.5, 3])
        XCTAssertTrue(plan.steps.allSatisfy { $0.duration == 0.25 && $0.pitch == 0 })
        let r = PitchLayout.apply(in: p, clipId: "a", steps: plan.steps)!
        XCTAssertEqual(starts(r.project), [1, 1.5, 2, 2.5, 3])
        XCTAssertEqual(r.newIds.count, 4)
        XCTAssertFalse(r.movedToOtherLayer)
    }

    func testIntervalFramesUsesProjectFps() {
        let c = clip("a", start: 0, dur: 0.1)
        let p = project([c])   // 30fps
        let plan = MassPlacement.intervalPlan(clip: c, in: p, value: 15, unit: .frames, count: 3)
        XCTAssertEqual(plan.steps.map(\.start), [0, 0.5, 1])
        XCTAssertEqual(MassPlacement.intervalSeconds(3, unit: .frames, fps: 30), 0.1)
    }

    func testIntervalShorterThanClipShortensWithoutOverlap() {
        let c = clip("a", start: 0, dur: 1)
        let plan = MassPlacement.intervalPlan(clip: c, in: project([c]), value: 0.4, unit: .seconds, count: 3)
        XCTAssertEqual(plan.steps.map(\.duration), [0.4, 0.4, 1], "最後だけ元の長さ。前は次の頭まで")
        XCTAssertTrue(PitchLayout.stepsDisjoint(plan.steps))
    }

    func testIntervalOnMarkersLandsOnMarkerTimes() {
        let c = clip("a", start: 1, dur: 0.2)
        let p = project([c], markers: [0.5, 1, 1.5, 2, 2.5, 3, 3.5])
        let every1 = MassPlacement.intervalPlan(clip: c, in: p, value: 1, unit: .markers, count: 4)
        XCTAssertEqual(every1.steps.map(\.start), [1, 1.5, 2, 2.5], "クリップの位置より前のマーカーは使わない")
        let every2 = MassPlacement.intervalPlan(clip: c, in: p, value: 2, unit: .markers, count: 10)
        XCTAssertEqual(every2.steps.map(\.start), [1, 2, 3], "2 個おき。マーカーが尽きたらそこまで")
    }

    func testIntervalPitchStepAndRangeTruncation() {
        let c = clip("a", start: 0, dur: 0.1)
        let p = project([c])
        let plan = MassPlacement.intervalPlan(clip: c, in: p, value: 0.2, unit: .seconds, count: 6, pitchStep: 12)
        XCTAssertEqual(plan.steps.map(\.pitch), [0, 12, 24])
        XCTAssertEqual(plan.truncated, 3, "±24 半音を超える後ろは作らない")
    }

    func testIntervalInvalidInputsGiveEmptyPlan() {
        let c = clip("a", start: 0, dur: 1)
        let p = project([c])
        for v in [0.0, -1, .nan, .infinity, 0.001] {
            XCTAssertTrue(MassPlacement.intervalPlan(clip: c, in: p, value: v, unit: .seconds, count: 4).steps.isEmpty, "\(v)")
        }
        XCTAssertTrue(MassPlacement.intervalPlan(clip: c, in: p, value: 0.5, unit: .seconds, count: 0).steps.isEmpty)
        XCTAssertTrue(MassPlacement.intervalPlan(clip: c, in: p, value: 0, unit: .markers, count: 3).steps.isEmpty)
    }

    func testIntervalCountIsCappedAtMax() {
        let c = clip("a", start: 0, dur: 0.01)
        let plan = MassPlacement.intervalPlan(clip: c, in: project([c]), value: 0.05, unit: .seconds, count: 100_000)
        XCTAssertEqual(plan.steps.count, MassPlacement.maxCount)
        XCTAssertEqual(MassPlacement.maxCount, PitchLayout.maxCount, "音階・ビートと同じ上限")
    }

    func testIntervalBlockedLayerMovesCopiesToFreeLayer() {
        let c = clip("a", start: 0, dur: 0.5)
        var p = project([c, clip("b", start: 1, dur: 0.5)])
        p.tracks[0].clips.sort { $0.start < $1.start }
        let plan = MassPlacement.intervalPlan(clip: c, in: p, value: 1, unit: .seconds, count: 3)
        let r = PitchLayout.apply(in: p, clipId: "a", steps: plan.steps)!
        XCTAssertTrue(r.movedToOtherLayer, "元のレイヤーに別のクリップがあるので、元は動かさず別レイヤーへ")
        XCTAssertEqual(r.project.tracks[0].clips.count, 2)
        XCTAssertEqual(starts(r.project, track: 1), [0, 1, 2])
    }

    // MARK: 複数素材

    func testSequenceFollowsSelectionOrderBackToBack() {
        let p = project([clip("b", start: 5, dur: 0.5), clip("a", start: 0, dur: 1), clip("c", start: 9, dur: 2)])
        let o = MassPlacement.SequenceOptions(count: 3)
        let r = MassPlacement.sequence(in: p, clipIds: ["a", "b", "c"], start: 20, options: o)!
        XCTAssertEqual(r.newIds.count, 3)
        let copies = r.newIds.map { id in r.project.allClips.first { $0.id == id }! }
        XCTAssertEqual(copies.map(\.src), ["a.wav", "b.wav", "c.wav"], "時間順(a→b→c)")
        XCTAssertEqual(copies.map(\.start), [20, 21, 21.5])
        XCTAssertEqual(copies.map(\.duration), [1, 0.5, 2], "長さは素材のまま")
        XCTAssertEqual(r.project.allClips.count, 6)
        XCTAssertEqual(Set(r.project.allClips.map(\.id)).count, 6, "id は重ならない")
        for id in ["a", "b", "c"] { XCTAssertEqual(p.allClips.first { $0.id == id }, r.project.allClips.first { $0.id == id }, "元は動かさない") }
    }

    func testSequenceTrimsToFixedLengthAndEqualSteps() {
        let p = project([clip("a", start: 0, dur: 2, src: 2), clip("b", start: 3, dur: 0.1, src: 0.1)])
        let o = MassPlacement.SequenceOptions(count: 4, length: 0.5, step: 1)
        let r = MassPlacement.sequence(in: p, clipIds: ["a", "b"], start: 10, options: o)!
        let copies = r.newIds.map { id in r.project.allClips.first { $0.id == id }! }
        XCTAssertEqual(copies.map(\.start), [10, 11, 12, 13], "頭から頭まで 1 秒")
        XCTAssertEqual(copies.map(\.src), ["a.wav", "b.wav", "a.wav", "b.wav"], "素材より個数が多ければ繰り返す")
        XCTAssertEqual(copies.map(\.duration), [0.5, 0.1, 0.5, 0.1], "長い素材は 0.5 秒にトリム。短い素材は素材の長さを超えて伸ばさない")
    }

    func testSequenceStepShorterThanLengthDoesNotOverlap() {
        let p = project([clip("a", start: 0, dur: 2, src: 9)])
        let o = MassPlacement.SequenceOptions(count: 3, length: 1, step: 0.4)
        let r = MassPlacement.sequence(in: p, clipIds: ["a"], start: 5, options: o)!
        let copies = r.newIds.map { id in r.project.allClips.first { $0.id == id }! }
        XCTAssertEqual(copies.map(\.duration), [0.4, 0.4, 0.4])
        XCTAssertEqual(r.movedToOtherLayer, 0)
    }

    func testRandomOrderIsDeterministicPerSeedAndUsesEveryMaterialPerCycle() {
        let clips = (0..<6).map { clip("m\($0)", start: Double($0) * 2, dur: 1) }
        let p = project(clips)
        let ids = Set(clips.map(\.id))
        func run(_ seed: UInt64, count: Int = 6) -> [String] {
            let r = MassPlacement.sequence(in: p, clipIds: ids, start: 100, options: .init(order: .random(seed: seed), count: count))!
            return r.newIds.map { id in r.project.allClips.first { $0.id == id }!.src! }
        }
        XCTAssertEqual(run(7), run(7), "同じ種なら同じ並び")
        XCTAssertEqual(Set(run(7)), Set(clips.map(\.src!)), "1 周で全素材を 1 回ずつ")
        let orders = Set((1...10).map { run(UInt64($0)).joined() })
        XCTAssertGreaterThan(orders.count, 1, "種を変えれば並びが変わる")
        let twoCycles = run(3, count: 12)
        XCTAssertEqual(Set(twoCycles.prefix(6)).count, 6)
        XCTAssertEqual(Set(twoCycles.suffix(6)).count, 6)
    }

    func testSequenceCountCappedAndOptionsValidated() {
        let p = project([clip("a", start: 0, dur: 0.1)])
        let r = MassPlacement.sequence(in: p, clipIds: ["a"], start: 1, options: .init(count: 10_000))!
        XCTAssertEqual(r.newIds.count, MassPlacement.maxCount)
        XCTAssertNil(MassPlacement.sequence(in: p, clipIds: ["a"], start: 1, options: .init(count: 0)))
        XCTAssertNil(MassPlacement.sequence(in: p, clipIds: ["a"], start: 1, options: .init(count: 3, step: 0)))
        XCTAssertNil(MassPlacement.sequence(in: p, clipIds: [], start: 1, options: .init(count: 3)))
        XCTAssertNil(MassPlacement.sequence(in: p, clipIds: ["a"], start: .nan, options: .init(count: 3)))
    }

    func testSequenceSkipsLockedMaterialsAndFallsBackToFreeLayer() {
        var p = project([clip("a", start: 0, dur: 1)])
        p.tracks[1].clips = [clip("l", start: 0, dur: 1)]
        p.tracks[1].locked = true
        XCTAssertEqual(MassPlacement.materials(in: p, clipIds: ["a", "l"]).map(\.id), ["a"], "ロックされたレイヤーの素材は使わない")
        // 元のレイヤーの置き先が塞がっていれば別のレイヤーへ
        p.tracks[0].clips.append(clip("x", start: 10, dur: 5))
        let r = MassPlacement.sequence(in: p, clipIds: ["a"], start: 10, options: .init(count: 2))!
        XCTAssertEqual(r.movedToOtherLayer, 2)
        XCTAssertEqual(r.project.tracks[0].clips.count, 2, "元のレイヤーは増えない")
    }

    // MARK: Opus 指摘の回帰

    /// 指摘1: 複製は元のクリップのグループに入れない(元をクリックして複製全員が選ばれるのを防ぐ)。
    func testSequenceCopiesDoNotJoinSourceGroup() {
        var a = clip("a", start: 0, dur: 1); a.group = "g1"
        var b = clip("b", start: 3, dur: 1); b.group = "g1"
        let p = project([a, b])
        let r = MassPlacement.sequence(in: p, clipIds: ["a", "b"], start: 20, options: .init(count: 4))!
        for id in r.newIds { XCTAssertNil(r.project.allClips.first { $0.id == id }!.group, "複製はグループなし") }
        XCTAssertEqual(r.project.allClips.first { $0.id == "a" }!.group, "g1", "元のグループは変えない")
    }

    func testIntervalCopiesDoNotJoinSourceGroup() {
        var c = clip("a", start: 0, dur: 0.25); c.group = "g1"
        let p = project([c])
        let plan = MassPlacement.intervalPlan(clip: c, in: p, value: 0.5, unit: .seconds, count: 4)
        let r = PitchLayout.apply(in: p, clipId: "a", steps: plan.steps)!
        for id in r.newIds { XCTAssertNil(r.project.allClips.first { $0.id == id }!.group) }
        XCTAssertEqual(r.project.allClips.first { $0.id == "a" }!.group, "g1")
    }

    /// 指摘2: ボイスは量産配置の素材にしない(ボイスのレイヤーは塞がり扱いで 1 個ごとにレイヤーが増えるため)。
    func testMaterialsExcludeVoiceClips() {
        let p = project([clip("a", start: 0, dur: 1), clip("v", start: 5, dur: 1, type: .voice)])
        XCTAssertEqual(MassPlacement.materials(in: p, clipIds: ["a", "v"]).map(\.id), ["a"])
        XCTAssertTrue(MassPlacement.materials(in: p, clipIds: ["v"]).isEmpty, "ボイスだけなら対象なし(メニュー無効)")
        XCTAssertNil(MassPlacement.sequence(in: p, clipIds: ["v"], start: 0, options: .init(count: 8)))
    }

    /// 指摘3: 元のレイヤーが塞がっていて逃がすとき、元のクリップを 1 つ目とし、合計が N 個(元 + 複製 N−1)。
    func testIntervalBlockedLayerKeepsOriginalAsFirstAndTotalsN() {
        let c = clip("a", start: 0, dur: 0.5)
        var p = project([c, clip("b", start: 1, dur: 0.5)])
        p.tracks[0].clips.sort { $0.start < $1.start }
        let plan = MassPlacement.intervalPlan(clip: c, in: p, value: 1, unit: .seconds, count: 3)
        let r = MassPlacement.applyInterval(in: p, clipId: "a", plan: plan)!
        XCTAssertTrue(r.movedToOtherLayer)
        XCTAssertEqual(r.newIds.count, 2, "複製は N−1 個")
        XCTAssertEqual(starts(r.project, track: 1), [0, 1, 2], "元のクリップごと逃がし先に移り 1 つ目になる")
        XCTAssertEqual(r.project.tracks[1].clips.first { $0.start == 0 }?.id, "a")
        XCTAssertFalse(r.project.tracks[0].clips.contains { $0.id == "a" })
        XCTAssertEqual(r.project.allClips.filter { $0.src == "a.wav" }.count, 3, "合計 N 個")
        XCTAssertEqual(r.project.allClips.filter { $0.src == "a.wav" && $0.start == 0 }.count, 1, "0 秒は二重にならない")
    }

    /// N1: マーカーおき＋塞がったレイヤー。元は最初のマーカーの位置・長さで逃がし先に置かれ、元のレイヤーには残らない。
    func testIntervalMarkersBlockedLayerMovesOriginalToFirstMarker() {
        let c = clip("a", start: 0.9, dur: 0.4)
        var p = project([c, clip("b", start: 1.2, dur: 1)], markers: [1, 2, 3])
        p.tracks[0].clips.sort { $0.start < $1.start }
        let plan = MassPlacement.intervalPlan(clip: c, in: p, value: 1, unit: .markers, count: 3)
        XCTAssertEqual(plan.steps.map(\.start), [1, 2, 3])
        let r = MassPlacement.applyInterval(in: p, clipId: "a", plan: plan)!
        XCTAssertTrue(r.movedToOtherLayer)
        XCTAssertFalse(r.project.tracks[0].clips.contains { $0.id == "a" }, "元は元のレイヤーに残らない")
        XCTAssertEqual(r.project.tracks[0].clips.count, 1)
        let moved = r.project.tracks[1].clips.first { $0.id == "a" }
        XCTAssertEqual(moved?.start, 1, "元が 1 つ目 = 最初のマーカー")
        XCTAssertEqual(moved?.duration, 0.4)
        XCTAssertEqual(starts(r.project, track: 1), [1, 2, 3], "2 つ目以降も拍どおり")
        XCTAssertEqual(r.newIds.count, 2)
    }

    /// N1: 秒おき＋元が間隔より長い＋塞がったレイヤー。元は計画どおり短くなり、2 つ目と重ならない。
    func testIntervalBlockedLayerShortensLongOriginalToStep() {
        let c = clip("a", start: 0, dur: 2)
        var p = project([c, clip("b", start: 1.2, dur: 1)])
        p.tracks[0].clips.sort { $0.start < $1.start }
        let plan = MassPlacement.intervalPlan(clip: c, in: p, value: 0.5, unit: .seconds, count: 4)
        let r = MassPlacement.applyInterval(in: p, clipId: "a", plan: plan)!
        XCTAssertTrue(r.movedToOtherLayer)
        let line = r.project.tracks[1].clips.sorted { $0.start < $1.start }
        XCTAssertEqual(line.map(\.start), [0, 0.5, 1, 1.5])
        XCTAssertEqual(line.first?.id, "a")
        XCTAssertEqual(line.first?.duration, 0.5, "間隔より長いぶんは短くなる")
        for i in line.indices.dropFirst() { XCTAssertLessThanOrEqual(line[i - 1].start + line[i - 1].duration, line[i].start + 1e-9, "重ならない") }
    }

    /// A2: 計画が 1 つだけ＋塞がったレイヤー。複製は 0 個で、元のクリップだけが計画の位置で逃がし先へ移る。
    func testIntervalSingleStepBlockedLayerMovesOnlyOriginal() {
        let c = clip("a", start: 0.2, dur: 0.5)
        var p = project([c, clip("b", start: 0.5, dur: 1)])
        p.tracks[0].clips.sort { $0.start < $1.start }
        let plan = MassPlacement.intervalPlan(clip: c, in: p, value: 1, unit: .seconds, count: 1)
        XCTAssertEqual(plan.steps.count, 1)
        let r = MassPlacement.applyInterval(in: p, clipId: "a", plan: plan)!
        XCTAssertTrue(r.movedToOtherLayer)
        XCTAssertTrue(r.newIds.isEmpty, "複製は 0 個")
        XCTAssertFalse(r.project.tracks[0].clips.contains { $0.id == "a" }, "元のレイヤーに残らない")
        XCTAssertEqual(r.project.tracks[1].clips.first { $0.id == "a" }?.start, plan.steps[0].start, "計画の位置")
        XCTAssertEqual(r.project.allClips.filter { $0.src == "a.wav" }.count, 1, "合計 1 個")
    }

    func testIntervalInPlaceStillUsesOriginalAsFirst() {
        let c = clip("a", start: 0, dur: 0.25)
        let p = project([c])
        let plan = MassPlacement.intervalPlan(clip: c, in: p, value: 0.5, unit: .seconds, count: 4)
        let r = MassPlacement.applyInterval(in: p, clipId: "a", plan: plan)!
        XCTAssertFalse(r.movedToOtherLayer)
        XCTAssertEqual(starts(r.project), [0, 0.5, 1, 1.5])
    }

    /// 指摘5: 音程の範囲で途中が切れても、実際に作った最後のクリップは元の長さ。
    func testBeatPlanLastCreatedClipKeepsOriginalLengthWhenTruncated() {
        let c = clip("a", start: 0, dur: 0.5)
        let plan = MassPlacement.intervalPlan(clip: c, in: project([c]), value: 0.1, unit: .seconds, count: 4, pitchStep: 12)
        XCTAssertEqual(plan.steps.map(\.pitch), [0, 12, 24])
        XCTAssertEqual(plan.truncated, 1)
        XCTAssertEqual(plan.steps.map(\.duration), [0.1, 0.1, 0.5], "最後は元の長さ")
    }
}
