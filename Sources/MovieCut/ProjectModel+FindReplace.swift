import Foundation
import MovieCutCore

/// 編集 ▸ 検索と置換…(テロップとセリフの一括置換)。計算は MovieCutCore(TextSearch)に任せ、ここは
/// セリフの音声の作り直し・Undo(全体で 1 回)・状態表示だけ。一致が無い・何も変わらないときは Undo に積まない。
/// 対象は読み上げ文・本文(`text`)、字幕文(`subtitleText`)、台本(`scriptText`、選択だけの置換では対象外)。
/// 字幕文と台本の変更では音声を作り直さない(読み上げ文が変わったボイスだけ作り直す)。
extension ProjectModel {
    static let findReplaceUndoName = "検索と置換"

    /// 検索の対象: 選んでいるクリップだけにするなら選択の集合、そうでなければ nil(全体)。
    func findScope(selectionOnly: Bool) -> Set<String>? { selectionOnly ? selectedClipIDs : nil }

    /// シートの一致数の表示用。何も変えない。全体のときは台本の一致も数える。
    func findTextMatchCount(_ query: String, selectionOnly: Bool, options: TextSearch.Options) -> Int {
        let scope = findScope(selectionOnly: selectionOnly)
        let searched = projectWithCurrentScript()
        var n = TextSearch.matches(query, in: searched, scope: scope, options: options).count
        if scope == nil { n += TextSearch.scriptMatches(query, in: searched, options: options) }
        return n
    }

    /// 台本は `project.scriptText`(開いたときの値のまま古くなる)ではなくモデルの現在の台本(`scriptText`)を対象にするため、差し替えた写し。
    private func projectWithCurrentScript() -> Project {
        var p = project
        p.scriptText = scriptText
        return p
    }

    /// 編集 ▸ 検索と置換…(書き出し中・音声生成中は開かない)。
    func openFindReplace() {
        guard !isLocked else { return }
        showFindSheet = true
    }

    /// 全部置き換える。読み上げ文が変わったセリフは音声を作り直す(セリフの編集と同じ作り方)。全体で Undo は 1 回。
    /// 1 つでも音声を作れなければ何も変えない。置き換えた数(台本分を含む)を返す。
    @discardableResult
    func replaceAllText(_ query: String, with replacement: String, options: TextSearch.Options, selectionOnly: Bool) async -> Int {
        guard !isLocked, !query.isEmpty else { return 0 }
        let r = TextSearch.replaceAll(query, with: replacement, in: projectWithCurrentScript(), scope: findScope(selectionOnly: selectionOnly), options: options)
        guard !r.changes.isEmpty || r.scriptCount > 0 else {
            if r.lockedMatches > 0 {
                statusText = "ロックされたレイヤーの \(r.lockedMatches) 箇所は変えていません"
            } else {
                statusText = r.skippedEmptyVoices > 0 ? "空になるセリフがあるため、変えませんでした" : "一致する文字はありません"
            }
            return 0
        }
        flushCoalesced()
        playback.pause()
        // 音声を作り直すのは、読み上げ文が変わったボイスだけ(字幕文だけの変更は作り直さない)。同じクリップは 1 回だけ。
        var voiceIds: [String] = []
        for ch in r.changes where ch.isVoice && !voiceIds.contains(ch.clipId) { voiceIds.append(ch.clipId) }
        let voiceCount = voiceIds.count
        busyMessage = voiceCount > 0 ? "音声を作っています 0/\(voiceCount)" : "置き換えています"
        defer { busyMessage = nil }
        var updated: [String: Clip] = [:]
        var provider: VoiceProvider?
        if voiceCount > 0 {
            provider = ProgressVoiceProvider(inner: voiceProviderFactory(r.project), total: voiceCount) { [weak self] msg in
                Task { @MainActor in self?.busyMessage = msg }
            }
        }
        var doneIds = Set<String>()
        for ch in r.changes where !doneIds.contains(ch.clipId) {
            doneIds.insert(ch.clipId)
            guard let loc = ClipEditing.locate(ch.clipId, in: r.project) else { continue }
            var c = r.project.tracks[loc.track].clips[loc.index]
            if voiceIds.contains(ch.clipId), let provider {
                do {
                    try await ScriptTimeline.regenerateVoice(clip: &c, project: r.project, provider: provider)
                } catch {
                    errorTitle = "音声を作れませんでした"
                    errorMessage = error.localizedDescription
                    return 0
                }
            }
            updated[ch.clipId] = c
        }
        let newScript = r.project.scriptText
        // クリップに実際の変更があるときだけ edit(= Undo 項目)を作る。台本だけ一致のときは Undo しても何も戻らない項目を積まない。
        let hasClipChange = updated.contains { id, c in
            guard let l = ClipEditing.locate(id, in: project) else { return false }
            return project.tracks[l.track].clips[l.index] != c
        }
        if hasClipChange {
            let ok = edit(Self.findReplaceUndoName) { p in
                for (id, c) in updated {
                    if let l = ClipEditing.locate(id, in: p) { p.tracks[l.track].clips[l.index] = c }
                }
                _ = applyVoiceRipple(&p, changed: Set(voiceIds))
                // project 側の台本も一緒に書く(Undo 1回で project = クリップ＋台本が元に戻る)。
                // ただしモデルの scriptText(表示・保存の本体)は Undo で戻らない。台本を Undo 対象に含めるかは設計判断のため未対応。
                p.scriptText = newScript
            }
            // 複合クリップのロック等で断られたら、台本も変えず成功表示も出さない(理由の表示は edit が出している)。
            guard ok else { return 0 }
        }
        // 台本の正規の保持先はモデルの scriptText(→ mirror)。台本は Undo の対象外(Undo は project だけを戻す)ので、ここで直接書く。
        if scriptText != newScript { self.scriptText = newScript }
        let total = r.count + r.scriptCount
        var note = "\(total) 箇所を置き換えました"
        if voiceCount > 0 { note += "(セリフ \(voiceCount) 個は音声を作り直しました)" }
        if r.scriptCount > 0 { note += "(台本 \(r.scriptCount) 箇所を含む)" }
        if r.lockedMatches > 0 { note += "。ロックされたレイヤーの \(r.lockedMatches) 箇所は変えていません" }
        if r.skippedEmptyVoices > 0 { note += "。空になるセリフ \(r.skippedEmptyVoices) 個は変えていません" }
        statusText = note
        return total
    }
}
