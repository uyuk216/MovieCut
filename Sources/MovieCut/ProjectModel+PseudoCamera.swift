import Foundation
import CoreGraphics
import MovieCutCore

/// 擬似カメラロール（被写体追従の仮想カメラ。仕様 07）の App 側。
/// 保存形式と計算は MovieCutCore（`PseudoCamera` / `PseudoCameraGenerator`）。
/// ここは適用・解除・パラメータとキーフレームの編集（Undo 付き）と、追跡の非同期実行だけを持つ。
/// 追跡元はクリップ自身の映像（オブジェクトトラッキングと違い、下のレイヤーは要らない）。
extension ProjectModel {

    /// 擬似カメラロールを付けられるクリップ（映像のみ。仕様 §8 で静止画は対象外）。
    func canApplyPseudoCamera(_ c: Clip) -> Bool { c.type == .video && c.src != nil }

    /// クリップに仮想カメラを付ける（初期状態は全体表示で、見た目は変わらない。C-01）。
    func applyPseudoCamera(clipId: String) {
        edit("擬似カメラロールを適用") { p in
            guard let loc = ClipEditing.locate(clipId, in: p) else { return }
            var clip = p.tracks[loc.track].clips[loc.index]
            if clip.pseudoCamera == nil { clip.pseudoCamera = PseudoCamera() }
            p.tracks[loc.track].clips[loc.index] = clip
        }
    }

    /// 仮想カメラを外す（クリップ自体は残る）。
    func removePseudoCamera(clipId: String) {
        edit("擬似カメラロールを解除") { p in
            guard let loc = ClipEditing.locate(clipId, in: p) else { return }
            p.tracks[loc.track].clips[loc.index].pseudoCamera = nil
        }
    }

    /// 仮想カメラを変更する共通処理（1 操作 = 1 回の Undo）。整えた形で保存する。
    @discardableResult
    func updatePseudoCamera(clipId: String, _ name: String, _ change: (inout PseudoCamera) -> Void) -> Bool {
        var done = false
        edit(name) { p in
            guard let loc = ClipEditing.locate(clipId, in: p) else { return }
            var clip = p.tracks[loc.track].clips[loc.index]
            guard var pc = clip.pseudoCamera else { return }
            change(&pc)
            clip.pseudoCamera = pc.normalized
            p.tracks[loc.track].clips[loc.index] = clip
            done = true
        }
        return done
    }

    /// 時刻 t（クリップの頭からの秒）のカメラキーフレームを置く（無ければ作る。M-01 / M-02）。
    func setPseudoCameraKeyframe(clipId: String, at t: Double, state: PseudoCameraState) {
        updatePseudoCamera(clipId: clipId, "カメラキーフレームを変更") { pc in
            let key = PseudoCameraKeyframe(t: t, cx: state.cx, cy: state.cy, zoom: state.zoom, rotation: state.rotation)
            if let i = pc.keyframes.firstIndex(where: { abs($0.t - t) < 1e-9 }) {
                pc.keyframes[i] = key
            } else {
                pc.keyframes.append(key)
            }
        }
    }

    /// 時刻 t のカメラキーフレームを消す（M-02）。
    func deletePseudoCameraKeyframe(clipId: String, at t: Double) {
        updatePseudoCamera(clipId: clipId, "カメラキーフレームを削除") { pc in
            pc.keyframes.removeAll { abs($0.t - t) < 1e-9 }
        }
    }

    /// シートで出すクリップ自身のコマ（追跡と同じ素材コマ。合成後の画面ではない）。
    func pseudoCameraFrame(of clip: Clip, at t: Double) -> CGImage? {
        Renderer(project: project, assets: assets).trackingFrame(of: clip, at: t)
    }

    /// 生成を中止する（実行中でなければ何もしない）。中止時は生成前の状態のまま（C-03）。
    func cancelPseudoCameraGeneration() { pseudoCameraSession?.cancel() }

    /// 追従を生成する: クリップ自身の映像を指定矩形で追跡し、カメラキーフレームへ変換して置き換える。
    /// 進捗は `pseudoCameraProgress`。再生成は既存キーフレーム全体の置き換え（C-06。確認はシート側）。
    func generatePseudoCamera(clipId: String? = nil) {
        guard !isLocked, pseudoCameraProgress == nil,
              let id = clipId ?? selectedClipId, let c = clip(id),
              let pc = c.pseudoCamera, canApplyPseudoCamera(c) else { return }
        let startRect = pc.subjectRect?.cgRect ?? MotionTrack.startRect
        let project = self.project
        let assets = self.assets
        let session = ObjectTrackingSession()
        pseudoCameraSession = session
        pseudoCameraProgress = 0
        Task { @MainActor [weak self] in
            let run = await Task.detached(priority: .userInitiated) { () -> TrackingRun? in
                let renderer = Renderer(project: project, assets: assets)
                return ObjectTracking.collectRun(duration: c.duration, startRect: startRect, tracker: VisionRectTracker(),
                                                 frame: { t in renderer.trackingFrame(of: c, at: c.start + t) },
                                                 progress: { p in
                                                     DispatchQueue.main.async { [weak self] in
                                                         if self?.pseudoCameraSession === session { self?.pseudoCameraProgress = p }
                                                     }
                                                 },
                                                 shouldCancel: { session.isCancelled })
            }.value
            guard let self else { return }
            self.pseudoCameraProgress = nil
            self.pseudoCameraSession = nil
            if session.isCancelled {
                self.statusText = "擬似カメラロールの生成を中止しました"
                return
            }
            guard let run, let track = ObjectTracking.makeTrack(sourceClipId: c.id, startRect: startRect, rects: run.rects, lostAt: run.lostAt) else {
                self.errorTitle = "対象を追えませんでした"
                self.errorMessage = "指定した範囲の対象を追跡できませんでした。対象がはっきり映っているコマで、枠を取り直してください。"
                return
            }
            // 生成中にクリップが変わっていたら、結果はずれるので捨てる
            guard self.clip(id) == c else {
                self.errorTitle = "生成を取り消しました"
                self.errorMessage = "生成している間にクリップが変わったため、結果を適用しませんでした。もう一度実行してください。"
                return
            }
            let keys = PseudoCameraGenerator.generate(track: track, params: pc, duration: c.duration, crop: c.crop)
            guard !keys.isEmpty else {
                self.errorTitle = "対象を追えませんでした"
                self.errorMessage = "カメラの動きを作れませんでした。対象の枠を取り直してください。"
                return
            }
            _ = self.edit("擬似カメラロールの追従を生成") { p in
                guard let loc = ClipEditing.locate(id, in: p) else { return }
                var clip = p.tracks[loc.track].clips[loc.index]
                var cam = clip.pseudoCamera ?? pc
                cam.keyframes = keys
                cam.subjectRect = TrackRect(startRect)
                clip.pseudoCamera = cam.normalized
                p.tracks[loc.track].clips[loc.index] = clip
            }
            if let lostAt = track.lostAt {
                self.statusText = String(format: "擬似カメラロールの追従を生成しました（%.1f 秒で対象を見失ったため、そこから先は最後の位置で保持しています）", lostAt)
            } else {
                self.statusText = "擬似カメラロールの追従を生成しました"
            }
        }
    }
}
