import Foundation
import AVFoundation

/// ステム書き出し(第6波で追加): レイヤー(トラック)ごとに分けた音声を
/// WAV(16bit / 48kHz / ステレオ)で書き出す。DAW へ渡して混ぜ直す用途。
///
/// やり方: プロジェクトの写しで対象以外のレイヤーをミュートし、通常の
/// ミックスダウンを通す(クリップの効果・音量・パン・フェードはそのまま効く)。
/// 音の出ないレイヤー(クリップが無い、ミュート中、書き出せる音源が無い)は飛ばす。
public enum StemExport {
    public struct Stem: Equatable, Sendable {
        public var trackIndex: Int
        public var trackName: String
        public var file: URL
        public var duration: Double
    }

    public enum StemError: Error {
        case cannotCreateFolder(URL, underlying: Error)
    }

    /// フォルダへレイヤーごとの WAV を書く。戻り値は書けた分だけ(レイヤーの順)。
    public static func exportStems(project: Project, to folder: URL, range: ExportRange? = nil,
                                   vst3Provider: (any AudioEffectProviding)? = nil) throws -> [Stem] {
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { throw StemError.cannotCreateFolder(folder, underlying: error) }

        var usedNames: Set<String> = []
        var stems: [Stem] = []
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("moviecut-stems-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // ダッキングの声の区間は元のプロジェクトで数える(他レイヤーを消音した写しで数えると
        // 声のレイヤーが消えて、BGM のステムが下がらなくなる)。
        let voiceSpans = Ducking.voiceSpans(in: project)
        for (i, track) in project.tracks.enumerated() {
            guard !track.clips.isEmpty, project.isAudible(track) else { continue }
            var solo = project
            for j in solo.tracks.indices {
                solo.tracks[j].solo = nil
                solo.tracks[j].muted = j == i ? nil : true
            }
            let caf = tmpDir.appendingPathComponent("stem-\(i).caf")
            let mix = try AudioMixer.mixdownDetailed(project: solo, to: caf, range: range, vst3Provider: vst3Provider, voiceSpansOverride: voiceSpans)
            guard mix.sourceCount > 0 else { continue }
            let base = fileBaseName(for: track, index: i)
            var name = base
            var n = 2
            while usedNames.contains(name.lowercased()) { name = "\(base)-\(n)"; n += 1 }
            usedNames.insert(name.lowercased())
            let wav = folder.appendingPathComponent("\(name).wav")
            try convertAndPlace(input: caf, output: wav)
            stems.append(Stem(trackIndex: i, trackName: track.name, file: wav, duration: mix.duration))
        }
        return stems
    }

    /// 変換は同じフォルダの .part へ書いてから原子的に置く(BC4-10)。
    /// 最終パスへ直接変換すると、変換の失敗で前回の正常なステムが消えてしまう
    /// (convertToWav16 は書き始めに既存の output を消す)。PngWav 側の流儀に揃える。
    /// 変換器は差し替え可能にしてある(テストで「書き始めてから失敗する変換」を再現するため)。
    static func convertAndPlace(input: URL, output: URL,
                                convert: (URL, URL) throws -> Void = { try WavFileWriter.convertToWav16(input: $0, output: $1) }) throws {
        let part = output.deletingLastPathComponent()
            .appendingPathComponent(".moviecut-\(UUID().uuidString).wav.part")
        do {
            try convert(input, part)
            try AtomicReplace.place(part, at: output)
        } catch {
            try? FileManager.default.removeItem(at: part)
            throw error
        }
    }

    /// ファイル名に使える形へ整える(空・記号だけならレイヤー番号)。
    static func fileBaseName(for track: Track, index: Int) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let cleaned = track.name.components(separatedBy: invalid).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "レイヤー\(index + 1)" : cleaned
    }
}
