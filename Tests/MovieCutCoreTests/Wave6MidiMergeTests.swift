import XCTest
@testable import MovieCutCore

/// 第6波: MIDI のチャンネル状態(プログラム・バンク)は tick で併合して解決する。
/// (従来はトラックを順に読みながら即決していたため、別トラックに置かれた
/// 音色変更が、先に読んだトラックのノートへ効かなかった)
final class Wave6MidiMergeTests: XCTestCase {

    private func vlq(_ v: Int) -> [UInt8] {
        if v == 0 { return [0] }
        var out: [UInt8] = []
        var x = v
        while x > 0 { out.insert(UInt8(x & 0x7f), at: 0); x >>= 7 }
        for i in 0..<(out.count - 1) { out[i] |= 0x80 }
        return out
    }

    private func track(_ events: [UInt8]) -> [UInt8] {
        var out = Array("MTrk".utf8)
        let len = events.count
        out += [UInt8((len >> 24) & 0xff), UInt8((len >> 16) & 0xff), UInt8((len >> 8) & 0xff), UInt8(len & 0xff)]
        out += events
        return out
    }

    private func smf(tracks: [[UInt8]]) -> Data {
        var out = Array("MThd".utf8)
        out += [0, 0, 0, 6, 0, 1, UInt8(tracks.count >> 8), UInt8(tracks.count & 0xff), 0x01, 0xe0] // format 1, 480 tpq
        for t in tracks { out += track(t) }
        return Data(out)
    }

    func testProgramChangeOnAnotherTrackAppliesByTick() throws {
        // トラック0: tick 480〜960 のノートだけ(音色変更なし)。
        var t0: [UInt8] = []
        t0 += vlq(480) + [0x90, 60, 100]
        t0 += vlq(480) + [0x80, 60, 0]
        t0 += vlq(0) + [0xff, 0x2f, 0]
        // トラック1: tick 0 でバンク MSB=3 → プログラム 42。
        var t1: [UInt8] = []
        t1 += vlq(0) + [0xb0, 0, 3]
        t1 += vlq(0) + [0xc0, 42]
        t1 += vlq(0) + [0xff, 0x2f, 0]

        let parsed = try MidiParser.parse(smf(tracks: [t0, t1]))
        XCTAssertEqual(parsed.notes.count, 1)
        let note = try XCTUnwrap(parsed.notes.first)
        XCTAssertEqual(note.startTick, 480)
        XCTAssertEqual(note.program, 42, "別トラックの音色変更が tick 順で効く")
        XCTAssertEqual(note.bank, 3 << 7, "バンクセレクトも効く")
        XCTAssertEqual(parsed.programChanges.count, 1)
        XCTAssertEqual(parsed.programChanges[0].program, 42)
        XCTAssertEqual(parsed.programChanges[0].bank, 3 << 7)
    }

    func testLaterChangeDoesNotAffectEarlierNote() throws {
        // トラック0: tick 0〜480 のノート。トラック1: tick 960 でプログラム 7。
        var t0: [UInt8] = []
        t0 += vlq(0) + [0x90, 62, 90]
        t0 += vlq(480) + [0x80, 62, 0]
        t0 += vlq(0) + [0xff, 0x2f, 0]
        var t1: [UInt8] = []
        t1 += vlq(960) + [0xc0, 7]
        t1 += vlq(0) + [0xff, 0x2f, 0]

        let parsed = try MidiParser.parse(smf(tracks: [t0, t1]))
        let note = try XCTUnwrap(parsed.notes.first)
        XCTAssertEqual(note.program, 0, "ノートより後の変更は効かない")
    }

    func testSameTrackChangeStillApplies() throws {
        // 同じトラック内で、ノートの前にプログラム 10。
        var t0: [UInt8] = []
        t0 += vlq(0) + [0xc0, 10]
        t0 += vlq(0) + [0x90, 65, 80]
        t0 += vlq(240) + [0x80, 65, 0]
        t0 += vlq(0) + [0xff, 0x2f, 0]

        let parsed = try MidiParser.parse(smf(tracks: [t0]))
        let note = try XCTUnwrap(parsed.notes.first)
        XCTAssertEqual(note.program, 10)
    }

    /// 精査で追加: 同じ tick の音色変更は、先に読んだ別トラックのノートにも効く(tick 0 の初期設定)。
    func testSameTickChangeOnLaterTrackApplies() throws {
        var t0: [UInt8] = []
        t0 += vlq(0) + [0x90, 60, 100]
        t0 += vlq(480) + [0x80, 60, 0]
        t0 += vlq(0) + [0xff, 0x2f, 0]
        var t1: [UInt8] = []
        t1 += vlq(0) + [0xc0, 33]
        t1 += vlq(0) + [0xff, 0x2f, 0]
        let parsed = try MidiParser.parse(smf(tracks: [t0, t1]))
        XCTAssertEqual(try XCTUnwrap(parsed.notes.first).program, 33)
    }

    /// ドラム(ch10 = 9)はバンク指定が無ければ 128。
    func testDrumChannelDefaultsToBank128() throws {
        var t0: [UInt8] = []
        t0 += vlq(0) + [0x99, 36, 100]
        t0 += vlq(240) + [0x89, 36, 0]
        t0 += vlq(0) + [0xff, 0x2f, 0]
        let parsed = try MidiParser.parse(smf(tracks: [t0]))
        XCTAssertEqual(try XCTUnwrap(parsed.notes.first).bank, 128)
    }
}
