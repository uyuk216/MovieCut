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

    private func tempMedia(_ name: String) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wave6-script-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url.path
    }

    func testAddMedia() throws {
        let (p, _) = project()
        let b = try tempMedia("b.mp3")
        let out = try ScriptEditing.apply(
            ScriptEditing.Command(op: "addMedia", at: 20, path: b, duration: 5), to: p)
        XCTAssertTrue(out.allClips.contains { $0.src == b && $0.type == .audio })
    }

    /// 精査で追加: 無いファイルは拒否する。
    func testAddMediaRejectsMissingFile() {
        let (p, _) = project()
        XCTAssertThrowsError(try ScriptEditing.apply(
            ScriptEditing.Command(op: "addMedia", at: 20, path: "/無い/b.mp3", duration: 5), to: p)) {
            XCTAssertTrue(($0 as? ScriptEditing.Failure)?.description.contains("ありません") == true)
        }
    }

    /// 精査で追加: 第5波の挿入編集を命令から使える(後ろのクリップが押し出される)。
    func testInsertViaJSON() throws {
        let (p, id) = project()
        let v = try tempMedia("v.mp4")
        let json = """
        [{"op":"insert","path":"\(v)","duration":30,"track":0,"at":4,"sourceIn":2,"length":3}]
        """
        let out = try ScriptEditing.applyAll(try ScriptEditing.decodeCommands(from: Data(json.utf8)), to: p)
        let inserted = try XCTUnwrap(out.allClips.first { $0.src == v })
        XCTAssertEqual(inserted.start, 4, accuracy: 0.001)
        XCTAssertEqual(inserted.duration, 3, accuracy: 0.001)
        XCTAssertEqual(inserted.offset, 2, accuracy: 0.001)
        XCTAssertEqual(out.allClips.filter { $0.src == "/media/a.mp4" }.map(\.duration).reduce(0, +), 10, accuracy: 0.001, "元のクリップは分かれて押し出されるだけ")
        XCTAssertFalse(out.allClips.contains { $0.id == id && $0.start > 0 }, "左の断片は元の位置")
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

    /// 精査で追加: ファイルへの一括編集(CLI / AppleScript 共通)。失敗したら保存しない。
    func testEditFileSavesOnlyOnSuccess() throws {
        let (p, id) = project()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wave6-editfile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.mcpjc")
        try p.save(to: file)
        let before = try Data(contentsOf: file)
        let bad = #"[{"op":"split","clipId":"\#(id)","at":4},{"op":"bogus"}]"#
        XCTAssertThrowsError(try ScriptEditing.editFile(projectPath: file.path, commandsJSON: Data(bad.utf8)))
        XCTAssertEqual(try Data(contentsOf: file), before, "途中で失敗したら元のファイルは変わらない")
        let good = #"[{"op":"split","clipId":"\#(id)","at":4}]"#
        XCTAssertEqual(try ScriptEditing.editFile(projectPath: file.path, commandsJSON: Data(good.utf8)), 1)
        XCTAssertEqual(try Project.load(from: file).tracks[0].clips.count, 2)
    }
}
