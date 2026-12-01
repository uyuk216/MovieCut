// MARK: - AAF(Advanced Authoring Format)書き出しの計画(モデル＋写像＋検証)
//
// AAF 本体はバイナリ形式(KLV／構造化ストレージ)のため、この版では
// バイナリの読み書きは作らない。モデル(`AafTimeline`)＋Project からの
// 写像(`AafExporter.plan`)＋検証(`AafTimeline.validate`)までを仮コードとし、
// 実ファイルの読み書き検証は統合時に行う。その際はこの plan を入力にして
// バイナリ書き出しを実装し、Premiere／DaVinci Resolve 等で開けることを確認する。
// plan 自体は JSON で出せる形にしておく(中身の点検・往復テスト用)。
//
// 対応範囲:映像・音声クリップの配置(トラック・開始・長さ・素材参照・速度・逆再生)、マーカー。
// AAF で表せないもの(文字・複合・シーン等のクリップ、トランジション・エフェクト・
// キーフレーム等)は落とした理由つきで報告する(OTIO 書き出しと同じ作法)。

import Foundation

/// AAF のタイムコード(フレーム単位)。dropFrame はこの版では記録のみ。
public struct AafTimecode: Codable, Equatable {
    public var fps: Double
    public var frames: Int
    public var dropFrame: Bool
    public init(fps: Double, frames: Int, dropFrame: Bool = false) {
        self.fps = fps
        self.frames = frames
        self.dropFrame = dropFrame
    }

    public init(seconds: Double, fps: Double, dropFrame: Bool = false) {
        self.init(fps: fps, frames: AafTimecode.frames(seconds: seconds, fps: fps), dropFrame: dropFrame)
    }

    public static func frames(seconds: Double, fps: Double) -> Int {
        guard seconds.isFinite, fps.isFinite, fps > 0 else { return 0 }
        return max(0, Int((seconds * fps).rounded()))
    }

    public var seconds: Double { fps > 0 ? Double(frames) / fps : 0 }

    /// HH:MM:SS:FF(ドロップフレームは `;` 区切り)。
    public var string: String {
        let totalSeconds = frames / max(1, Int(fps.rounded()))
        let ff = frames % max(1, Int(fps.rounded()))
        let hh = totalSeconds / 3600
        let mm = (totalSeconds % 3600) / 60
        let ss = totalSeconds % 60
        let sep = dropFrame ? ";" : ":"
        return String(format: "%02d:%02d:%02d%@%02d", hh, mm, ss, sep, ff)
    }
}

/// AAF の素材(Master Mob にあたるもの)。1 ファイル＝1 mob。
public struct AafSourceMob: Codable, Equatable {
    public var id: String
    public var filePath: String
    public var kind: String
    public var sourceDurationFrames: Int?
    public init(id: String, filePath: String, kind: String, sourceDurationFrames: Int? = nil) {
        self.id = id
        self.filePath = filePath
        self.kind = kind
        self.sourceDurationFrames = sourceDurationFrames
    }
}

/// AAF タイムライン上のクリップ(Composition Mob の Segment にあたるもの)。
public struct AafTimelineClip: Codable, Equatable {
    public var id: String
    public var name: String
    public var sourceMobId: String
    public var startFrames: Int
    public var durationFrames: Int
    public var sourceStartFrames: Int
    public var speed: Double
    public var reversed: Bool
    public init(id: String, name: String, sourceMobId: String, startFrames: Int, durationFrames: Int,
                sourceStartFrames: Int, speed: Double = 1, reversed: Bool = false) {
        self.id = id
        self.name = name
        self.sourceMobId = sourceMobId
        self.startFrames = startFrames
        self.durationFrames = durationFrames
        self.sourceStartFrames = sourceStartFrames
        self.speed = speed
        self.reversed = reversed
    }
}

/// AAF のトラック(直列。重なるクリップは別トラックへ分ける)。
public struct AafTrack: Codable, Equatable {
    public var name: String
    public var kind: String
    public var enabled: Bool
    public var clips: [AafTimelineClip]
    public init(name: String, kind: String, enabled: Bool, clips: [AafTimelineClip] = []) {
        self.name = name
        self.kind = kind
        self.enabled = enabled
        self.clips = clips
    }
}

/// AAF のマーカー。
public struct AafMarker: Codable, Equatable {
    public var name: String
    public var frames: Int
    public init(name: String, frames: Int) {
        self.name = name
        self.frames = frames
    }
}

/// AAF 書き出しの計画(バイナリ書き出しへの入力。JSON で出せる)。
public struct AafTimeline: Codable, Equatable {
    public var name: String
    public var fps: Double
    public var width: Int
    public var height: Int
    public var tracks: [AafTrack]
    public var markers: [AafMarker]
    public var sourceMobs: [AafSourceMob]
    public init(name: String, fps: Double, width: Int, height: Int,
                tracks: [AafTrack] = [], markers: [AafMarker] = [], sourceMobs: [AafSourceMob] = []) {
        self.name = name
        self.fps = fps
        self.width = width
        self.height = height
        self.tracks = tracks
        self.markers = markers
        self.sourceMobs = sourceMobs
    }

