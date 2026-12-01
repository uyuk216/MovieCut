import Foundation
import AppKit
import MovieCutCore

/// 平面トラッキング(隅の計測)と画面内文字の検出(OCR)の実行まわり(第7波 配線)。
/// 計算は MovieCutCore(`PlanarTracking` / `ScreenTextDetection`)。ここは非同期実行・進捗・キャンセル・Undo だけで、
/// 追跡と同じ実行枠(`objectTrackingProgress` / `objectTrackingSession`)を使う(同時に 1 本)。
extension ProjectModel {
    static let planarTrackingUndoName = "平面に貼り付けて追従"
    static let screenTextUndoName = "画面内の文字を検出"
    static let planarStartQuad = PlanarQuad(TrackRect(x: 0.3, y: 0.3, w: 0.4, h: 0.4))

    /// 平面追従を付けられる(追従できるクリップ = 映像・画像で、下に追跡元の映像・画像がある)。
    func canPlanarTrack(_ c: Clip) -> Bool {
        (c.type == .image || c.type == .video) && c.src != nil && ObjectTracking.sourceClip(for: c.id, in: project) != nil
    }

    /// 選んだクリップを、下の映像の平面(中央の四角形から始める)へコーナーピンで貼って追従させる。
    func runPlanarTracking(clipId: String? = nil) {
        guard !isLocked, objectTrackingProgress == nil,
              let id = clipId ?? selectedClipId, let c = clip(id) else { return }
        guard let source = ObjectTracking.sourceClip(for: id, in: project) else {
            errorTitle = "追従できません"
            errorMessage = "映像・画像のクリップを、追う映像より上のレイヤーに置いてください。"
            return
        }
        let startQuad = Self.planarStartQuad
        let project = self.project, assets = self.assets
        let session = ObjectTrackingSession()
        objectTrackingSession = session
        objectTrackingProgress = 0
        Task { @MainActor [weak self] in
            let run = await Task.detached(priority: .userInitiated) { () -> PlanarTracking.Run? in
                let renderer = Renderer(project: project, assets: assets)
                return PlanarTracking.collectRun(duration: c.duration, startQuad: startQuad,
                                                 frame: { t in renderer.trackingFrame(of: source, at: c.start + t) },
                                                 progress: { p in
                                                     DispatchQueue.main.async { [weak self] in
                                                         if self?.objectTrackingSession === session { self?.objectTrackingProgress = p }
                                                     }
                                                 },
                                                 shouldCancel: { session.isCancelled })
            }.value
            guard let self else { return }
            self.objectTrackingProgress = nil
            self.objectTrackingSession = nil
            if session.isCancelled { self.statusText = "追跡を中止しました"; return }
            guard let run, let track = PlanarTracking.makeTrack(sourceClipId: source.id, startQuad: startQuad, run: run) else {
                self.errorTitle = "平面を追えませんでした"
                self.errorMessage = "映像の中央の四角形を追えませんでした。特徴のある平面が中央にある映像で試してください。"
                return
            }
            guard self.clip(c.id) == c, self.clip(source.id) == source else {
                self.errorTitle = "平面を追えませんでした"
                self.errorMessage = "追跡している間にクリップが変わったため、結果を適用しませんでした。もう一度実行してください。"
                return
            }
            self.setClipProperty({ $0.planarTrack = track }, name: Self.planarTrackingUndoName, clipId: c.id)
            if let lostAt = track.lostAt {
                self.statusText = String(format: L10n.t("平面への追従を付けました（%.1f 秒で見失ったため、そこまでで打ち切りました）"), lostAt)
            } else {
                self.statusText = "平面への追従を付けました"
            }
        }
    }

    /// 平面追従を消す(1 回の Undo)。
    @discardableResult
    func clearPlanarTrack(clipId: String? = nil) -> Bool {
        guard !isLocked, let id = clipId ?? selectedClipId, let c = clip(id), c.planarTrack != nil else { return false }
        setClipProperty({ $0.planarTrack = nil }, name: "平面追従を消す", clipId: id)
        return true
    }

    // MARK: 画面内の文字(OCR)

    /// 文字を検出できる(映像・画像でファイルがある)。
    func canDetectScreenText(_ c: Clip) -> Bool { (c.type == .image || c.type == .video) && c.src != nil }

    /// 選んだ映像・画像クリップの画面内の文字を検出する。映像は 1 秒おき(最大 30 コマ)、画像は 1 コマ。
    /// 確信度 0.5 未満は捨てる。結果はクリップに保存する(1 回の Undo)。
    func runScreenTextDetection(clipId: String? = nil) {
        guard !isLocked, objectTrackingProgress == nil,
              let id = clipId ?? selectedClipId, let c = clip(id), canDetectScreenText(c) else { return }
        let times: [Double] = c.type == .image ? [0] : Array(stride(from: 0.0, to: max(c.duration, 0.01), by: 1.0).prefix(30))
        let project = self.project, assets = self.assets
        let session = ObjectTrackingSession()
        objectTrackingSession = session
        objectTrackingProgress = 0
        Task { @MainActor [weak self] in
            let lines = await Task.detached(priority: .userInitiated) { () -> [ScreenTextLine]? in
                let renderer = Renderer(project: project, assets: assets)
                var out: [ScreenTextLine] = []
                for (i, t) in times.enumerated() {
                    if session.isCancelled { return nil }
                    if let img = renderer.trackingFrame(of: c, at: c.start + t) {
                        out += ScreenTextDetection.detect(in: img, t: t)
                    }
                    DispatchQueue.main.async { [weak self] in
                        if self?.objectTrackingSession === session { self?.objectTrackingProgress = Double(i + 1) / Double(times.count) }
                    }
                }
                return out
            }.value
            guard let self else { return }
            self.objectTrackingProgress = nil
            self.objectTrackingSession = nil
            if session.isCancelled || lines == nil { self.statusText = "文字の検出を中止しました"; return }
            guard let lines, !lines.isEmpty else {
                self.statusText = "画面内に文字は見つかりませんでした"
                return
            }
            guard self.clip(c.id) == c else {
                self.errorTitle = "文字を検出できませんでした"
                self.errorMessage = "検出している間にクリップが変わったため、結果を適用しませんでした。もう一度実行してください。"
                return
            }
            let result = ScreenTextResult(lines: lines, language: "ja-JP,en-US")
            self.setClipProperty({ $0.screenText = result }, name: Self.screenTextUndoName, clipId: c.id)
            self.statusText = String(format: L10n.t("画面内の文字を %d 行検出しました"), lines.count)
        }
    }

    /// 検出結果を消す(1 回の Undo)。
    @discardableResult
    func clearScreenText(clipId: String? = nil) -> Bool {
        guard !isLocked, let id = clipId ?? selectedClipId, let c = clip(id), c.screenText != nil else { return false }
        setClipProperty({ $0.screenText = nil }, name: "文字検出の結果を消す", clipId: id)
        return true
    }

    /// 検出した文字を読む順(横書き)につないでクリップボードへ。
    func copyScreenText(clipId: String? = nil, vertical: Bool = false) {
        guard let id = clipId ?? selectedClipId, let r = clip(id)?.screenText, r.hasLines else { return }
        let text = ScreenTextDetection.joinedText(r.lines, vertical: vertical)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        statusText = "検出した文字をコピーしました"
    }
}
