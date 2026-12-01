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

        for (i, track) in project.tracks.enumerated() {
            guard !track.clips.isEmpty, project.isAudible(track) else { continue }
            var solo = project
            for j in solo.tracks.indices {
                solo.tracks[j].solo = nil
                solo.tracks[j].muted = j == i ? nil : true
            }
            let caf = tmpDir.appendingPathComponent("stem-\(i).caf")
            let mix = try AudioMixer.mixdownDetailed(project: solo, to: caf, range: range, vst3Provider: vst3Provider)
            guard mix.sourceCount > 0 else { continue }
            let base = fileBaseName(for: track, index: i)
            var name = base
            var n = 2
            while usedNames.contains(name.lowercased()) { name = "\(base)-\(n)"; n += 1 }
            usedNames.insert(name.lowercased())
            let wav = folder.appendingPathComponent("\(name).wav")
            try convertToWav16(input: caf, output: wav)
            stems.append(Stem(trackIndex: i, trackName: track.name, file: wav, duration: mix.duration))
        }
        return stems
    }

    /// ファイル名に使える形へ整える(空・記号だけならレイヤー番号)。
    static func fileBaseName(for track: Track, index: Int) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let cleaned = track.name.components(separatedBy: invalid).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "レイヤー\(index + 1)" : cleaned
    }

    /// Float32 CAF(48kHz ステレオ)を 16bit WAV へ変換する。±1 で丸める。
    static func convertToWav16(input: URL, output: URL) throws {
        let inFile = try AVAudioFile(forReading: input)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: inFile.processingFormat.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        try? FileManager.default.removeItem(at: output)
        let outFile = try AVAudioFile(forWriting: output, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
        let inFmt = inFile.processingFormat
        let outFmt = outFile.processingFormat
        let chunk: AVAudioFrameCount = 16384
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: chunk),
              let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: chunk) else { return }
        while inFile.framePosition < inFile.length {
            let want = AVAudioFrameCount(min(Int64(chunk), inFile.length - inFile.framePosition))
            try inFile.read(into: inBuf, frameCount: want)
            let n = Int(inBuf.frameLength)
            guard n > 0, let src = inBuf.floatChannelData, let dst = outBuf.int16ChannelData else { break }
            outBuf.frameLength = AVAudioFrameCount(n)
            for ch in 0..<2 {
                for k in 0..<n {
                    let v = min(max(src[ch][k], -1), 1)
                    dst[0][k * 2 + ch] = Int16(v * 32767)
                }
            }
            try outFile.write(from: outBuf)
        }
    }
}
