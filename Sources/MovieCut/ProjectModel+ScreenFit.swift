import Foundation
import CoreGraphics
import MovieCutCore

/// 当てはめ(仕様12)の実行まわり。計算は MovieCutCore
/// (`VisionScreenFitProvider` / `ScreenFitTracking` / `ScreenFitEditing`)。
/// ここは非同期実行・進捗・キャンセル・Undo だけで、追跡と同じ実行枠
/// (`objectTrackingProgress` / `objectTrackingSession`)を使う(同時に1本)。
/// 検出はネイティブ(Vision)で完結する。外部AI補助は候補を出す口
/// (`ScreenFitCandidateProvider`)に後付けする想定で、ここでは何も外部へ送らない。
extension ProjectModel {
    /// 当てはめ先を持てる土台クリップか(映像・画像でファイルがある)。
    func canScreenFit(_ c: Clip) -> Bool {
        (c.type == .video || c.type == .image) && c.src != nil
    }

    /// 当てる素材の候補(土台より上のレイヤーにある映像・画像)。
    func screenFitMaterialClips(for base: Clip) -> [Clip] {
        guard let loc = ClipEditing.locate(base.id, in: project) else { return [] }
        var out: [Clip] = []
        for tr in project.tracks[(loc.track + 1)...] {
            out += tr.clips.filter { ($0.type == .video || $0.type == .image) && $0.src != nil && $0.id != base.id }
        }
        return out
    }

    // MARK: 自動検出

    /// 現在のコマから画面らしい四角形を候補として出す(ネイティブ検出)。
    func detectScreenFitCandidates(clipId: String? = nil) {
        guard !isLocked, objectTrackingProgress == nil,
              let id = clipId ?? selectedClipId, let base = clip(id), canScreenFit(base) else { return }
        let project = self.project, assets = self.assets, time = currentTime
        let session = ObjectTrackingSession()
        objectTrackingSession = session
        objectTrackingProgress = 0
        Task { @MainActor [weak self] in
            let candidates = await Task.detached(priority: .userInitiated) { () -> [ScreenFitCandidate] in
                let renderer = Renderer(project: project, assets: assets)
                guard let frame = renderer.trackingFrame(of: base, at: time) else { return [] }
                return VisionScreenFitProvider().candidates(in: frame)
            }.value
            guard let self else { return }
            self.objectTrackingProgress = nil
            self.objectTrackingSession = nil
            if session.isCancelled { self.statusText = "検出を中止しました"; return }
            self.screenFitCandidates = candidates
            self.screenFitCandidateClipId = base.id
            self.statusText = candidates.isEmpty
                ? "画面らしい四角形は見つかりませんでした。「当てはめ先を追加」で手動でも作れます"
                : "画面の候補を \(candidates.count) 件見つけました。選ぶと当てはめ先になります"
        }
    }

    func clearScreenFitCandidates() {
        screenFitCandidates = []
        screenFitContourCandidates = []
        screenFitFaceCandidates = []
        screenFitCandidateClipId = nil
    }

    /// 現在のコマから、辺・輪郭のある形を候補として出す(任意輪郭の自動認識)。
    func detectScreenFitContourCandidates(clipId: String? = nil) {
        guard !isLocked, objectTrackingProgress == nil,
              let id = clipId ?? selectedClipId, let base = clip(id), canScreenFit(base) else { return }
        let project = self.project, assets = self.assets, time = currentTime
        let session = ObjectTrackingSession()
        objectTrackingSession = session
        objectTrackingProgress = 0
        Task { @MainActor [weak self] in
            let candidates = await Task.detached(priority: .userInitiated) { () -> [ScreenFitContourCandidate] in
                let renderer = Renderer(project: project, assets: assets)
                guard let frame = renderer.trackingFrame(of: base, at: time) else { return [] }
                return VisionContourProvider().contourCandidates(in: frame)
            }.value
            guard let self else { return }
            self.objectTrackingProgress = nil
            self.objectTrackingSession = nil
            if session.isCancelled { self.statusText = "検出を中止しました"; return }
            self.screenFitCandidates = []
            self.screenFitFaceCandidates = []
            self.screenFitContourCandidates = candidates
            self.screenFitCandidateClipId = base.id
            self.statusText = candidates.isEmpty
                ? "形の輪郭は見つかりませんでした。「当てはめ先を追加」で手動でも作れます"
                : "形の候補を \(candidates.count) 件見つけました。選ぶと当てはめ先になります"
        }
    }

