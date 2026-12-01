import Foundation

/// 多言語の字幕レイヤー(第6波で追加)。
///
/// 字幕は「字幕」「字幕 2」…という名前のレイヤーの文字クリップで持つのが
/// 従来の形。ここでは各レイヤーに言語(`Track.language`、例 "ja" / "en")を
/// 付けられるようにし、言語ごとにキューを取り出して SRT / VTT で
/// 書き出せるようにする。ボイス由来の字幕(読み上げクリップの表示字幕)は
/// レイヤーの言語分けの対象外(従来どおり `SubtitleFile.cues(from:)` が扱う)。
public enum SubtitleTracks {
    /// 字幕レイヤーの情報。
    public struct Layer: Equatable, Sendable {
        public var trackIndex: Int
        public var name: String
        public var language: String?
    }

    /// 名前が字幕レイヤーのものを、レイヤーの順で返す。
    public static func layers(in project: Project) -> [Layer] {
        project.tracks.enumerated().compactMap { i, t in
            SubtitleFile.isSubtitleLayer(t.name) ? Layer(trackIndex: i, name: t.name, language: t.language) : nil
        }
    }

    /// プロジェクトにある字幕の言語(重複なし、レイヤーの順)。言語未設定のレイヤーは含めない。
    public static func languages(in project: Project) -> [String] {
        var out: [String] = []
        for layer in layers(in: project) {
            if let lang = layer.language, !lang.isEmpty, !out.contains(lang) { out.append(lang) }
        }
        return out
    }

    /// 指定レイヤーの文字クリップだけからキューを作る
    /// (`SubtitleFile.cues(from:)` の文字クリップ分の規則と同じ: 空は出さない、開始順)。
    public static func cues(in project: Project, trackIndex: Int) -> [SubtitleCue] {
        guard project.tracks.indices.contains(trackIndex) else { return [] }
        let track = project.tracks[trackIndex]
        var list: [SubtitleCue] = []
        for c in track.clips where c.type == .text && c.duration > 0 {
            let text = c.text ?? ""
            guard !text.isEmpty else { continue }
            list.append(SubtitleCue(start: c.start, end: c.start + c.duration, text: text, ruby: c.ruby))
        }
        return list.sorted { $0.start < $1.start }
    }

    /// 言語が一致する最初の字幕レイヤーを、指定の形式の文字列にする。
    /// 一致するレイヤーが無い・キューが空なら nil。
    public static func export(project: Project, language: String, format: SubtitleFormat) -> String? {
        guard let layer = layers(in: project).first(where: { $0.language == language }) else { return nil }
        let list = cues(in: project, trackIndex: layer.trackIndex)
        guard !list.isEmpty else { return nil }
        return SubtitleFile.format(list, as: format)
    }
}
