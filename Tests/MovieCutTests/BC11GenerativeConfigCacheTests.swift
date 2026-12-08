import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-02/03/11/12: メニュー・画面の再評価で走っていたファイル確認・キーチェーン読みを、キャッシュに置き換えた回帰テスト。
@MainActor
final class BC11GenerativeConfigCacheTests: XCTestCase {
    private func imageClip(_ id: String, src: String) -> Clip {
        var c = Clip(); c.id = id; c.type = .image; c.src = src; c.start = 0; c.duration = 2
        return c
    }

    private func makeModel(srcs: [String]) -> ProjectModel {
        var p = Project.new()
        p.tracks[0].clips = srcs.enumerated().map { imageClip("i\($0.offset)", src: $0.element) }
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    // MARK: BC11-12

    func testGenerativeConfigIsReadOnceUntilInvalidated() {
        let cache = GenerativeConfigCache()
        var loads = 0
        var configured = false
        cache.loadImage = { loads += 1; return configured }
        cache.loadVideo = { loads += 1; return false }
        cache.loadAudio = { loads += 1; return false }
        for _ in 0..<30 { XCTAssertFalse(cache.image); XCTAssertFalse(cache.video); XCTAssertFalse(cache.audio) }
        XCTAssertEqual(loads, 3, "3 種を 1 回ずつだけ読む")
        configured = true
        XCTAssertFalse(cache.image, "保存されるまでは古いまま(キーチェーンを読み直さない)")
        cache.invalidate()
        XCTAssertTrue(cache.image)
        XCTAssertEqual(loads, 6)
    }

    /// `save()` が投げる通知を経由して、写しが破棄される(invalidate() を直接呼ばない経路)。画像・動画・音声の 3 種とも。
    func testSaveNotificationInvalidatesCache() {
        let suite = "BC11GenCfg-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let secrets = SecretStore(backend: InMemorySecretBackend())
        let cache = GenerativeConfigCache()
        var loads = 0
        cache.loadImage = { loads += 1; return false }
        cache.loadVideo = { loads += 1; return false }
        cache.loadAudio = { loads += 1; return false }
        _ = cache.image
        XCTAssertEqual(loads, 3)
        _ = cache.image
        XCTAssertEqual(loads, 3, "保存されるまでは読み直さない")

        ImageGenerationSettings.load().save(to: d, secrets: secrets)
        _ = cache.image
        XCTAssertEqual(loads, 6, "画像設定の save() の通知で写しが捨てられる")

        VideoGenerationSettings.load().save(to: d, secrets: secrets)
        _ = cache.video
        XCTAssertEqual(loads, 9, "動画設定の save()")

        AudioGenerationSettings.load().save(to: d, secrets: secrets)
        _ = cache.audio
        XCTAssertEqual(loads, 12, "音声設定の save()")
    }
}