    /// 現在のコマから顔を候補として出す(顔トラッカー)。
    func detectScreenFitFaceCandidates(clipId: String? = nil) {
        guard !isLocked, objectTrackingProgress == nil,
              let id = clipId ?? selectedClipId, let base = clip(id), canScreenFit(base) else { return }
        let project = self.project, assets = self.assets, time = currentTime
        let session = ObjectTrackingSession()
        objectTrackingSession = session
        objectTrackingProgress = 0
        Task { @MainActor [weak self] in
            let candidates = await Task.detached(priority: .userInitiated) { () -> [ScreenFitFaceCandidate] in
                let renderer = Renderer(project: project, assets: assets)
                guard let frame = renderer.trackingFrame(of: base, at: time) else { return [] }
                return VisionFaceCandidateDetector().faceCandidates(in: frame)
            }.value
            guard let self else { return }
            self.objectTrackingProgress = nil
            self.objectTrackingSession = nil
            if session.isCancelled { self.statusText = "検出を中止しました"; return }
            self.screenFitCandidates = []
            self.screenFitContourCandidates = []
            self.screenFitFaceCandidates = candidates
            self.screenFitCandidateClipId = base.id
            self.statusText = candidates.isEmpty
                ? "顔は見つかりませんでした。顔がはっきり写るコマで試してください"
                : "顔の候補を \(candidates.count) 件見つけました。選ぶと当てはめ先になります"
        }
    }

    // MARK: 領域の追加・削除・更新

    /// 候補を選んで当てはめ先にし、そのまま前後へ追従させる。
    func addScreenFitRegion(candidate: ScreenFitCandidate, baseClipId: String) {
        guard let base = clip(baseClipId) else { return }
        let count = (base.screenFitRegions?.count ?? 0) + 1
        var region = ScreenFitEditing.newRegion(kind: .quad, name: "画面\(count)",
                                                at: currentTime - base.start,
                                                points: candidate.quad.corners,
                                                detectionSource: candidate.source)
        region.assignedClipId = suggestedMaterial(for: base)?.id
        appendScreenFitRegion(region, baseClipId: baseClipId)
        clearScreenFitCandidates()
        if region.trackingEnabled {
            runScreenFitTracking(baseClipId: baseClipId, regionId: region.id, fromCurrent: false)
        }
    }

    /// 輪郭候補を選んで当てはめ先にし、そのまま前後へ追従させる。
    func addScreenFitRegion(contourCandidate: ScreenFitContourCandidate, baseClipId: String) {
        guard let base = clip(baseClipId) else { return }
        let count = (base.screenFitRegions?.count ?? 0) + 1
        var region = ScreenFitEditing.newRegion(kind: .contour, name: "形\(count)",
                                                at: currentTime - base.start,
                                                points: contourCandidate.points,
                                                detectionSource: contourCandidate.source)
        region.assignedClipId = suggestedMaterial(for: base)?.id
        appendScreenFitRegion(region, baseClipId: baseClipId)
        clearScreenFitCandidates()
        if region.trackingEnabled {
            runScreenFitTracking(baseClipId: baseClipId, regionId: region.id, fromCurrent: false)
        }
    }

    /// 顔候補を選んで顔の当てはめ先にし、そのまま前後へ追従させる。
    func addScreenFitRegion(faceCandidate: ScreenFitFaceCandidate, baseClipId: String) {
        guard let base = clip(baseClipId) else { return }
        let count = (base.screenFitRegions?.count ?? 0) + 1
        var region = ScreenFitEditing.newRegion(kind: .quad, name: "顔\(count)",
                                                at: currentTime - base.start,
                                                points: faceCandidate.points,
                                                detectionSource: faceCandidate.source)
        region.anchorKind = "face"
        region.assignedClipId = suggestedMaterial(for: base)?.id
        appendScreenFitRegion(region, baseClipId: baseClipId)
        clearScreenFitCandidates()
        if region.trackingEnabled {
            runScreenFitTracking(baseClipId: baseClipId, regionId: region.id, fromCurrent: false)
        }
    }

    /// 手動で当てはめ先を追加する(中央の形から。ドラッグと数値で合わせる)。
    func addScreenFitRegion(kind: ScreenFitShapeKind, baseClipId: String) {
        guard let base = clip(baseClipId) else { return }
        let label: String
        switch kind {
        case .quad: label = "四角"
        case .polygon: label = "多角形"
        case .mesh: label = "メッシュ"
        case .ellipse: label = "丸"
        case .contour: label = "輪郭"
        }
        let count = (base.screenFitRegions?.count ?? 0) + 1
        var region = ScreenFitEditing.newRegion(kind: kind, name: "\(label)\(count)",
                                                at: currentTime - base.start,
                                                detectionSource: "manual")
        region.assignedClipId = suggestedMaterial(for: base)?.id
        appendScreenFitRegion(region, baseClipId: baseClipId)
    }

    private func appendScreenFitRegion(_ region: ScreenFitRegion, baseClipId: String) {
        setClipProperty({ clip in
            var regions = clip.screenFitRegions ?? []
            regions.append(region)
            clip.screenFitRegions = regions
        }, name: "当てはめ先を追加", clipId: baseClipId)
        screenFitSelectedRegionId = region.id
    }

    /// まだ割り当てられていない、上のレイヤーの素材を1つ提案する。
    private func suggestedMaterial(for base: Clip) -> Clip? {
        let assigned = Set(project.allClips.flatMap { ($0.screenFitRegions ?? []).compactMap { $0.assignedClipId } })
        return screenFitMaterialClips(for: base).first { !assigned.contains($0.id) }
    }

