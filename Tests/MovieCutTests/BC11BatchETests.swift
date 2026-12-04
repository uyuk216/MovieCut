import XCTest
import AppKit
import MovieCutCore
@testable import MovieCut

/// BC11 バッチE の回帰テスト。
@MainActor
final class BC11BatchETests: XCTestCase {
    // MARK: BC11-31 / 41: 「最近使った…」には実際に反映された値だけを残す

    private func withCleanRecents(_ body: () -> Void) {
        let res = RecentCustoms.resolutions(), fps = RecentCustoms.frameRates()
        let savedRes = res.defaults.object(forKey: res.key), savedFps = fps.defaults.object(forKey: fps.key)
        defer {
            if let savedRes { res.defaults.set(savedRes, forKey: res.key) } else { res.clear() }
            if let savedFps { fps.defaults.set(savedFps, forKey: fps.key) } else { fps.clear() }
        }
        res.clear(); fps.clear()
        body()
    }

    func testBC11_31_SettingsDoNotRememberRejectedSize() {
        withCleanRecents {
            let m = ProjectModel(project: .new())
            let original = VideoSettingsDraft(m.project)
            var d = original
            d.width = 8192; d.height = 8192   // 面積が HEVC の上限を超えるので反映されない
            m.applySettings(d, original: original)
            XCTAssertEqual(m.project.width, original.width, "反映されない")
            XCTAssertTrue(RecentCustoms.resolutions().items.isEmpty, "反映されなかった大きさは履歴に残さない")
        }
    }

    func testBC11_31_SettingsRememberAppliedSizeOnly() {
        withCleanRecents {
            let m = ProjectModel(project: .new())
            let original = VideoSettingsDraft(m.project)
            var d = original
            d.width = 1234; d.height = 777
            m.applySettings(d, original: original)
            XCTAssertEqual(RecentCustoms.resolutions().items, ["1234x777"])
            // 何も変えない適用は記録を増やさない
            RecentCustoms.resolutions().clear()
            let again = VideoSettingsDraft(m.project)
            m.applySettings(again, original: again)
            XCTAssertTrue(RecentCustoms.resolutions().items.isEmpty)
        }
    }

    func testBC11_41_InvalidCustomFpsIsNotRemembered() {
        withCleanRecents {
            let m = ProjectModel(project: .new())
            m.applyCustomFps(500)
            XCTAssertTrue(RecentCustoms.frameRates().items.isEmpty, "検証で弾かれた値は履歴に残さない")
            XCTAssertNotNil(m.errorMessage)
            m.applyCustomFps(29.97)
            XCTAssertEqual(RecentCustoms.frameRates().rates.count, 1)
        }
    }

    // MARK: BC11-37: 待つ秒数に数字でない文字 → 既存の値を保つ

    func testBC11_37_NonNumericTimeoutKeepsCurrent() {
        let r = AISettings.timeoutRange
        XCTAssertEqual(TimeoutFieldValue.resolve("abc", current: 45, range: r), 45)
        XCTAssertEqual(TimeoutFieldValue.resolve("", current: 300, range: r), 300)
        XCTAssertEqual(TimeoutFieldValue.resolve(" 60 ", current: 45, range: r), 60)
        XCTAssertEqual(TimeoutFieldValue.resolve("99999", current: 45, range: r), r.upperBound, "範囲外は従来どおり範囲内へ")
        XCTAssertEqual(TimeoutFieldValue.resolve("1", current: 45, range: r), r.lowerBound)
    }

    // MARK: BC11-40: PSD と通常素材の同時ドロップで PSD 分の id が落ちない

    private func be16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xff), UInt8(v & 0xff)] }
    private func be32(_ v: Int) -> [UInt8] { let u = UInt32(truncatingIfNeeded: v); return (0..<4).map { UInt8((u >> UInt32(24 - 8 * $0)) & 0xff) } }
    /// レイヤーなし(統合画像だけ)の小さな PSD。
    private func tinyPSD(width: Int, height: Int) -> Data {
        var d: [UInt8] = Array("8BPS".utf8) + be16(1) + [UInt8](repeating: 0, count: 6) + be16(4) + be32(height) + be32(width) + be16(8) + be16(3)
        d += be32(0) + be32(0) + be32(0) + be16(0)
        for _ in 0..<4 { d += [UInt8](repeating: 255, count: width * height) }
        return Data(d)
    }

    func testBC11_40_DropWithPSDAndPlainFileReturnsBothIds() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bc11-40-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let psd = dir.appendingPathComponent("a.psd")
        try tinyPSD(width: 8, height: 8).write(to: psd)
        let m = ProjectModel(project: .new())
        m.psdModeOverride = { _, _ in .flattened }
        m.psdCacheRootOverride = dir.appendingPathComponent("cache")
        let ids = await m.dropMedia(urls: [psd, URL(fileURLWithPath: "/nonexistent/still.png")], dropTime: 1, rowIndex: nil)
        XCTAssertEqual(ids.count, 2, "PSD 分と通常素材分の両方が返る")
        XCTAssertEqual(Set(ids).count, 2)
        XCTAssertTrue(ids.allSatisfy { id in m.project.allClips.contains { $0.id == id } })
    }
}
