import AppKit
import MovieCutCore

/// 第6波: 多言語の字幕レイヤー(レイヤーの言語と、言語別の書き出し)。ロジックは Core の `SubtitleTracks`。
extension ProjectModel {
    /// レイヤーの言語を付ける・外す(nil で外す)。1 回の Undo。
    @discardableResult
    func setLayerLanguage(_ index: Int, _ language: String?) -> Bool {
        guard !isLocked, let p = SubtitleTracks.setLanguage(in: project, index: index, language: language) else { return false }
        return edit(language == nil ? "レイヤーの言語を外す" : "レイヤーの言語を設定") { $0 = p }
    }
}
