import Foundation
import MovieCutCore

/// 3D カメラ解析(フェーズ1)の実行セッション(キャンセル旗)。追跡ループ(別スレッド)から読む。
final class CameraAnalysisSession: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelledFlag = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelledFlag }
    func cancel() { lock.lock(); cancelledFlag = true; lock.unlock() }
}

/// 3D カメラ解析(フェーズ1)の実行まわり。追跡・推定は MovieCutCore
/// (`CameraTrackAnalysis` / `CameraEstimator`)、ここは対象検証・非同期実行・
/// 進捗・結果適用・失敗の提示だけ。作法は `ProjectModel+Motion` /
/// `ProjectModel+ObjectTracking` と同じ(裏実行・再入ガード・Undo 適用)。
extension ProjectModel {
    /// 解析できる(映像クリップで、速度 1・逆再生でない。speed／reverse はフェーズ1対象外)。
    func canAnalyzeCamera(_ c: Clip) -> Bool {
        c.type == .video && c.src != nil && (c.speed ?? 1) == 1 && c.speedRamp == nil && !c.effectiveReverse
    }

    /// 解析を中止する(実行中でなければ何もしない)。
    func cancelCameraAnalysis() { cameraAnalysisSession?.cancel() }

    /// 選んだ映像クリップを 3D カメラ解析する。成功したら結果を 1 回の Undo で
    /// `cameraTrack3D` に保存する(既存の結果は上書き。再解析 = やり直しの作法)。
    func analyzeCameraTrack(clipId: String? = nil) {
        guard !isLocked, !isCameraAnalyzing, let id = clipId ?? selectedClipId, let c = clip(id) else { return }
        guard canAnalyzeCamera(c) else {
            errorTitle = L10n.t("3Dカメラ解析ができません")
            errorMessage = L10n.t("映像クリップを選んでください（速度が 1 でないクリップと逆再生のクリップは、フェーズ1では解析対象外です）。")
            return
        }
        let project = self.project
        let assets = self.assets
        let source = c
        let start = c.start, duration = c.duration
        let session = CameraAnalysisSession()
        cameraAnalysisSession = session
        isCameraAnalyzing = true
        cameraAnalysisProgress = 0
        Task { @MainActor [weak self] in
            // 推定まで裏で実行する(観測が多いと推定が重く、メインスレッドでは固まるため)
            let (outcome, estimation) = await Task.detached(priority: .userInitiated)
                { () -> (CameraAnalysisOutcome?, CameraEstimationResult?) in
                    let renderer = Renderer(project: project, assets: assets)
                    let outcome = CameraTrackAnalysis.run(
                        duration: duration, tracker: VisionPointTracker(),
                        frame: { t in renderer.trackingFrame(of: source, at: start + t) },
                        progress: { done, total in
                            // 進捗の通知は間引く(毎フレーム主スレッドへ投げない)
                            guard done == total || done % 15 == 0 else { return }
                            DispatchQueue.main.async { [weak self] in
                                if self?.cameraAnalysisSession === session {
                                    self?.cameraAnalysisProgress = Double(done) / Double(total)
                                }
                            }
                        },
                        shouldCancel: { session.isCancelled })
                    guard let outcome, outcome.stop == .completed || outcome.stop == .pointsExhausted else {
                        return (outcome, nil)
                    }
                    return (outcome, CameraEstimator.estimate(observations: outcome.observations,
                                                              intrinsics: CameraIntrinsics()))
                }.value
            guard let self else { return }
            self.isCameraAnalyzing = false
            self.cameraAnalysisProgress = nil
            self.cameraAnalysisSession = nil
            if session.isCancelled {
                self.statusText = L10n.t("3Dカメラ解析を中止しました")
                return
            }
            guard let outcome else { return }
            // 解析中にトリム・分割・移動などで対象クリップが変わっていたら、結果はずれるので捨てる
            guard !self.isLocked, self.clip(id) == source else {
                self.errorTitle = L10n.t("3Dカメラ解析ができませんでした")
                self.errorMessage = L10n.t("解析している間にクリップが変わったため、結果を適用しませんでした。もう一度実行してください。")
                return
            }
            switch outcome.stop {
            case .frameUnavailable:
                self.errorTitle = L10n.t("3Dカメラ解析ができませんでした")
                self.errorMessage = L10n.t("映像を読み込めませんでした")
                return
            case .insufficientSeeds:
                self.cameraAnalysisFailed(.insufficientFeatures)
                return
            case .completed, .pointsExhausted:
                break
            }
            guard let estimation else { return }
            switch estimation {
            case .success(let track, _):
                let applied = self.edit(L10n.t("3Dカメラ解析")) { p in
                    guard let loc = ClipEditing.locate(id, in: p) else { return }
                    p.tracks[loc.track].clips[loc.index].cameraTrack3D = track
                }
                if applied {
                    self.statusText = outcome.stop == .pointsExhausted
                        ? L10n.t("3Dカメラ解析が終わりました（途中で特徴点が無くなったため、そこまでの結果です）")
                        : L10n.t("3Dカメラ解析が終わりました")
                }
            case .failure(let reason):
                self.cameraAnalysisFailed(reason)
            }
        }
    }

    /// 解析結果を消す(1 回の Undo)。
    @discardableResult
    func clearCameraTrack(clipId: String? = nil) -> Bool {
        guard !isLocked, let id = clipId ?? selectedClipId, let c = clip(id), c.cameraTrack3D != nil else { return false }
        let cleared = edit(L10n.t("3Dカメラ解析の結果を消す")) { p in
            guard let loc = ClipEditing.locate(id, in: p) else { return }
            p.tracks[loc.track].clips[loc.index].cameraTrack3D = nil
        }
        guard cleared else { return false }
        statusText = L10n.t("3Dカメラ解析の結果を消しました")
        return true
    }

    /// 推定の失敗分類を利用者向けの提示文に対応づける(設計 round18 §6)。
    private func cameraAnalysisFailed(_ reason: CameraEstimationFailure) {
        errorTitle = L10n.t("3Dカメラ解析ができませんでした")
        switch reason {
        case .insufficientFeatures: errorMessage = L10n.t("特徴が少ない映像です")
        case .insufficientBaseline: errorMessage = L10n.t("カメラの移動が少ないため3D解析できません")
        case .planarDegenerate: errorMessage = L10n.t("平らな場面のため3D解析が不安定です")
        case .tooManyMovingSubjects: errorMessage = L10n.t("動く被写体が多いため解析できません")
        case .qualityInsufficient: errorMessage = L10n.t("解析の精度が不足しています")
        }
    }
}
