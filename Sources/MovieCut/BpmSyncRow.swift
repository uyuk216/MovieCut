import SwiftUI
import MovieCutCore

/// ディレイ/エコーの時間を「BPM + 音符」から換算して入れる行。保存するのは従来どおり秒だけ(換算は画面側)。
/// BPM は手入力。開いたとき、対象クリップのビート検出結果があれば初期値に入れる(手で直せる)。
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
        if let g = grid, let b = BpmSync.validBpm(g.bpm) {
            bpmText = String(format: "%.1f", b)
            detectNote = String(format: L10n.t("ビート検出: 約 %.1f BPM"), b)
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
