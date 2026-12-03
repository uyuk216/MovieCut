import SwiftUI
import MovieCutCore

/// 出力 ▸ トラックミキサー…: レイヤーごとの音量フェーダー・パン・ミュート・ソロ。全レイヤーを並べる(映像レイヤーの音量は動画クリップの音に効く)。
/// スライダーのドラッグは `beginGesture` 〜 `commitGesture` で 1 回の Undo にまとまる。
struct TrackMixerSheet: View {
    @ObservedObject var model: ProjectModel

    var body: some View {
        VStack(alignment: .leading, spacing: MCDesign.Spacing.m) {
            Text(L10n.t("トラックミキサー")).font(MCDesign.Font.title3.bold())
            Text(L10n.t("レイヤーごとの音量とパンを調整します。クリップ自身の音量・パンに掛け合わされます。"))
                .font(MCDesign.Font.callout).foregroundStyle(MCDesign.Color.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
            if model.project.tracks.isEmpty {
                InspectorGuideCard(symbol: "slider.vertical.3", heading: L10n.t("レイヤーがありません"), message: L10n.t("レイヤーを足すとミキサーに並びます。"))
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
            } else {
                ScrollView {
                    VStack(spacing: MCDesign.Spacing.s) {
                        ForEach(Array(model.project.tracks.enumerated()), id: \.offset) { i, track in
                            row(i, track)
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: MCDesign.Spacing.m) {
                    busSection
                    Divider()
                    finishingSection
                }
            }
            .frame(maxHeight: 240)
            HStack {
                Spacer()
                Button(L10n.t("閉じる")) { model.showTrackMixerSheet = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(MCDesign.Spacing.xl)
        .frame(width: 600)
    }

    private func row(_ i: Int, _ track: Track) -> some View {
        let mix = TrackMix.of(track)
        return VStack(alignment: .leading, spacing: MCDesign.Spacing.xs) {
            HStack(spacing: MCDesign.Spacing.s) {
                Text(track.name).font(MCDesign.Font.calloutSemibold).lineLimit(1)
                Spacer()
                Toggle(L10n.t("ミュート"), isOn: Binding(get: { track.isMuted }, set: { _ in model.toggleTrackMuted(i) }))
                    .toggleStyle(.button).controlSize(.small)
                    .accessibilityIdentifier("track-mixer-mute-\(i)")
                Toggle(L10n.t("ソロ"), isOn: Binding(get: { track.isSolo }, set: { _ in model.toggleTrackSolo(i) }))
                    .toggleStyle(.button).controlSize(.small)
                    .accessibilityIdentifier("track-mixer-solo-\(i)")
                Button(L10n.t("リセット")) { model.resetTrackMix(i) }
                    .controlSize(.small)
                    .disabled(!track.hasTrackMix && !track.isMuted && !track.isSolo)
                    .accessibilityIdentifier("track-mixer-reset-\(i)")
            }
            slider(L10n.t("音量"), value: mix.gain, range: 0...2, text: Self.dbText(mix.gain),
                   undo: ProjectModel.trackVolumeUndoName, live: { model.liveTrackVolume(i, $0) })
            slider(L10n.t("パン"), value: mix.pan, range: -1...1, text: Self.panText(mix.pan),
                   undo: ProjectModel.trackPanUndoName, live: { model.liveTrackPan(i, $0) })
            if !model.project.mixerBuses.isEmpty { routing(i, track) }
        }
        .padding(MCDesign.Spacing.s)
        .background(MCDesign.Color.control, in: RoundedRectangle(cornerRadius: MCDesign.Radius.control))
        .opacity(track.isMuted ? 0.6 : 1)
    }

    private func slider(_ label: String, value: Double, range: ClosedRange<Double>, text: String,
                        undo: String, live: @escaping (Double) -> Void) -> some View {
        HStack(spacing: MCDesign.Spacing.s) {
            Text(label).font(MCDesign.Font.callout).foregroundStyle(MCDesign.Color.secondaryLabel).frame(width: 40, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { live($0) }), in: range) { editing in
                if editing { model.beginGesture() } else { model.commitGesture(undo) }
            }
            .controlSize(.small)
            Text(text).font(MCDesign.Font.monospaced(11)).foregroundStyle(MCDesign.Color.secondaryLabel)
                .frame(width: 64, alignment: .trailing)
        }
    }

    // MARK: バス・センド(第7波 配線)

    private func routing(_ i: Int, _ track: Track) -> some View {
        let buses = model.project.mixerBuses
        let outId = track.outputBusId ?? ""
        let known = buses.contains { $0.id == outId }
        return VStack(alignment: .leading, spacing: MCDesign.Spacing.xs) {
            HStack(spacing: MCDesign.Spacing.s) {
                Text(L10n.t("出力先")).font(MCDesign.Font.callout).foregroundStyle(MCDesign.Color.secondaryLabel).frame(width: 40, alignment: .leading)
                Picker("", selection: Binding(get: { known ? outId : "" }, set: { model.setTrackOutputBus(i, $0.isEmpty ? nil : $0) })) {
                    Text(L10n.t("マスター")).tag("")
                    ForEach(buses, id: \.id) { Text($0.name).tag($0.id) }
                }
                .labelsHidden().controlSize(.small).frame(width: 140)
                .accessibilityIdentifier("track-mixer-output-\(i)")
                Menu(L10n.t("センドを追加")) {
                    ForEach(buses.filter { b in !track.busSends.contains { $0.busId == b.id } }, id: \.id) { b in
                        Button(b.name) { model.addBusSend(i, to: b.id) }
                    }
                }
                .controlSize(.small).fixedSize()
                .disabled(buses.allSatisfy { b in track.busSends.contains { $0.busId == b.id } })
            }
            ForEach(track.busSends, id: \.busId) { send in
                if let bus = buses.first(where: { $0.id == send.busId }) {
                    HStack(spacing: MCDesign.Spacing.s) {
                        Text(String(format: L10n.t("→ %@"), bus.name)).font(MCDesign.Font.callout).frame(width: 90, alignment: .leading).lineLimit(1)
                        Slider(value: Binding(get: { send.levelOrDefault }, set: { model.liveSendLevel(i, busId: send.busId, $0) }), in: 0...2) { editing in
                            if editing { model.beginGesture() } else { model.commitGesture("センド量") }
                        }.controlSize(.small)
                        Text(Self.dbText(send.levelOrDefault)).font(MCDesign.Font.monospaced(11)).foregroundStyle(MCDesign.Color.secondaryLabel).frame(width: 64, alignment: .trailing)
                        Button { model.removeBusSend(i, busId: send.busId) } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var busSection: some View {
        VStack(alignment: .leading, spacing: MCDesign.Spacing.s) {
            HStack {
                Text(L10n.t("バス(サブミックス)")).font(MCDesign.Font.calloutSemibold)
                Spacer()
                Button(L10n.t("バスを追加")) { model.addMixerBus() }.controlSize(.small).accessibilityIdentifier("track-mixer-add-bus")
            }
            if model.project.mixerBuses.isEmpty {
                Text(L10n.t("バスを作ると、レイヤーの出力先やセンドに選べます。バスの音量・パンは、まとめた音に掛かります。"))
                    .font(MCDesign.Font.callout).foregroundStyle(MCDesign.Color.secondaryLabel).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.project.mixerBuses, id: \.id) { bus in
                VStack(alignment: .leading, spacing: MCDesign.Spacing.xs) {
                    HStack {
                        TextField(L10n.t("バス名"), text: Binding(get: { bus.name }, set: { model.renameMixerBus(bus.id, $0) })).textFieldStyle(.roundedBorder).frame(width: 200)
                        Spacer()
                        Button(L10n.t("削除")) { model.removeMixerBus(bus.id) }.controlSize(.small)
                    }
                    slider(L10n.t("音量"), value: bus.busGainOrDefault, range: 0...2, text: Self.dbText(bus.busGainOrDefault),
                           undo: ProjectModel.busUndoName, live: { model.liveBusGain(bus.id, $0) })
                    slider(L10n.t("パン"), value: bus.busPanOrDefault, range: -1...1, text: Self.panText(bus.busPanOrDefault),
                           undo: ProjectModel.busUndoName, live: { model.liveBusPan(bus.id, $0) })
                }
                .padding(MCDesign.Spacing.s)
                .background(MCDesign.Color.control, in: RoundedRectangle(cornerRadius: MCDesign.Radius.control))
            }
            let problems = MixerRouting.problems(in: model.project)
            if !problems.isEmpty {
                ForEach(problems, id: \.self) { Text($0).font(MCDesign.Font.callout).foregroundStyle(.orange) }
            }
        }
    }

    // MARK: 仕上げ(色管理・HDR)

    private var finishingSection: some View {
        VStack(alignment: .leading, spacing: MCDesign.Spacing.s) {
            Text(L10n.t("仕上げ(プロジェクト全体)")).font(MCDesign.Font.calloutSemibold)
            HStack {
                Text(L10n.t("既定の入力色空間")).font(MCDesign.Font.callout)
                Picker("", selection: Binding(get: { model.project.colorSettings.defaultInput ?? .rec709 }, set: { model.setDefaultInputColorSpace($0) })) {
                    ForEach(InputColorSpace.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden().controlSize(.small).frame(width: 220)
                .accessibilityIdentifier("track-mixer-default-colorspace")
            }
            Text(L10n.t("クリップごとの指定が優先されます。作業空間は Rec.709 のままです。")).font(MCDesign.Font.callout).foregroundStyle(MCDesign.Color.secondaryLabel)
            HStack {
                Text(L10n.t("HDR 書き出し")).font(MCDesign.Font.callout)
                Picker("", selection: Binding(get: { model.project.hdrOutput.transfer }, set: { model.setHdrTransfer($0) })) {
                    ForEach([HdrTransferFunction.sdr, .hlg, .pq], id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden().controlSize(.small).frame(width: 220)
                .accessibilityIdentifier("track-mixer-hdr")
            }
            Text(L10n.t("HDR は HEVC で書き出すときだけ効きます(SDR の絵を BT.2020 の HLG/PQ の器に入れます)。描画・合成そのものは SDR のままです。"))
                .font(MCDesign.Font.callout).foregroundStyle(MCDesign.Color.secondaryLabel).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 音量の dB 表示(下限は −60 dB で「−∞」扱い)。
    static func dbText(_ gain: Double) -> String {
        let db = TrackMix.db(forGain: gain)
        return db <= TrackMix.minDb ? "−∞ dB" : String(format: "%+.1f dB", db)
    }

    /// パンの表示(左 30 / 中央 / 右 30)。
    static func panText(_ pan: Double) -> String {
        let pct = Int((abs(pan) * 100).rounded())
        if pct == 0 { return L10n.t("中央") }
        return pan < 0 ? "\(L10n.t("左")) \(pct)" : "\(L10n.t("右")) \(pct)"
    }
}
