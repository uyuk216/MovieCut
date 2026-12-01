import XCTest
@testable import MovieCutCore

/// 第6波: スクリプトからの編集操作(JSON 命令列 → ClipEditing)。
final class Wave6ScriptEditingTests: XCTestCase {
    private func project() -> (Project, String) {
        var p = Project()
        var t = Track(name: "L1")
        var c = Clip(); c.type = .video; c.src = "/media/a.mp4"; c.start = 0; c.duration = 10
        t.clips = [c]
        p.tracks = [t]
        return (p, c.id)
    }

    func testSplitDeleteMoveViaJSON() throws {
        let (p, id) = project()
        let json = """
        [{"op":"split","clipId":"\(id)","at":4}]
        """
        let commands = try ScriptEditing.decodeCommands(from: Data(json.utf8))
        let split = try ScriptEditing.applyAll(commands, to: p)
        XCTAssertEqual(split.tracks[0].clips.count, 2)
        XCTAssertEqual(split.tracks[0].clips[0].duration, 4, accuracy: 0.001)
        let rightId = split.tracks[0].clips[1].id

        let moved = try ScriptEditing.applyAll([ScriptEditing.Command(op: "move", clipId: rightId, delta: 2)], to: split)
        XCTAssertEqual(moved.tracks[0].clips[1].start, 6, accuracy: 0.001, "右の断片が 2 秒後ろへ")
        XCTAssertEqual(moved.tracks[0].clips[1].duration, 6, accuracy: 0.001)

        let deleted = try ScriptEditing.applyAll([ScriptEditing.Command(op: "delete", clipId: id)], to: moved)
        XCTAssertEqual(deleted.tracks[0].clips.count, 1)
    }

    func testAddMedia() throws {
        let (p, _) = project()
        let out = try ScriptEditing.apply(
            ScriptEditing.Command(op: "addMedia", at: 20, path: "/media/b.mp3", duration: 5), to: p)
        XCTAssertTrue(out.allClips.contains { $0.src == "/media/b.mp3" && $0.type == .audio })
    }

    func testFailuresHaveReasons() {
        let (p, id) = project()
        XCTAssertThrowsError(try ScriptEditing.apply(ScriptEditing.Command(op: "bogus"), to: p)) {
            XCTAssertTrue(($0 as? ScriptEditing.Failure)?.description.contains("bogus") == true)
        }
        XCTAssertThrowsError(try ScriptEditing.apply(ScriptEditing.Command(op: "delete", clipId: "無い"), to: p)) {
            XCTAssertTrue(($0 as? ScriptEditing.Failure)?.description.contains("見つかりません") == true)
        }
        XCTAssertThrowsError(try ScriptEditing.apply(ScriptEditing.Command(op: "split", clipId: id), to: p)) {
            XCTAssertTrue(($0 as? ScriptEditing.Failure)?.description.contains("at") == true)
        }
        XCTAssertThrowsError(try ScriptEditing.apply(ScriptEditing.Command(op: "split", clipId: id, at: 99), to: p)) {
            XCTAssertTrue(($0 as? ScriptEditing.Failure)?.description.contains("適用できません") == true)
        }
    }
}
