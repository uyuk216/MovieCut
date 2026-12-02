import XCTest
import MovieCutCore
@testable import MovieCut

/// 第7波 配線: ミキサーのバス・センド・仕上げ設定(色管理・HDR)のモデル操作(Undo・「未設定は書かない」)。
@MainActor
final class Wave7WiringAppTests: XCTestCase {
    func model() -> ProjectModel {
        let m = ProjectModel(project: Project.new())
        m.notices = OneTimeNotices()
        return m
    }

    func testBusRoutingAndRemovalCleansReferences() throws {
        let m = model()
        let id = try XCTUnwrap(m.addMixerBus())
        XCTAssertEqual(m.project.mixerBuses.count, 1)
        XCTAssertTrue(m.setTrackOutputBus(0, id))
        XCTAssertTrue(m.addBusSend(0, to: id))
        XCTAssertFalse(m.addBusSend(0, to: id), "同じバスへのセンドは 1 本まで")
        XCTAssertFalse(m.addBusSend(0, to: "ghost"), "未知のバスへはセンドを作らない")
        XCTAssertTrue(m.removeMixerBus(id))
        XCTAssertNil(m.project.tracks[0].outputBusId, "消したバスを出力先に残さない")
        XCTAssertTrue(m.project.tracks[0].busSends.isEmpty)
        XCTAssertTrue(MixerRouting.problems(in: m.project).isEmpty)
        m.effectiveUndoManager.undo()   // バス削除を戻すと、バスと参照が戻る
        XCTAssertEqual(m.project.mixerBuses.count, 1)
        XCTAssertEqual(m.project.tracks[0].outputBusId, id)
    }

    func testBusGainPanDefaultsAreNotWritten() throws {
        let m = model()
        let id = try XCTUnwrap(m.addMixerBus())
        m.liveBusGain(id, 0.5)
        XCTAssertEqual(m.project.mixerBuses[0].gain, 0.5)
        m.liveBusGain(id, 1)
        XCTAssertNil(m.project.mixerBuses[0].gain, "標準(1.0)は書かない")
        m.liveBusPan(id, 0)
        XCTAssertNil(m.project.mixerBuses[0].pan)
    }

    func testColorAndHdrSettingsDoNotAppearUntilChanged() throws {
        let m = model()
        let before = try JSONEncoder().encode(m.project)
        XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("colorSettings"))
        XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("hdrOutput"))
        XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("mixerBuses"))
        XCTAssertFalse(m.setDefaultInputColorSpace(.rec709), "既定のままなら何もしない")
        XCTAssertTrue(m.setDefaultInputColorSpace(.sLog3))
        XCTAssertEqual(m.project.colorSettings.defaultInput, .sLog3)
        XCTAssertTrue(m.setDefaultInputColorSpace(.rec709))
        XCTAssertTrue(m.project.colorSettings.isDefault, "Rec.709 へ戻せば書かない状態に戻る")
        XCTAssertTrue(m.setHdrTransfer(.pq))
        XCTAssertTrue(m.setHdrTransfer(.sdr))
        XCTAssertTrue(m.project.hdrOutput.isDefault)
        let after = try JSONEncoder().encode(m.project)
        XCTAssertFalse(String(decoding: after, as: UTF8.self).contains("colorSettings"))
        XCTAssertFalse(String(decoding: after, as: UTF8.self).contains("hdrOutput"))
    }

    func testReplaceAndThreePointFromSourceEditing() async throws {
        let m = model()
        // 長さを引数で渡すので、素材ファイルは実在しなくてよい
        let src = URL(fileURLWithPath: "/tmp/w7-\(UUID().uuidString).wav")
        var c = Clip(); c.type = .audio; c.src = "/tmp/none-old.wav"; c.start = 1; c.duration = 2; c.srcDuration = 10
        m.project.tracks[0].clips = [c]
        m.currentTime = 1.5
        let ok = await m.replaceUnderPlayhead(path: src.path, sourceIn: 1.5, sourceDuration: 4)
        XCTAssertTrue(ok)
        let placed = try XCTUnwrap(m.project.tracks[0].clips.first)
        XCTAssertEqual(placed.src, src.path)
        XCTAssertEqual(placed.start, 1, accuracy: 1e-9)       // 範囲は元のクリップのまま
        XCTAssertEqual(placed.duration, 2, accuracy: 1e-9)
        XCTAssertEqual(placed.offset, 1, accuracy: 1e-9)       // 素材 1.5 秒が、タイムライン 1.5 秒に来る
        // 3 点編集: イン・アウトが無ければ置かない
        let none = await m.placeSourceThreePoint(path: src.path, sourceIn: 0, sourceDuration: 4)
        XCTAssertFalse(none)
        m.project.rangeIn = 5; m.project.rangeOut = 7
        let three = await m.placeSourceThreePoint(path: src.path, sourceIn: 1, sourceDuration: 4)
        XCTAssertTrue(three)
        XCTAssertTrue(m.project.tracks[0].clips.contains { $0.start == 5 && abs($0.duration - 2) < 1e-9 && $0.offset == 1 })
    }
}
