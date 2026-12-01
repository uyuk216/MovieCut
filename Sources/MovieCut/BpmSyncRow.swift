import SwiftUI
import MovieCutCore

/// ディレイ/エコーの時間を「BPM + 音符」から換算して入れる行。保存するのは従来どおり秒だけ(換算は画面側)。
/// BPM は手入力。開いたとき、対象クリップのビート検出結果があれば初期値に入れる(手で直せる)。
/// ディレイ/エコーは速度変更後の音にかかるので、入れる値は「検出 BPM × クリップの速度」。
struct BpmSyncRow: View {
    let clip: Clip
    /// ディレイ/エコーの time の範囲(換算結果をここに収める)。
    let range: ClosedRange<Double>
    /// いまの time(秒。「反映済み」の見分け用)。
    let currentSeconds: Double
    let apply: (Double) -> Void

    @State private var bpmText = ""
    @State private var note = BpmSync.Note(.quarter)
    @State private var detecting = false
    @State private var detectNote: String?

    private var bpm: Double? { Double(bpmText.trimmingCharacters(in: .whitespaces)).flatMap { BpmSync.validBpm($0) } }
    private var result: BpmSync.DelayTime? { BpmSync.delaySeconds(bpm: bpm, note: note, range: range) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L10n.t("BPM")).foregroundStyle(.secondary)
                TextField("120", text: $bpmText)
                    .textFieldStyle(.roundedBorder).frame(width: 64)
                Button(detecting ? L10n.t("検出中…") : L10n.t("検出")) { Task { await detect() } }
                    .disabled(detecting || !BeatDetector.supports(clip))
                Spacer()
            }
            HStack(spacing: 6) {
                Picker(L10n.t("音符"), selection: $note) {
                    ForEach(BpmSync.Note.all, id: \.self) { Text(L10n.t($0.label)).tag($0) }
                }
                .labelsHidden().frame(width: 110)
                if let r = result {
                    Text(String(format: L10n.t("= %.3f 秒"), r.seconds)).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.t("時間に反映")) { if let r = result { apply(r.seconds) } }
                    .disabled(result == nil || abs((result?.seconds ?? 0) - currentSeconds) < 0.0005)
            }
            if bpm == nil, !bpmText.isEmpty {
                Text(String(format: L10n.t("BPM は %.0f〜%.0f で入れてください"), BpmSync.bpmRange.lowerBound, BpmSync.bpmRange.upperBound))
                    .font(MCDesign.Font.subheadline).foregroundStyle(.orange)
            } else if let r = result, r.clamped {
                Text(String(format: L10n.t("時間の範囲（%.2f〜%.0f 秒）に収めて %.3f 秒にします"), range.lowerBound, range.upperBound, r.seconds))
                    .font(MCDesign.Font.subheadline).foregroundStyle(.orange)
            }
            if let n = detectNote {
                Text(n).font(MCDesign.Font.subheadline).foregroundStyle(.secondary)
            }
        }
        .task(id: clip.id) { if bpmText.isEmpty { await detect() } }
    }

    /// クリップのビートを測って BPM 欄に入れる(重いので別のタスク。取れなければ空のまま、理由を出す)。
    private func detect() async {
        guard BeatDetector.supports(clip) else { return }
        detecting = true; defer { detecting = false }
        let c = clip
        let grid: BeatGrid? = await Task.detached(priority: .userInitiated) { BeatDetector.analyze(clip: c) }.value
        if let g = grid, let src = BpmSync.validBpm(g.bpm), let b = BpmSync.playbackBpm(sourceBpm: src, speed: c.effectiveSpeed) {
            bpmText = String(format: "%.1f", b)
            detectNote = abs(c.effectiveSpeed - 1) < 1e-9
                ? String(format: L10n.t("ビート検出: 約 %.1f BPM"), b)
                : String(format: L10n.t("ビート検出: 素材 約 %.1f BPM × 速度 ×%@ = 約 %.1f BPM（速度を反映した値）"), src, ClipTiming.formatSpeed(abs(c.effectiveSpeed)), b)
        } else {
            detectNote = L10n.t("ビートを検出できませんでした。BPM を手で入れてください")
        }
    }
}