    func removeScreenFitRegion(baseClipId: String, regionId: String) {
        setClipProperty({ clip in
            var regions = (clip.screenFitRegions ?? []).filter { $0.id != regionId }
            clip.screenFitRegions = regions.isEmpty ? nil : regions
        }, name: "当てはめ先を削除", clipId: baseClipId)
        if screenFitSelectedRegionId == regionId { screenFitSelectedRegionId = nil }
    }

    /// 領域の値を1回の Undo で書き換える。
    func updateScreenFitRegion(baseClipId: String, regionId: String, name: String,
                               _ change: (inout ScreenFitRegion) -> Void) {
        setClipProperty({ clip in
            guard var regions = clip.screenFitRegions,
                  let i = regions.firstIndex(where: { $0.id == regionId }) else { return }
            change(&regions[i])
            regions[i] = regions[i].normalized
            clip.screenFitRegions = regions
        }, name: name, clipId: baseClipId)
    }

    // MARK: 追従

    /// 領域の形を土台映像に追従させる。fromCurrent が true なら現在位置から先だけ
    /// やり直す(「ここから再追従」)。false なら現在の形を基準に前後両方向。
    func runScreenFitTracking(baseClipId: String, regionId: String, fromCurrent: Bool) {
        guard !isLocked, objectTrackingProgress == nil,
              let base = clip(baseClipId),
              let region = base.screenFitRegions?.first(where: { $0.id == regionId }) else { return }
        let anchor = min(max(currentTime - base.start, 0), base.duration)
        guard let startPoints = region.shapePoints(at: anchor) else { return }
        let project = self.project, assets = self.assets
        let session = ObjectTrackingSession()
        objectTrackingSession = session
        objectTrackingProgress = 0
        Task { @MainActor [weak self] in
            let run = await Task.detached(priority: .userInitiated) { () -> ScreenFitTracking.Run? in
                let renderer = Renderer(project: project, assets: assets)
                let frame: (Double) -> CGImage? = { t in renderer.trackingFrame(of: base, at: base.start + t) }
                let progress: (Double) -> Void = { p in
                    DispatchQueue.main.async { [weak self] in
                        if self?.objectTrackingSession === session { self?.objectTrackingProgress = p }
                    }
                }
                if region.isFace {
                    // 顔は再検出+点追従の併用(見失い後の再検出もここから)
                    if fromCurrent {
                        return ScreenFitTracking.collectFaceForward(
                            duration: base.duration, from: anchor, startPoints: startPoints,
                            smoothness: region.trackingSmoothnessOrDefault,
                            frame: frame, progress: progress, shouldCancel: { session.isCancelled })
                    }
                    return ScreenFitTracking.collectFace(
                        duration: base.duration, anchorTime: anchor, startPoints: startPoints,
                        smoothness: region.trackingSmoothnessOrDefault,
                        frame: frame, progress: progress, shouldCancel: { session.isCancelled })
                }
                if fromCurrent {
                    return ScreenFitTracking.collectForward(
                        duration: base.duration, from: anchor, startPoints: startPoints,
                        shapeKind: region.shapeKind, smoothness: region.trackingSmoothnessOrDefault,
                        frame: frame, progress: progress, shouldCancel: { session.isCancelled })
                }
                return ScreenFitTracking.collect(
                    duration: base.duration, anchorTime: anchor, startPoints: startPoints,
                    shapeKind: region.shapeKind, smoothness: region.trackingSmoothnessOrDefault,
                    frame: frame, progress: progress, shouldCancel: { session.isCancelled })
            }.value
            guard let self else { return }
            self.objectTrackingProgress = nil
            self.objectTrackingSession = nil
            if session.isCancelled { self.statusText = "追従を中止しました"; return }
            guard let run, !run.samples.isEmpty else {
                self.errorTitle = "追従できませんでした"
                self.errorMessage = "形を追えませんでした。四隅を手で合わせてから「ここから再追従」を試してください。"
                return
            }
            guard self.clip(base.id) == base else {
                self.errorTitle = "追従できませんでした"
                self.errorMessage = "追従している間にクリップが変わったため、結果を適用しませんでした。もう一度実行してください。"
                return
            }
            self.updateScreenFitRegion(baseClipId: base.id, regionId: region.id,
                                       name: fromCurrent ? "ここから再追従" : "当てはめ先を追従") { r in
                r = ScreenFitEditing.applyingTracking(r, samples: run.samples,
                                                      from: fromCurrent ? anchor : 0,
                                                      lostAt: run.lostAt)
            }
            if let lostAt = run.lostAt {
                self.statusText = String(format: L10n.t("追従しました（%.1f 秒で見失ったため、そこからは最後の形で止めます）"), lostAt)
            } else {
                self.statusText = "追従しました"
            }
        }
    }
}
