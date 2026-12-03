import XCTest
@testable import MovieCutCore

/// 全体精査 領域7 B-1 の回帰テスト。
/// 担当プラグインが登録されているのに解決に失敗した場合、内蔵が扱えない
/// engine では別エンジンの声で黙って合成せず、失敗をそのまま投げること。
/// 内蔵が扱える engine(voicevox / aquestalk)では従来どおり内蔵へ落とす。
final class FullAuditArea7FixTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("fullaudit-a7-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func character(engine: String) -> Character {
        var c = Character(); c.engine = engine; c.speaker = 5; c.speed = 1.2
        return c
    }

    private struct Boom: Error {}

    private func brokenHost() -> PluginHost {
        PluginHost(loader: ClosurePluginLoader { _, _ in throw Boom() })
    }

    // 1: hasVoicePlugin は登録の有無だけを反映する(本体は読まない)。
    func testHasVoicePluginReflectsRegistration() {
        let host = brokenHost()
        XCTAssertFalse(host.hasVoicePlugin(forEngine: "coeiroink"))
        host.register(manifest: CoeiroinkPlugin.manifest, directory: tmp)
        XCTAssertTrue(host.hasVoicePlugin(forEngine: "coeiroink"))
        XCTAssertFalse(host.hasVoicePlugin(forEngine: "sharevox"))
    }

    // 2: 壊れた COEIROINK プラグインは通常合成で throw し、fallback は呼ばれない。
    func testBrokenCoeiroinkPluginThrowsOnSynthesize() async throws {
        let host = brokenHost()
        host.register(manifest: CoeiroinkPlugin.manifest, directory: tmp)
        let fb = RecordingVoiceProvider()
        let router = PluginVoiceRoutingProvider(host: host, fallback: fb)
        do {
            _ = try await router.synthesize(character: character(engine: "coeiroink"), text: "a", in: tmp)
            XCTFail("throw されるはず")
        } catch let error as VoiceError {
            XCTAssertTrue(error.localizedDescription.contains("別のエンジンの声では合成しません"))
        }
        XCTAssertTrue(fb.engines.isEmpty)
    }

    // 3: アクセント経路でも同じく throw する。
    func testBrokenCoeiroinkPluginThrowsOnAccentPath() async throws {
        let host = brokenHost()
        host.register(manifest: CoeiroinkPlugin.manifest, directory: tmp)
        let fb = RecordingVoiceProvider()
        let router = PluginVoiceRoutingProvider(host: host, fallback: fb)
        do {
            _ = try await router.synthesizeWithAccent(
                character: character(engine: "coeiroink"), text: "a", accentPhrases: [], in: tmp)
            XCTFail("throw されるはず")
        } catch { /* 解決失敗が伝わる */ }
        XCTAssertTrue(fb.engines.isEmpty)
    }

    // 4: 読み込めたが音声プロバイダが無い場合は voiceProviderMissing が伝わる。
    func testLoadedPluginWithoutVoiceProviderThrowsMissing() async throws {
        let host = PluginHost(loader: ClosurePluginLoader { manifest, directory in
            LoadedPlugin(manifest: manifest, directory: directory)
        })
        host.register(manifest: CoeiroinkPlugin.manifest, directory: tmp)
        let fb = RecordingVoiceProvider()
        let router = PluginVoiceRoutingProvider(host: host, fallback: fb)
        do {
            _ = try await router.synthesize(character: character(engine: "coeiroink"), text: "a", in: tmp)
            XCTFail("throw されるはず")
        } catch let error as VoiceError {
            // 利用者向けの日本語文言に包まれている(原因: 音声プロバイダ無し)
            XCTAssertTrue(error.localizedDescription.contains("音声の機能がありません"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("coeiroink"))
        }
        XCTAssertTrue(fb.engines.isEmpty)
    }

    // 5: aquestalk は内蔵が扱える engine なので、壊れた担当プラグインでも従来どおり fallback する。
    func testBrokenAquestalkPluginStillFallsBack() async throws {
        let manifest = PluginManifest(
            id: "jp.local.moviecut.test.aquestalk-broken",
            name: "壊れた AquesTalk 担当",
            version: "1.0.0",
            hooks: [.voice],
            entryPoint: "broken",
            voiceEngineIDs: ["aquestalk"])
        let host = brokenHost()
        host.register(manifest: manifest, directory: tmp)
        let fb = RecordingVoiceProvider()
        let router = PluginVoiceRoutingProvider(host: host, fallback: fb)
        _ = try await router.synthesize(character: character(engine: "aquestalk"), text: "a", in: tmp)
        XCTAssertEqual(fb.engines, ["aquestalk"])
    }
}