/// 「BPM に合わせる」の開閉つき入れ物。開くまで中身(とビート検出)を作らない。
struct BpmSyncGroup: View {
    let clip: Clip
    let range: ClosedRange<Double>
    let currentSeconds: Double
    let apply: (Double) -> Void
    @State private var open = false

    var body: some View {
        DisclosureGroup(L10n.t("BPM に合わせる"), isExpanded: $open) {
            if open {
                BpmSyncRow(clip: clip, range: range, currentSeconds: currentSeconds, apply: apply).padding(.top, 4)
            }
        }
    }
}

/// 速度まわりの「BPM でテンポを合わせる」。素材 BPM(開くとビート検出の結果が入る。手で直せる)と目標 BPM から
/// 倍率 = 目標 ÷ 素材 を出して、既存の速度変更へ渡す。0.25〜4 の外は丸めて、丸めることを適用前から表示する。
struct TempoMatchGroup: View {
    @ObservedObject var model: ProjectModel
    let clip: Clip
    @State private var open = false

    var body: some View {
        DisclosureGroup(L10n.t("BPM でテンポを合わせる"), isExpanded: $open) {
            if open { TempoMatchRow(model: model, clip: clip).padding(.top, 4) }
        }
        .disabled(!BeatDetector.supports(clip))
        .help(L10n.t("速度ランプのあるクリップや、音の読めないクリップでは使えません"))
    }
}

private struct TempoMatchRow: View {
    @ObservedObject var model: ProjectModel
    let clip: Clip
    @State private var sourceText = ""
    @State private var targetText = ""
    @State private var detecting = false
    @State private var detectNote: String?

    private func parse(_ t: String) -> Double? { Double(t.trimmingCharacters(in: .whitespaces)).flatMap { BpmSync.validBpm($0) } }
    private var match: BpmSync.SpeedMatch? { BpmSync.speedRatio(sourceBpm: parse(sourceText), targetBpm: parse(targetText)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L10n.t("素材 BPM")).foregroundStyle(.secondary)
                TextField("120", text: $sourceText).textFieldStyle(.roundedBorder).frame(width: 64)
                Button(detecting ? L10n.t("検出中…") : L10n.t("検出")) { Task { await detect() } }.disabled(detecting)
                Spacer()
            }
            HStack(spacing: 6) {
                Text(L10n.t("目標 BPM")).foregroundStyle(.secondary)
                TextField("140", text: $targetText).textFieldStyle(.roundedBorder).frame(width: 64)
                if let m = match {
                    Text("→ ×" + ClipTiming.formatSpeed(m.ratio)).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.t("速度に反映")) { model.applyTempoMatch(sourceBpm: parse(sourceText), targetBpm: parse(targetText), clipId: clip.id) }
                    .disabled(match == nil || abs((match?.ratio ?? 0) - clip.effectiveSpeed) < 1e-9)
            }
            if let m = match, m.clamped {
                Text(String(format: L10n.t("倍率 ×%@ は範囲外のため、×%@ に丸めます（0.25〜4 倍）"), ClipTiming.formatSpeed(m.requested), ClipTiming.formatSpeed(m.ratio)))
                    .font(MCDesign.Font.subheadline).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else if (!sourceText.isEmpty && parse(sourceText) == nil) || (!targetText.isEmpty && parse(targetText) == nil) {
                Text(String(format: L10n.t("BPM は %.0f〜%.0f で入れてください"), BpmSync.bpmRange.lowerBound, BpmSync.bpmRange.upperBound))
                    .font(MCDesign.Font.subheadline).foregroundStyle(.orange)
            }
            if let n = detectNote { Text(n).font(MCDesign.Font.subheadline).foregroundStyle(.secondary) }
        }
        .task(id: clip.id) { if sourceText.isEmpty { await detect() } }
    }

    private func detect() async {
        guard BeatDetector.supports(clip) else { return }
        detecting = true; defer { detecting = false }
        let c = clip
        let grid: BeatGrid? = await Task.detached(priority: .userInitiated) { BeatDetector.analyze(clip: c) }.value
        if let g = grid, let b = BpmSync.validBpm(g.bpm) {
            sourceText = String(format: "%.1f", b)
            detectNote = String(format: L10n.t("ビート検出: 約 %.1f BPM（素材の速度 ×1 で測った値）"), b)
        } else {
            detectNote = L10n.t("ビートを検出できませんでした。素材の BPM を手で入れてください")
        }
    }
}
