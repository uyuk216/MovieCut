import XCTest
import SwiftUI
import AppKit
import MovieCutCore
@testable import MovieCut

/// 装飾文字 第2弾: 文字ごとの装飾スパンと中点ストレッチの編集(1 操作 = 1 Undo、何も変わらない編集は Undo に載せない)。
@MainActor
final class CharDecorAppTests: XCTestCase {
    private func makeModel(text: String = "あいうえお") -> ProjectModel {
        var p = Project.new()
        var t = Clip(); t.id = "t"; t.type = .text; t.start = 0; t.duration = 4; t.text = text; t.fontSize = 80
        var i = Clip(); i.id = "i"; i.type = .image; i.start = 5; i.duration = 2; i.src = "/tmp/none.png"
        p.tracks[0].clips = [t, i]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    func testAddSpanIsOneUndoStepAndKeepsTextOrder() {
        let m = makeModel(); let u = m.effectiveUndoManager
        XCTAssertTrue(m.addCharDecor(base: "うえ", clipId: "t"))
        XCTAssertTrue(m.addCharDecor(base: "あ", clipId: "t"))
        XCTAssertEqual(m.clip("t")?.charDecor.map(\.base), ["あ", "うえ"], "本文の並びどおりに差し込まれる")
        XCTAssertEqual(u.undoActionName, "文字ごとの装飾を追加")
        u.undo()
        XCTAssertEqual(m.clip("t")?.charDecor.map(\.base), ["うえ"])
        u.undo()
        XCTAssertEqual(m.clip("t")?.charDecor.isEmpty, true)
        XCTAssertFalse(m.addCharDecor(base: "", clipId: "t"), "空の対象は足せない")
        XCTAssertFalse(m.addCharDecor(base: "あ", clipId: "i"), "文字クリップ以外には付けない")
    }

    func testEditAndDeleteAreUndoableAndNoOpsRegisterNothing() {
        let m = makeModel(); let u = m.effectiveUndoManager
        m.addCharDecor(base: "あ", clipId: "t")
        XCTAssertTrue(m.editCharDecor({ $0[0].rotation = 30 }, name: "文字ごとの回転の変更", clipId: "t"))
        XCTAssertEqual(m.clip("t")?.charDecor.first?.rotation, 30)
        XCTAssertFalse(m.editCharDecor({ $0[0].rotation = 30 }, name: "文字ごとの回転の変更", clipId: "t"), "同じ値は何もしない")
        XCTAssertFalse(m.editCharDecor({ $0[0].scale = 1 }, name: "文字ごとの拡大の変更", clipId: "t"), "既定値は未設定のままで変わらない")
        XCTAssertTrue(m.editCharDecor({ $0.remove(at: 0) }, name: "文字ごとの装飾の削除", clipId: "t"))
        var steps = 0
        while u.canUndo { u.undo(); steps += 1 }
        XCTAssertEqual(steps, 3, "追加・回転・削除の 3 回だけ")
        XCTAssertEqual(m.clip("t")?.charDecor.isEmpty, true)
    }

    func testSliderDragIsOneUndoStep() {
        let m = makeModel(); let u = m.effectiveUndoManager
        m.addCharDecor(base: "あ", clipId: "t")
        m.beginGesture()
        for v in stride(from: 5.0, through: 45.0, by: 10) { m.liveCharDecor({ $0[0].rotation = v }, name: "文字ごとの回転の変更", clipId: "t") }
        m.commitGesture("文字ごとの回転の変更")
        XCTAssertEqual(m.clip("t")?.charDecor.first?.rotation, 45)
        u.undo()
        XCTAssertNil(m.clip("t")?.charDecor.first?.rotation, "ドラッグ全体が 1 回で戻る")
        XCTAssertEqual(m.clip("t")?.charDecor.count, 1, "追加は残る")
    }

    func testColorPickerEditsCoalesceIntoOneUndoStep() {
        let m = makeModel(); let u = m.effectiveUndoManager
        m.addCharDecor(base: "あ", clipId: "t")
        m.coalescedCharDecor({ $0[0].color = "#112233" }, name: "文字ごとの色の変更", clipId: "t")
        m.coalescedCharDecor({ $0[0].color = "#445566" }, name: "文字ごとの色の変更", clipId: "t")
        m.flushCoalesced()
        XCTAssertEqual(m.clip("t")?.charDecor.first?.color, "#445566")
        u.undo()
        XCTAssertEqual(m.clip("t")?.charDecor.first?.color, "#ffd400", "色の連続変更は 1 回で、追加時の色へ戻る")
    }

    func testStretchEditsAreOneUndoStepEach() {
        let m = makeModel(); let u = m.effectiveUndoManager
        XCTAssertTrue(m.setTextStyle({ $0.stretch = TextStyle.Stretch() }, name: "中点ストレッチの変更", clipId: "t"))
        XCTAssertEqual(m.clip("t")?.textStyle?.stretch?.strength, TextStyle.Stretch.defaultStrength)
        XCTAssertTrue(m.setTextStyle({ $0.stretch?.anchorY = 0 }, name: "中点ストレッチの変更", clipId: "t"))
        XCTAssertFalse(m.setTextStyle({ $0.stretch?.anchorY = 0 }, name: "中点ストレッチの変更", clipId: "t"))
        m.setTextStyle({ $0.stretch?.strength = 9 }, name: "中点ストレッチの変更", clipId: "t")
        XCTAssertEqual(m.clip("t")?.textStyle?.stretch?.strength, 1, "範囲に収まる")
        XCTAssertTrue(m.setTextStyle({ $0.stretch = nil }, name: "中点ストレッチの変更", clipId: "t"))
        XCTAssertNil(m.clip("t")?.textStyle, "ほかに装飾が無ければ項目ごと消える")
        var steps = 0
        while u.canUndo { u.undo(); steps += 1 }
        XCTAssertEqual(steps, 4)
    }

    func testLockedModelRejectsEdits() {
        let m = makeModel()
        m.addCharDecor(base: "あ", clipId: "t")
        m.busyMessage = "処理中"
        XCTAssertFalse(m.addCharDecor(base: "い", clipId: "t"))
        XCTAssertFalse(m.editCharDecor({ $0[0].scale = 2 }, name: "x", clipId: "t"))
        XCTAssertEqual(m.clip("t")?.charDecor.count, 1)
    }

    func testInspectorBuildsWithSpansAndStretch() throws {
        let m = makeModel(text: "あいうえお")
        m.selectedClipId = "t"
        m.addCharDecor(base: "あ", clipId: "t")
        m.addCharDecor(base: "ん", clipId: "t") // 本文に無い: 警告が出る
        m.editCharDecor({ $0[0].rotation = 20 }, name: "x", clipId: "t")
        m.setTextStyle({ $0.stretch = TextStyle.Stretch(anchorX: 0.2, anchorY: 0.8, strength: -0.4) }, name: "x", clipId: "t")
        TextStyleInspector.expandAll = true
        defer { TextStyleInspector.expandAll = false }
        let host = NSHostingView(rootView: InspectorView(model: m, speakers: SpeakerCatalog()).frame(width: 300, height: 2600).preferredColorScheme(.dark))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 2600)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        XCTAssertGreaterThan(rep.pixelsWide, 0)
        // 状態の確認(UI が読む診断)
        let c = try XCTUnwrap(m.clip("t"))
        XCTAssertEqual(CharDecor.diagnose(c.charDecor, in: c.text ?? ""), [.applied(start: 0, count: 1), .notFound])
    }
}
