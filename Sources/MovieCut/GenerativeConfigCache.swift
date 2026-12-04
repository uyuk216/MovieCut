import Foundation
import MovieCutCore

/// 生成メディア設定(画像・動画・音声)が「設定済みか」の写し(BC11-12)。
/// 各設定の `load()` はキーチェーンの同期読みを含むので、メニューの状態計算(再生成のたびに走る)では読まない。
/// 設定を保存したとき(`invalidate()`)だけ読み直す。
@MainActor
final class GenerativeConfigCache {
    static let shared = GenerativeConfigCache()

    var loadImage: () -> Bool = { ImageGenerationSettings.load().isConfigured }
    var loadVideo: () -> Bool = { VideoGenerationSettings.load().isConfigured }
    var loadAudio: () -> Bool = { AudioGenerationSettings.load().isConfigured }

    private var cached: (image: Bool, video: Bool, audio: Bool)?
    private var observer: NSObjectProtocol?

    /// 各設定の `save()` が通知を投げる。ダイアログ以外から保存しても写しが古くならない。
    init() {
        observer = NotificationCenter.default.addObserver(forName: .generativeSettingsDidSave, object: nil, queue: nil) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.invalidate() }
            } else {
                DispatchQueue.main.async { self?.invalidate() }
            }
        }
    }

    var image: Bool { value().image }
    var video: Bool { value().video }
    var audio: Bool { value().audio }

    private func value() -> (image: Bool, video: Bool, audio: Bool) {
        if let c = cached { return c }
        let c = (loadImage(), loadVideo(), loadAudio())
        cached = c
        return c
    }

    /// 設定を保存したとき・キーを変えたときに呼ぶ。次に読むとき読み直す。
    func invalidate() { cached = nil }
}
