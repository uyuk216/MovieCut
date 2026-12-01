import XCTest
import MovieCutCore
@testable import MovieCut

/// 第3波: BPM でテンポを合わせる(項目4)のモデル操作。
@MainActor
final class Wave3AppTests: XCTestCase {
    private func makeModel() -> ProjectModel {
        var p = Project.new()
        var c = Clip(); c.id = "v"; c.type = .video; c.src = "/tmp/clip-sample.mp4"; c.srcDuration = 60; c.start = 0; c.duration = 8
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    func testTempoMatchSetsSpeedAsOneUndoStepAndKeepsFormat() throws {
        let m = makeModel()
        m.selectedClipId = "v"
        let r = m.applyTempoMatch(sourceBpm: 120, targetBpm: 150, clipId: "v")
        XCTAssertEqual(r?.ratio ?? 0, 1.25, accuracy: 1e-12)
        XCTAssertEqual(m.clip("v")?.speed ?? 0, 1.25, accuracy: 1e-12)
        XCTAssertEqual(m.clip("v")!.duration, 6.4, accuracy: 1e-9)
        XCTAssertEqual(m.effectiveUndoManager.undoActionName, "速度の変更")
        // 保存形式は従来どおり(speed だけ。BPM は書かない)
        let json = String(decoding: try JSONEncoder().encode(m.clip("v")!), as: UTF8.self)
        XCTAssertTrue(json.contains("\"speed\""))
        XCTAssertFalse(json.lowercased().contains("bpm"))
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.clip("v")!.effectiveSpeed, 1, accuracy: 1e-12)
    }

    func testTempoMatchClampsAndTellsTheUser() {
        let m = makeModel()
        let r = m.applyTempoMatch(sourceBpm: 60, targetBpm: 300, clipId: "v")   // 5 倍 → 4 倍
        XCTAssertEqual(r?.clamped, true)
        XCTAssertEqual(m.clip("v")?.speed, 4)
        XCTAssertTrue(m.statusText.contains("丸め"), m.statusText)
        XCTAssertTrue(m.statusText.contains("×4"), m.statusText)
    }

    func testTempoMatchIgnoresInvalidAndNoChange() {
        let m = makeModel()
        XCTAssertNil(m.applyTempoMatch(sourceBpm: nil, targetBpm: 120, clipId: "v"))
        XCTAssertNil(m.applyTempoMatch(sourceBpm: 120, targetBpm: 120, clipId: "v"))   // 倍率 1 = 変化なし
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }
}
