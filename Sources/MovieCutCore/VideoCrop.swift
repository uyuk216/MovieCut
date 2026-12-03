import Foundation
import AVFoundation

/// 音MAD 向け(X2): 動画素材(ソースファイル)の指定区間だけを、新しい動画ファイルとして書き出す。
/// タイムラインの書き出し範囲(合成結果)やサブクリップ(編集上の区間)とは別で、エフェクト・速度・逆再生・他レイヤーは一切入らない。
/// 範囲は「ソース素材の秒」。先にソースの長さの中へ収め(クランプ)、空・逆転・素材の外はエラーにする。
/// まず再エンコードなし(AVAssetExportPresetPassthrough)で切り出し、その形式で書けない素材だけ H.264/AAC に再エンコードする。
public enum VideoCrop {
    /// これより短い区間は切り出さない(1 コマ未満になりうる)。
    public static let minimumLength = 0.01

    public enum CropError: Error, Equatable, LocalizedError {
        case invalidRange       // 開始・終了が数値でない
        case reversedRange      // 終了が開始より前
        case emptyRange         // 開始と終了が同じ(長さが 0)
        case outOfBounds        // 素材の長さと全く重ならない(または重なりが短すぎる)
        case cannotLoad
        case noVideoTrack
        case cannotWrite
        case exportFailed(String)
        case cancelled

        public var errorDescription: String? {
            switch self {
            case .invalidRange: return "開始と終了は数値で指定してください。"
            case .reversedRange: return "終了は開始より後にしてください。"
            case .emptyRange: return "切り出す区間の長さが 0 です。終了を開始より後にしてください。"
            case .outOfBounds: return "切り出す区間が素材の長さの外です。"
            case .cannotLoad: return "動画を読み込めませんでした。"
            case .noVideoTrack: return "映像のない素材は切り出せません。"
            case .cannotWrite: return "切り出した動画を書き出せませんでした。"
            case .exportFailed(let m): return "動画を切り出せませんでした(\(m))。"
            case .cancelled: return "切り出しをキャンセルしました。"
            }
        }
    }

    public struct Result: Equatable {
        public var url: URL
        /// 実際に切り出した区間(クランプ後・ソースの秒)。
        public var start: Double
        public var end: Double
        /// 指定が素材の長さからはみ出していて、区間を狭めたか。
        public var clamped: Bool
        /// 再エンコードなしで書いたか(false = H.264/AAC に再エンコードした)。
        public var passthrough: Bool
        public var length: Double { end - start }
    }

    /// 指定の区間を、長さ `sourceDuration` の素材の中に収める。
    /// 数値でない → `.invalidRange`、終了 < 開始 → `.reversedRange`、終了 = 開始 → `.emptyRange`(どれもクランプの前に判定)、
    /// 収めた後の長さが `minimumLength` 未満(素材の外・素材の終わりぎわ)→ `.outOfBounds`。素材より広い指定は素材全体になる。
    public static func resolve(start: Double, end: Double, sourceDuration: Double) throws -> (start: Double, end: Double, clamped: Bool) {
        guard start.isFinite, end.isFinite, sourceDuration.isFinite else { throw CropError.invalidRange }
        if end < start { throw CropError.reversedRange }
        if end == start { throw CropError.emptyRange }
        let s = max(0, start), e = min(end, sourceDuration)
        guard e - s >= minimumLength else { throw CropError.outOfBounds }
        return (s, e, s != start || e != end)
    }

    /// 素材の長さ(秒)。読めない・映像が無いときは nil。
    public static func sourceDuration(at url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let v = try? await asset.loadTracks(withMediaType: .video), !v.isEmpty,
              let d = try? await asset.load(.duration) else { return nil }
        let s = d.seconds
        return s.isFinite && s > 0 ? s : nil
    }