    public func toJSONData() -> Data? {
        try? JSONEncoder().encode(self)
    }

    public static func fromJSONData(_ data: Data) -> AafTimeline? {
        try? JSONDecoder().decode(AafTimeline.self, from: data)
    }

    /// 計画の検証。問題があれば文字列で返す(無ければ空)。
    public func validate() -> [String] {
        var issues: [String] = []
        if !fps.isFinite || fps < 1 || fps > 240 {
            issues.append("fps が範囲外です(\(fps))")
        }
        let mobIds = Set(sourceMobs.map { $0.id })
        for track in tracks {
            var cursor = 0
            for clip in track.clips.sorted(by: { $0.startFrames < $1.startFrames }) {
                if clip.startFrames < 0 { issues.append("クリップ「\(clip.name)」の開始が負です") }
                if clip.durationFrames < 1 { issues.append("クリップ「\(clip.name)」の長さが 1 フレーム未満です") }
                if clip.startFrames < cursor {
                    issues.append("トラック「\(track.name)」でクリップ「\(clip.name)」が前のクリップと重なっています")
                }
                cursor = max(cursor, clip.startFrames + clip.durationFrames)
                if !mobIds.contains(clip.sourceMobId) {
                    issues.append("クリップ「\(clip.name)」の素材 mob が見つかりません")
                }
                if let mob = sourceMobs.first(where: { $0.id == clip.sourceMobId }),
                   let srcDur = mob.sourceDurationFrames,
                   clip.sourceStartFrames + clip.durationFrames > srcDur {
                    issues.append("クリップ「\(clip.name)」が素材の長さを超えています")
                }
                if !clip.speed.isFinite || clip.speed <= 0 {
                    issues.append("クリップ「\(clip.name)」の速度が不正です")
                }
            }
        }
        return issues
    }
}

// MARK: - 写像

public enum AafExporter {

    /// 書けなかったクリップ。
    public struct Dropped: Equatable {
        public var label: String
        public var reason: String
        public init(label: String, reason: String) { self.label = label; self.reason = reason }
    }

    public struct Report: Equatable {
        /// 書けたクリップ数。
        public var clipCount: Int = 0
        /// 書けなかったクリップ。
        public var dropped: [Dropped] = []
        /// クリップは書いたが、AAF に表せず落ちた機能の件数。
        public var droppedFeatures: [String: Int] = [:]
        public var notes: [String] = []
        public init() {}
        public var hasLoss: Bool { !dropped.isEmpty || !droppedFeatures.isEmpty }
        public var summaryLines: [String] {
            var lines: [String] = ["書き出し: \(clipCount) クリップ"]
            for d in dropped { lines.append("書き出せませんでした \(d.label): \(d.reason)") }
            for (k, v) in droppedFeatures.sorted(by: { $0.key < $1.key }) {
                lines.append("AAF に表せず落ちた要素 \(k): \(v) 件")
            }
            for n in notes { lines.append("注記: \(n)") }
            return lines
        }
    }

    public struct Output {
        public var timeline: AafTimeline
        public var report: Report
        public init(timeline: AafTimeline, report: Report) {
            self.timeline = timeline
            self.report = report
        }
    }

    static func label(_ clip: Clip) -> String {
        if let src = clip.src, !src.isEmpty { return XmemlText.displayName(for: src) }
        if let t = clip.text, !t.isEmpty { return String(t.prefix(20)) }
        return "\(clip.type.rawValue) クリップ"
    }

