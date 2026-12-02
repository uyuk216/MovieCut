import Foundation
import MovieCutCore

/// 素材を挿入・上書き… のシートを開くときの素材と開始位置(マッチフレームから開くときに入る)。
struct SourceEditRequest: Equatable {
    var path: String?
    var inPoint: Double?
}

/// 第5波(編集の基本)の配線: 同期ロック・挿入/上書き編集・マッチフレーム・自動色補正。
/// 計算はすべて Core(InsertEditing / AutoColorCorrection)が持ち、ここは選択・再生ヘッド・Undo をつなぐだけ。
extension ProjectModel {

    // MARK: 同期ロック

    /// レイヤーの同期ロックを切り替える(既定オン。外したときだけ false を書く)。1 回の Undo。
    @discardableResult
    func toggleLayerSyncLock(_ index: Int) -> Bool {
        guard !isLocked, project.tracks.indices.contains(index) else { return false }
        let on = project.tracks[index].isSyncLocked
        return edit(on ? "同期ロックを外す" : "同期ロックを掛ける") { $0.tracks[index].syncLock = on ? false : nil }
    }

    // MARK: 挿入・上書き

    enum SourcePlacement { case insert, overwrite }

    /// 挿入・上書きの行き先: トラックターゲット → メニューの対象のレイヤー → いちばん上。
    var sourcePlacementTrack: Int {
        TrackTarget.index(in: project) ?? targetLayerIndex ?? 0
    }

    /// 素材を挿入・上書き… のシートを開く(素材と開始位置は任意)。
    func openSourceEdit(path: String?, inPoint: Double?) {
        guard !isLocked else { return }
        sourceEditRequest = SourceEditRequest(path: path, inPoint: inPoint)
        showSourceEditSheet = true
    }

    /// 素材 `path` の `sourceIn` 秒から `duration` 秒(nil は終わりまで)を、再生ヘッドの位置へ挿入・上書きで置く。
    /// 行き先は `sourcePlacementTrack`(レイヤーが無ければ 1 つ作る)。1 回の Undo。置けたら true。
    @discardableResult
    func placeSource(path: String, sourceIn: Double, duration: Double?, mode: SourcePlacement,
                     sourceDuration knownDuration: Double? = nil) async -> Bool {
        guard !isLocked else { return false }
        let kind = ClipEditing.kindOf(path: path)
        let full: Double
        if let knownDuration { full = knownDuration } else { full = await ClipEditing.probeDuration(url: URL(fileURLWithPath: path), kind: kind) }
        guard !isLocked else { return false }
        guard let clip = InsertEditing.makeSourceClip(path: path, kind: kind, sourceDuration: full, sourceIn: sourceIn, duration: duration) else {
            statusText = "開始位置が素材の終わりを越えています"
            return false
        }
        var base = project
        if base.tracks.isEmpty { base.tracks.append(Track(name: "レイヤー1")) }
        let ti = min(max(0, sourcePlacementTrack), base.tracks.count - 1)
        let at = max(0, currentTime)
        let result = mode == .insert
            ? InsertEditing.insert(in: base, clip: clip, trackIndex: ti, at: at)
            : InsertEditing.overwrite(in: base, clip: clip, trackIndex: ti, at: at)
        guard let out = result else {
            statusText = Self.lockedNotice
            return false
        }
        let name = mode == .insert ? "挿入編集" : "上書き編集"
        let ok = edit(name) { p in p = out; UnusedMedia.register([path], in: &p) }
        guard ok else { return false }
        selectedClipId = clip.id
        statusText = String(format: L10n.t(mode == .insert ? "%@ を %.2f 秒に挿入しました(後ろをずらしました)" : "%@ を %.2f 秒に上書きしました"),
                            (path as NSString).lastPathComponent, at)
        if kind == .video { autoCreateProxiesIfNeeded(forVideoPaths: [path]) }
        return true
    }

    // MARK: マッチフレーム

    /// 選んだクリップの再生位置のコマを、素材側で開く(素材を挿入・上書き… のシートを、その素材とその時刻で開く)。
    /// 複合クリップ・シーンは素材ファイルが無いので、中身の時刻を状態欄に出すだけ。
    @discardableResult
    func matchFrameSelected() -> Bool {
        guard !isLocked, let c = selectedClip else {
            statusText = "マッチフレーム: クリップを選んでください"
            return false
        }
        guard let s = InsertEditing.sourceTime(of: c, at: currentTime) else {
            statusText = "マッチフレーム: 再生位置が、選んだクリップ(素材の時間を持つもの)の上にありません"
            return false
        }
        let time = String(format: "%.2f 秒", s)
        guard let src = c.src, !src.isEmpty, ClipEditing.hasSourceTimeline(c.type) else {
            statusText = String(format: L10n.t("マッチフレーム: 中身の %@ のコマです"), time)
            return true
        }
        statusText = String(format: L10n.t("マッチフレーム: %@ の %@"), (src as NSString).lastPathComponent, time)
        openSourceEdit(path: src, inPoint: s)
        return true
    }

    // MARK: 自動色補正

    static let autoColorUndoName = "自動色補正"

