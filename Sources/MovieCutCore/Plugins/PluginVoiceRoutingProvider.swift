import Foundation

/// キャラの engine に担当プラグインがあればそちらで、無ければ内蔵プロバイダで合成する。
/// 担当プラグインが登録されているのに解決に失敗した場合は、内蔵がその engine を
/// 正しく扱える場合だけ内蔵へ落とし、そうでない engine では失敗をそのまま投げる
/// (別エンジンの声で黙って合成し続けないため。全体精査 領域7 B-1)。
public final class PluginVoiceRoutingProvider: VoicevoxAccentProviding {
    public let host: PluginHost
    public let fallbackProvider: any VoiceProvider
    /// 内蔵プロバイダが正しく合成できる engine 識別子(これ以外は解決失敗を投げる)。
    public let fallbackEngineIDs: Set<String>

    public init(host: PluginHost, fallback: any VoiceProvider, fallbackEngineIDs: Set<String> = ["voicevox", "aquestalk"]) {
        self.host = host
        self.fallbackProvider = fallback
        self.fallbackEngineIDs = fallbackEngineIDs
    }

    /// 担当プラグインのプロバイダを解決する。担当が登録されていなければ nil(内蔵へ)。
    /// 登録されているのに読み込み等に失敗したら、内蔵で正しく扱える engine のときだけ
    /// nil を返し、それ以外はエラーをそのまま投げる。
    private func resolveProvider(forEngine engineID: String) throws -> (any VoiceProvider)? {
        guard host.hasVoicePlugin(forEngine: engineID) else { return nil }
        do {
            return try host.voiceProvider(forEngine: engineID)
        } catch {
            if fallbackEngineIDs.contains(engineID) { return nil }
            // 利用者に理由が伝わるよう、日本語の VoiceError に包んで投げる(PluginError は文言を持たない)。
            throw VoiceError.message(Self.failureMessage(engineID: engineID, error: error))
        }
    }

    private static func failureMessage(engineID: String, error: Error) -> String {
        let head = "音声エンジン「\(engineID)」を担当するプラグインを使えませんでした"
        let tail = "別のエンジンの声では合成しません。プラグインの状態を確認してください。"
        switch error {
        case PluginError.voiceProviderMissing(let id):
            return "\(head)(プラグイン \(id) に音声の機能がありません)。\(tail)"
        case PluginError.incompatibleAppVersion(let id, let required, let current):
            return "\(head)(プラグイン \(id) はアプリ \(required) 以上が必要です。現在 \(current))。\(tail)"
        case PluginError.licenseDenied(let id, _):
            return "\(head)(プラグイン \(id) のライセンスが確認できませんでした)。\(tail)"
        default:
            return "\(head)(\(error.localizedDescription))。\(tail)"
        }
    }

    public func synthesize(character: Character, text: String, in directory: URL) async throws -> VoiceResult {
        if let provider = try resolveProvider(forEngine: character.engine) {
            return try await provider.synthesize(character: character, text: text, in: directory)
        }
        return try await fallbackProvider.synthesize(character: character, text: text, in: directory)
    }

    /// 解決したプロバイダ(無ければ内蔵)がアクセントに対応していれば転送し、非対応なら通常合成に落とす。
    public func synthesizeWithAccent(character: Character, text: String, accentPhrases: [VoicevoxAccentPhrase], in directory: URL) async throws -> VoiceResult {
        let target = try resolveProvider(forEngine: character.engine) ?? fallbackProvider
        if let accent = target as? any VoicevoxAccentProviding {
            return try await accent.synthesizeWithAccent(character: character, text: text, accentPhrases: accentPhrases, in: directory)
        }
        return try await target.synthesize(character: character, text: text, in: directory)
    }
}