    /// Project から AAF 書き出しの計画を作る。バイナリ自体は書かない。
    public static func plan(project: Project, name: String = "MovieCut") -> Output {
        var report = Report()
        var rate = project.fps
        if !rate.isFinite || rate < 1 || rate > 240 {
            report.notes.append("fps が範囲外のため 30fps として書き出しました")
            rate = 30
        }
        func frames(_ s: Double) -> Int { AafTimecode.frames(seconds: s, fps: rate) }

        var mobs: [AafSourceMob] = []
        var mobByPath: [String: AafSourceMob] = [:]
        func mob(for clip: Clip, kind: String) -> AafSourceMob? {
            guard let src = clip.src, !src.isEmpty else { return nil }
            if let m = mobByPath[src] { return m }
            let m = AafSourceMob(id: newId(), filePath: src, kind: kind,
                                 sourceDurationFrames: clip.srcDuration.map { frames($0) })
            mobs.append(m)
            mobByPath[src] = m
            return m
        }

        var aafTracks: [AafTrack] = []

        for (ti, track) in project.tracks.enumerated() {
            var visual: [Clip] = []
            var audio: [Clip] = []
            for clip in track.clips {
                if clip.type == .video || clip.type == .image { visual.append(clip) }
                else if clip.type == .audio { audio.append(clip) }
                else {
                    report.dropped.append(Dropped(label: label(clip),
                                                  reason: "AAF で表せないクリップ(\(clip.type.rawValue))のため書きません"))
                }
            }
            if !track.extra.isEmpty { report.droppedFeatures["トラック拡張情報", default: 0] += 1 }
            for (kind, clips) in [("Video", visual), ("Audio", audio)] where !clips.isEmpty {
                let sorted = clips.sorted { $0.start < $1.start }
                // 重なるクリップは別レーンに分ける(AAF のトラックは直列なので)。
                var lanes: [[Clip]] = []
                var laneEnd: [Int] = []
                for c in sorted {
                    guard c.start.isFinite, c.duration.isFinite, c.duration > 0 else {
                        report.dropped.append(Dropped(label: label(c),
                                                      reason: "時刻・長さが不正のため書きません"))
                        continue
                    }
                    let s = frames(c.start)
                    let d = max(1, frames(c.duration))
                    if let i = laneEnd.firstIndex(where: { $0 <= s }) {
                        lanes[i].append(c); laneEnd[i] = s + d
                    } else {
                        lanes.append([c]); laneEnd.append(s + d)
                    }
                }
                if lanes.count > 1 {
                    report.notes.append("トラック「\(track.name)」は重なるクリップがあるため、AAF では \(lanes.count) 本のトラックに分けました")
                }
                for (li, laneClips) in lanes.enumerated() {
                    var aafClips: [AafTimelineClip] = []
                    for clip in laneClips {
                        guard let m = mob(for: clip, kind: kind) else {
                            report.dropped.append(Dropped(label: label(clip),
                                                          reason: "素材ファイルが無いため書きません"))
                            continue
                        }
                        let speed = clip.speed ?? 1
                        if speed != 1 {
                            report.droppedFeatures["速度変更", default: 0] += 1
                        }
                        if clip.reverse == true {
                            report.droppedFeatures["逆再生", default: 0] += 1
                        }
                        if clip.transitionIn != nil || clip.transitionOut != nil {
                            report.droppedFeatures["トランジション", default: 0] += 1
                        }
                        if !clip.effects.isEmpty {
                            report.droppedFeatures["エフェクト", default: 0] += 1
                        }
                        if !clip.keyframes.isEmpty {
                            report.droppedFeatures["キーフレーム", default: 0] += 1
                        }
                        let s = max(0, frames(clip.start))
                        if clip.start < 0 {
                            report.notes.append("クリップ「\(label(clip))」の開始が負のため 0 に寄せました")
                        }
                        var sourceStart = frames(clip.offset)
                        var dur = max(1, frames(clip.duration))
                        // 素材の長さを超える部分は切り詰める(素材長が分かる場合のみ)。
                        if let srcDur = m.sourceDurationFrames, sourceStart + dur > srcDur {
                            let cut = max(1, srcDur - sourceStart)
                            if cut < dur {
                                report.droppedFeatures["素材の長さを超える部分", default: 0] += 1
                                dur = cut
                            }
                        }
                        if !speed.isFinite || speed <= 0 {
                            report.dropped.append(Dropped(label: label(clip),
                                                          reason: "速度が不正のため書きません"))
                            continue
                        }
                        aafClips.append(AafTimelineClip(id: newId(), name: label(clip), sourceMobId: m.id,
                                                        startFrames: s, durationFrames: dur,
                                                        sourceStartFrames: sourceStart,
                                                        speed: speed, reversed: clip.reverse == true))
                        report.clipCount += 1
                    }
                    let enabled = kind == "Video" ? !track.isHidden : !track.isMuted
                    let baseName = track.name.isEmpty ? "\(kind) \(ti + 1)" : track.name
                    let tname = li == 0 ? baseName : "\(baseName) (\(li + 1))"
                    aafTracks.append(AafTrack(name: tname, kind: kind, enabled: enabled, clips: aafClips))
                }
            }
            // 映像・音声のどちらも書けなかったトラックは、位置を保つため空のトラックで残す。
            if visual.isEmpty && audio.isEmpty {
                aafTracks.append(AafTrack(name: track.name.isEmpty ? "Video \(ti + 1)" : track.name,
                                          kind: "Video", enabled: !track.isHidden, clips: []))
            }
        }

        var markers: [AafMarker] = []
        for m in project.markers {
            markers.append(AafMarker(name: m.name, frames: frames(m.time)))
        }
        if !project.markers.isEmpty {
            report.notes.append("マーカー \(project.markers.count) 件をタイムラインのマーカーとして書きました")
        }

        let timeline = AafTimeline(name: name, fps: rate, width: project.width, height: project.height,
                                   tracks: aafTracks, markers: markers, sourceMobs: mobs)
        for issue in timeline.validate() {
            report.notes.append("検証: \(issue)")
        }
        return Output(timeline: timeline, report: report)
    }
}