    /// 選んだ画像・動画の再生位置のコマ(はみ出していれば端のコマ)から、露出とコントラストを決めて当てる。
    /// プレビューと同じ Renderer で、そのクリップだけを素のまま透明な背景に描いて計る(他のレイヤー・余白・エフェクトを混ぜない)。
    func autoColorSelected() {
        guard !isLocked, let id = selectedClipId, let c = clip(id), c.type == .image || c.type == .video,
              let mp = AutoColorCorrection.isolatedProject(for: c, in: project) else { return }
        let assets = self.assets
        let end = max(c.start, c.start + c.duration - 1.0 / max(1, project.fps))
        let t = min(max(currentTime, c.start), end)
        statusText = "自動色補正: 明るさを測っています…"
        Task { @MainActor [weak self] in
            let adj = await Task.detached(priority: .userInitiated) { () -> AutoColorCorrection.Adjustment? in
                guard let img = Renderer(project: mp, assets: assets).renderImage(t: t),
                      let hist = AutoColorCorrection.luminanceHistogram(image: img) else { return nil }
                return AutoColorCorrection.analyze(luminanceHistogram: hist)
            }.value
            guard let self, !self.isLocked, let now = self.clip(id) else { return }
            guard let adj else { self.statusText = "自動色補正: このコマの明るさを読めませんでした(真っ暗・一色のコマは補正しません)"; return }
            var probe = now
            guard AutoColorCorrection.apply(adj, to: &probe) else {
                self.statusText = "自動色補正: 補正の必要はありませんでした"
                return
            }
            self.setClipProperty({ _ = AutoColorCorrection.apply(adj, to: &$0) }, name: Self.autoColorUndoName, clipId: id)
            self.statusText = adj.isNeutral
                ? "自動色補正: ほぼ補正不要なので、露出・コントラストを外しました"
                : String(format: L10n.t("自動色補正: 露出 %+.2f EV・コントラスト %.2f を設定しました"), adj.exposureEV, adj.contrast)
        }
    }
}

// MARK: 置換編集・3点編集(第7波 配線)

extension ProjectModel {
    /// 再生ヘッドの下にあるクリップ(行き先のレイヤー)を、素材 `path` で置き換える。範囲は元のクリップのまま。
    /// 素材の `sourceIn` 秒のコマを、タイムラインの再生ヘッドのコマに合わせる。1 回の Undo。置けたら true。
    @discardableResult
    func replaceUnderPlayhead(path: String, sourceIn: Double, sourceDuration knownDuration: Double? = nil) async -> Bool {
        guard !isLocked, !project.tracks.isEmpty else { return false }
        let kind = ClipEditing.kindOf(path: path)
        let full: Double
        if let knownDuration { full = knownDuration } else { full = await ClipEditing.probeDuration(url: URL(fileURLWithPath: path), kind: kind) }
        guard !isLocked, let source = InsertEditing.makeSourceClip(path: path, kind: kind, sourceDuration: full, sourceIn: 0, duration: nil) else {
            statusText = "素材を読めません"
            return false
        }
        let ti = min(max(0, sourcePlacementTrack), project.tracks.count - 1)
        let at = max(0, currentTime)
        guard let out = SourceEditing.replace(in: project, source: source, sourcePlayhead: ClipEditing.hasSourceTimeline(kind) ? sourceIn : nil, trackIndex: ti, at: at) else {
            statusText = "置換できません(再生位置にクリップが無い・レイヤーがロック中・素材が足りない)"
            return false
        }
        guard edit("置換編集", { p in p = out; UnusedMedia.register([path], in: &p) }) else { return false }
        statusText = String(format: L10n.t("%@ で %.2f 秒のクリップを置き換えました"), (path as NSString).lastPathComponent, at)
        return true
    }

    /// 3点編集: 素材の開始位置 `sourceIn` と、タイムラインの範囲(イン〜アウト)で置く範囲を決め、上書きで置く。1 回の Undo。
    /// タイムラインの範囲は、プロジェクトのイン・アウト(`rangeIn` / `rangeOut`)。無ければ置けない。
    @discardableResult
    func placeSourceThreePoint(path: String, sourceIn: Double, sourceDuration knownDuration: Double? = nil) async -> Bool {
        guard !isLocked, let tin = project.rangeIn, let tout = project.rangeOut, tout > tin else {
            statusText = "3点編集: タイムラインのイン・アウトを先に決めてください"
            return false
        }
        let kind = ClipEditing.kindOf(path: path)
        guard ClipEditing.hasSourceTimeline(kind) else { statusText = "3点編集: 動画・音声の素材を選んでください"; return false }
        let full: Double
        if let knownDuration { full = knownDuration } else { full = await ClipEditing.probeDuration(url: URL(fileURLWithPath: path), kind: kind) }
        guard !isLocked, let source = InsertEditing.makeSourceClip(path: path, kind: kind, sourceDuration: full, sourceIn: 0, duration: nil) else {
            statusText = "素材を読めません"
            return false
        }
        var base = project
        if base.tracks.isEmpty { base.tracks.append(Track(name: "レイヤー1")) }
        let ti = min(max(0, sourcePlacementTrack), base.tracks.count - 1)
        guard let out = SourceEditing.threePoint(in: base, source: source, sourceIn: sourceIn, trackIndex: ti, timelineIn: tin, timelineOut: tout) else {
            statusText = "3点編集できません(素材が足りない・レイヤーがロック中)"
            return false
        }
        guard edit("3点編集", { p in p = out; UnusedMedia.register([path], in: &p) }) else { return false }
        statusText = String(format: L10n.t("%@ をイン・アウトの範囲(%.2f〜%.2f 秒)へ置きました"), (path as NSString).lastPathComponent, tin, tout)
        return true
    }
}
