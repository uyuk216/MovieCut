import Foundation
import MovieCutCore

/// 音MAD 向け(X2): 動画クリップの素材(ソースファイル)の指定区間を、新しい動画ファイルとして素材リストに取り込む(メニュー・シートが呼ぶ)。
/// 切り出しは `VideoCrop`(Core)。ここは対象の解決・Undo(1 操作 = 1 回)・状態表示だけ。
/// タイムラインの書き出し範囲やサブクリップとは別物で、クリップは書き換えない(素材リストへ足すだけ)。
extension ProjectModel {
    static let videoCropUndoName = "動画の区間切り出し"

    /// 切り出しの対象にできる動画クリップ(1 つだけ選んでいて、動画で、フリーズ・複合・シーンでなく、素材がある)。
    var videoCropTarget: Clip? {
        guard selectedClipIDs.count <= 1, let c = selectedClip, c.type == .video, !c.isFreeze, let s = c.src, !s.isEmpty else { return nil }
        return c
    }

    /// シートの初期値: クリップが今見せている素材の範囲(トリム範囲。逆再生でも小さい方が開始)。
    static func videoCropInitialRange(for c: Clip, sourceDuration: Double) -> (start: Double, end: Double) {
        let r = WaveformPeaks.sourceRange(for: c)
        let a = min(r.from, r.to), b = max(r.from, r.to)
        let start = max(0, a), end = min(sourceDuration, b)
        // 素材の長さを超えて伸びているなど、範囲が潰れたときは素材全体
        return end > start ? (start, end) : (0, sourceDuration)
    }

    func openVideoCropSheet() {
        guard !isLocked, let c = videoCropTarget, let src = c.src else { return }
        let path = MediaResolver.resolve(src: src, projectDir: mirror.projectFolder) ?? src
        let url = URL(fileURLWithPath: path)
        busyMessage = "動画を読み込んでいます…"
        Task { @MainActor in
            let d = await VideoCrop.sourceDuration(at: url)
            busyMessage = nil
            guard let d else {
                statusText = "動画を読み込めないので、切り出せません（素材が見つかるか、映像があるか確認してください）"
                return
            }
            videoCropSource = url
            videoCropFailure = nil
            videoCropSourceDuration = d
            videoCropInitial = Self.videoCropInitialRange(for: c, sourceDuration: d)
            showVideoCropSheet = true
        }
    }

    /// 切り出して書き出し、素材リストへ取り込む。取り込みは 1 回の Undo(ファイルは残る)。成功したら true。
    @discardableResult
    func applyVideoCrop(source: URL, start: Double, end: Double, directory: URL? = nil) async -> Bool {
        // 実行中の再入(二度押し)は何もしない。1 回目の結果・理由を壊さない
        guard !videoCropInFlight else { videoCropFailure = "切り出し中です。終わるまでお待ちください"; return false }
        videoCropFailure = nil
        guard !isLocked else { videoCropFailure = "書き出しや処理の最中なので、切り出せません。終わってからもう一度お試しください"; return false }
        videoCropInFlight = true
        defer { videoCropInFlight = false }
        // ファイルを書く前に、`edit` がロックで断る条件(ロックされた複合クリップの中)を見る。断られてからではファイルだけ残る
        if !compoundPath.isEmpty, let root = scopeRoot, CompoundScope.ancestorLocked(root, path: compoundPath) {
            statusText = Self.lockedNotice
            videoCropFailure = Self.lockedNotice
            return false
        }
        busyMessage = "動画を切り出しています…"
        defer { busyMessage = nil }
        let r: VideoCrop.Result
        do {
            r = try await VideoCrop.export(source: source, start: start, end: end, to: directory ?? DataLocations.current.videoCrops)
        } catch {
            let why = (error as? LocalizedError)?.errorDescription ?? "動画を切り出せませんでした"
            statusText = why
            videoCropFailure = why
            return false
        }
        let path = r.url.path
        // 素材リストへ入れられなかったときは、書いたファイルを消す(どこからも参照されないファイルを残さない)
        let changed = edit(Self.videoCropUndoName, { UnusedMedia.register([path], in: &$0) })
        guard changed || project.mediaPool.contains(path) else {
            try? FileManager.default.removeItem(at: r.url)
            videoCropFailure = statusText == Self.lockedNotice ? Self.lockedNotice : "切り出した動画を素材に取り込めませんでした"
            return false
        }
        var msg = String(format: "%@ を切り出して、素材に取り込みました（%.2f〜%.2f 秒・%.2f 秒）", r.url.lastPathComponent, r.start, r.end, r.length)
        msg += r.passthrough ? "。再エンコードなし" : "。再エンコードして書き出しました"
        if r.clamped { msg += "。範囲が素材からはみ出していたので、素材の中に収めました" }
        statusText = msg
        return true
    }
}
