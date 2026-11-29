import SwiftUI
import MovieCutCore

/// クリップ ▸ 等間隔にクリップを並べる…
struct IntervalPlaceSheet: View {
    @ObservedObject var model: ProjectModel
    @State private var unit: MassPlacement.IntervalUnit = .seconds
    @State private var seconds = 0.5
    @State private var frames = 15
    @State private var markerEvery = 1
    @State private var beatsOnly = false
    @State private var count = 16
    @State private var pitchStep = 0

    private var clip: Clip? { model.intervalPlaceClipId.flatMap { model.clip($0) } }
    private var value: Double {
        switch unit {
        case .seconds: return seconds
        case .frames: return Double(frames)
        case .markers: return Double(markerEvery)
        }
    }
    private var plan: (steps: [PitchStep], truncated: Int)? {
        clip.map { MassPlacement.intervalPlan(clip: $0, in: model.project, value: value, unit: unit, count: count, beatsOnly: beatsOnly, pitchStep: Double(pitchStep)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("等間隔に並べる")).font(.headline)
            Text(L10n.t("選んだクリップを、一定の間隔で指定の個数だけ複製して並べます。元のクリップが 1 つ目になります（マーカーおきのときは、クリップの頭以降の最初のマーカー＝拍の位置から並べます）。間隔より長いぶんは短くなります。"))
                .font(.callout).foregroundStyle(.secondary)
            Picker(L10n.t("間隔の単位"), selection: $unit) {
                ForEach(MassPlacement.IntervalUnit.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            switch unit {
            case .seconds:
                LabeledStepperRow(label: String(format: L10n.t("間隔: %.2f 秒"), seconds),
                                  onIncrement: { seconds = min(60, (seconds * 100).rounded() / 100 + 0.05) },
                                  onDecrement: { seconds = max(MassPlacement.minSeconds, (seconds * 100).rounded() / 100 - 0.05) })
            case .frames:
                LabeledStepperRow(label: String(format: L10n.t("間隔: %d コマ"), frames),
                                  onIncrement: { frames = StepperValue.stepped(frames, by: 1, in: 1...600) },
                                  onDecrement: { frames = StepperValue.stepped(frames, by: -1, in: 1...600) })
            case .markers:
                LabeledStepperRow(label: String(format: L10n.t("マーカーを %d 個おきに使う"), markerEvery),
                                  onIncrement: { markerEvery = StepperValue.stepped(markerEvery, by: 1, in: 1...64) },
                                  onDecrement: { markerEvery = StepperValue.stepped(markerEvery, by: -1, in: 1...64) })
                Toggle(L10n.t("「ビート」のマーカーだけを使う"), isOn: $beatsOnly).toggleStyle(.checkbox)
            }
            LabeledStepperRow(label: String(format: L10n.t("個数: %d"), count),
                              onIncrement: { count = StepperValue.stepped(count, by: 1, in: 1...MassPlacement.maxCount) },
                              onDecrement: { count = StepperValue.stepped(count, by: -1, in: 1...MassPlacement.maxCount) })
            LabeledStepperRow(label: String(format: L10n.t("1 つごとの音程の変化: %@"), ScaleDuplicateSheet.semitoneText(pitchStep)),
                              onIncrement: { pitchStep = StepperValue.stepped(pitchStep, by: 1, in: -12...12) },
                              onDecrement: { pitchStep = StepperValue.stepped(pitchStep, by: -1, in: -12...12) })
            Group {
                if let plan {
                    if plan.steps.isEmpty {
                        Text(L10n.t("置ける位置がありません。")).foregroundStyle(.orange)
                    } else {
                        Text(String(format: L10n.t("%d 個を並べます"), plan.steps.count) + (plan.truncated > 0 ? String(format: L10n.t("（音程の範囲を超える %d 個は作りません）"), plan.truncated) : ""))
                    }
                }
            }.font(.callout)
            HStack {
                Spacer()
                Button(L10n.t("キャンセル")) { model.showIntervalPlaceSheet = false }.keyboardShortcut(.cancelAction)
                Button(L10n.t("並べる")) { commit() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(plan?.steps.isEmpty ?? true)
            }
        }
        .padding(20).frame(width: 460)
    }

    private func commit() {
        guard let id = model.intervalPlaceClipId else { return }
        if model.applyIntervalPlace(clipId: id, value: value, unit: unit, count: count, beatsOnly: beatsOnly, pitchStep: Double(pitchStep)) { model.showIntervalPlaceSheet = false }
    }
}

/// クリップ ▸ 選択クリップを複製して量産配置…
struct SequencePlaceSheet: View {
    @ObservedObject var model: ProjectModel
    @State private var random = false
    @State private var seed = 1
    @State private var count = 16
    @State private var fixLength = true
    @State private var length = 0.25
    @State private var spaced = false
    @State private var step = 0.5

    private var start: Double { model.currentTime }
    private var options: MassPlacement.SequenceOptions {
        MassPlacement.SequenceOptions(order: random ? .random(seed: UInt64(seed)) : .selection, count: count,
                                      length: fixLength ? length : nil, step: spaced ? step : nil)
    }
    private var materialCount: Int { MassPlacement.materials(in: model.project, clipIds: model.sequencePlaceClipIds).count }
    private var result: MassPlacement.SequenceResult? {
        MassPlacement.sequence(in: model.project, clipIds: model.sequencePlaceClipIds, start: start, options: options)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("複製して量産配置")).font(.headline)
            Text(String(format: L10n.t("選んだ %d 個のクリップを複製して、再生位置から並べます。元のクリップは動きません（動かして詰めるだけなら「選択クリップをつなげて並べる」）。個数が素材より多いときは繰り返します。"), materialCount))
                .font(.callout).foregroundStyle(.secondary)
            Toggle(L10n.t("ランダム順（1 周ごとに全素材を 1 回ずつ）"), isOn: $random).toggleStyle(.checkbox)
            if random {
                LabeledStepperRow(label: String(format: L10n.t("種: %d（同じ種なら同じ並び）"), seed),
                                  onIncrement: { seed = StepperValue.stepped(seed, by: 1, in: 0...999_999) },
                                  onDecrement: { seed = StepperValue.stepped(seed, by: -1, in: 0...999_999) })
            }
            LabeledStepperRow(label: String(format: L10n.t("個数: %d"), count),
                              onIncrement: { count = StepperValue.stepped(count, by: 1, in: 1...MassPlacement.maxCount) },
                              onDecrement: { count = StepperValue.stepped(count, by: -1, in: 1...MassPlacement.maxCount) })
            Toggle(L10n.t("長さをそろえる（トリム）"), isOn: $fixLength).toggleStyle(.checkbox)
            if fixLength {
                LabeledStepperRow(label: String(format: L10n.t("長さ: %.2f 秒（素材より長くはなりません）"), length),
                                  onIncrement: { length = min(60, (length * 100).rounded() / 100 + 0.05) },
                                  onDecrement: { length = max(MassPlacement.minSeconds, (length * 100).rounded() / 100 - 0.05) })
            }
            Toggle(L10n.t("等間隔にする（切ると、すき間なく続けて並べます）"), isOn: $spaced).toggleStyle(.checkbox)
            if spaced {
                LabeledStepperRow(label: String(format: L10n.t("間隔: %.2f 秒（頭から頭まで）"), step),
                                  onIncrement: { step = min(60, (step * 100).rounded() / 100 + 0.05) },
                                  onDecrement: { step = max(MassPlacement.minSeconds, (step * 100).rounded() / 100 - 0.05) })
            }
            Group {
                if let r = result {
                    Text(String(format: L10n.t("%d 個を並べます"), r.newIds.count) + (r.movedToOtherLayer > 0 ? String(format: L10n.t("（%d 個は元のレイヤーが塞がっているため別のレイヤー）"), r.movedToOtherLayer) : ""))
                } else {
                    Text(L10n.t("並べられません。")).foregroundStyle(.orange)
                }
            }.font(.callout)
            HStack {
                Spacer()
                Button(L10n.t("キャンセル")) { model.showSequencePlaceSheet = false }.keyboardShortcut(.cancelAction)
                Button(L10n.t("並べる")) { commit() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(result == nil)
            }
        }
        .padding(20).frame(width: 480)
    }

    private func commit() {
        if model.applySequencePlace(clipIds: model.sequencePlaceClipIds, start: start, options: options) { model.showSequencePlaceSheet = false }
    }
}