    /// 出力ファイル名 `<元の名前>_cut_<開始>-<終了>.<拡張子>`(秒を小数 3 桁。`directory` に同名があれば `-2`, `-3`… で上書きしない)。
    public static func outputURL(source: URL, start: Double, end: Double, fileExtension ext: String, in directory: URL) -> URL {
        let stem = source.deletingPathExtension().lastPathComponent
        let base = "\(stem)_cut_\(String(format: "%.3f", start))-\(String(format: "%.3f", end))"
        let fm = FileManager.default
        var url = directory.appendingPathComponent(base + "." + ext)
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(base)-\(n)." + ext)
            n += 1
        }
        return url
    }

    /// 元ファイルの形式のまま書く(.mov は .mov、それ以外は .mp4)。
    static func passthroughType(for source: URL) -> (type: AVFileType, ext: String) {
        source.pathExtension.lowercased() == "mov" ? (.mov, "mov") : (.mp4, "mp4")
    }

    /// 素材の `start`〜`end`(秒)だけを `directory` に書き出す(フォルダが無ければ作る)。元の素材は変えない。
    /// 途中のファイルは残さない(失敗・キャンセルでは消す)。
    public static func export(source: URL, start: Double, end: Double, to directory: URL) async throws -> Result {
        let asset = AVURLAsset(url: source)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty,
              let total = try? await asset.load(.duration), total.seconds.isFinite, total.seconds > 0 else {
            throw FileManager.default.fileExists(atPath: source.path) ? CropError.noVideoTrack : CropError.cannotLoad
        }
        let r = try resolve(start: start, end: end, sourceDuration: total.seconds)
        let fm = FileManager.default
        do { try fm.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { throw CropError.cannotWrite }

        // 時刻は素材の時間軸(timescale 600)に載せる。終わりは素材の終端を超えない
        let ts: CMTimeScale = 600
        let from = CMTime(seconds: r.start, preferredTimescale: ts)
        let to = min(CMTime(seconds: r.end, preferredTimescale: ts), total)
        let range = CMTimeRange(start: from, end: to)

        let pass = passthroughType(for: source)
        var usedPassthrough = true
        var part = directory.appendingPathComponent(".part-\(UUID().uuidString).\(pass.ext)")
        do {
            try await run(asset: asset, preset: AVAssetExportPresetPassthrough, type: pass.type, range: range, to: part)
        } catch CropError.cancelled {
            try? fm.removeItem(at: part)
            throw CropError.cancelled
        } catch {
            if Task.isCancelled { try? fm.removeItem(at: part); throw CropError.cancelled }
            // パススルーで書けない素材(コンテナと合わないコーデックなど)は、H.264/AAC に再エンコードする
            try? fm.removeItem(at: part)
            usedPassthrough = false
            part = directory.appendingPathComponent(".part-\(UUID().uuidString).mp4")
            do {
                try await run(asset: asset, preset: AVAssetExportPresetHighestQuality, type: .mp4, range: range, to: part)
            } catch {
                try? fm.removeItem(at: part)
                throw (error as? CropError) ?? CropError.exportFailed(error.localizedDescription)
            }
        }
        let ext = usedPassthrough ? pass.ext : "mp4"
        let url = outputURL(source: source, start: r.start, end: r.end, fileExtension: ext, in: directory)
        do { try fm.moveItem(at: part, to: url) }
        catch {
            try? fm.removeItem(at: part)
            throw CropError.cannotWrite
        }
        return Result(url: url, start: r.start, end: r.end, clamped: r.clamped, passthrough: usedPassthrough)
    }

    private static func run(asset: AVAsset, preset: String, type: AVFileType, range: CMTimeRange, to dest: URL) async throws {
        guard let session0 = AVAssetExportSession(asset: asset, presetName: preset) else { throw CropError.exportFailed("書き出しの設定を作れませんでした") }
        nonisolated(unsafe) let session = session0
        session.outputURL = dest
        session.outputFileType = type
        session.timeRange = range
        session.shouldOptimizeForNetworkUse = false
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                session.exportAsynchronously {
                    switch session.status {
                    case .completed: cont.resume()
                    case .cancelled: cont.resume(throwing: CropError.cancelled)
                    default: cont.resume(throwing: CropError.exportFailed(session.error?.localizedDescription ?? "不明なエラー"))
                    }
                }
            }
        } onCancel: {
            session.cancelExport()
        }
        if Task.isCancelled { throw CropError.cancelled }
    }
}
