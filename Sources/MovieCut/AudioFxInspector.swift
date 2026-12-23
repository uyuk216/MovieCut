import SwiftUI
import MovieCutCore

/// インスペクタ「音声」の続き: パン、イコライザー、コンプレッサー、リバーブ、ノーマライズ(折りたためる)。
/// スライダーのドラッグは `beginGesture` 〜 `commitGesture` で 1 回の Undo にまとまり、トグル・ピッカーは 1 操作 = 1 回。
struct AudioFxPanel: View {
    @ObservedObject var model: ProjectModel
    let clipId: String
    /// 起動時に開いておく節(撮影・試験用。ふだんは、効いている節だけ開く)
    var forceExpanded = false

    @State private var openEQ: Bool? = InspectorDisclosurePersistence.saved("inspector.audioFx.eq")
    @State private var openComp: Bool? = InspectorDisclosurePersistence.saved("inspector.audioFx.comp")
    @State private var openReverb: Bool? = InspectorDisclosurePersistence.saved("inspector.audioFx.reverb")
    @State private var openDelay: Bool? = InspectorDisclosurePersistence.saved("inspector.audioFx.delay")
    @State private var openOutdoor: Bool? = InspectorDisclosurePersistence.saved("inspector.audioFx.outdoor")
    @State private var openNorm: Bool? = InspectorDisclosurePersistence.saved("inspector.audioFx.norm")
    @State private var openDuck: Bool? = InspectorDisclosurePersistence.saved("inspector.audioFx.duck")

    fileprivate var clip: Clip? { model.clip(clipId) }

    private static func db(_ v: Double) -> String { (v > 0 ? "+" : v < 0 ? "−" : "") + String(format: "%.1f dB", abs(v)) }
    private static func pitchText(_ v: Double) -> String {
        if v == 0 { return "0 半音" }
        let sign = v > 0 ? "+" : "−"
        return sign + String(format: L10n.t("%.0f 半音"), abs(v))
    }
    private static func centsText(_ v: Double) -> String {
        let c = Int(v.rounded())
        return c == 0 ? "0 セント" : (c > 0 ? "+" : "−") + "\(abs(c)) セント"
    }
    private static func panText(_ v: Double) -> String {
        let p = Int((abs(v) * 100).rounded())
        return p == 0 ? "中央" : (v < 0 ? "左 \(p)%" : "右 \(p)%")
    }

    /// 開閉の Binding。ユーザーが明示的に開閉した値だけを `mc.disclosure.<id>` へ保存し、未保存なら従来どおり「forceExpanded か効いている節だけ開く」。
    fileprivate func expanded(_ s: Binding<Bool?>, id: String, active: Bool) -> Binding<Bool> {
        Binding(get: { s.wrappedValue ?? (forceExpanded || active) },
                set: { s.wrappedValue = $0; InspectorDisclosurePersistence.save($0, id: id) })
    }

    /// 周波数の表示(1 kHz 以上は kHz)。
    static func hzText(_ hz: Double) -> String { hz >= 1000 ? String(format: "%.2f kHz", hz / 1000) : String(format: "%.0f Hz", hz) }

    /// 数値スライダー(ドラッグ = 1 回の Undo)。
    private func fxSlider(_ label: String, value: Double, range: ClosedRange<Double>, step: Double, format: @escaping (Double) -> String,
                          undo: String, apply: @escaping (inout Clip, Double) -> Void) -> some View {
        LiveSlider(label: label, value: value, range: range, step: step, format: format,
                   begin: { model.beginGesture() },
                   change: { v in model.liveAudioFx({ apply(&$0, v) }, name: undo, clipId: clipId) },
                   end: { model.commitGesture(undo) })
    }

    /// パン。キーフレームで動かせる(キーがあればここのキーを編集、無ければ静的なパンを書く)。
    private func panSlider(_ c: Clip) -> some View {
        let key = Animation.panKey
        let rel = model.currentTime - c.start, tol = model.keyTolerance
        let control: KeyframeControl? = Animation.keys(for: c).contains(key)
            ? KeyframeControl(
                state: model.keyState(key, of: c),
                canPrev: KeyframeEditing.previousKeyTime(c, key: key, before: rel, tolerance: tol) != nil,
                canNext: KeyframeEditing.nextKeyTime(c, key: key, after: rel, tolerance: tol) != nil,
                toggle: { model.toggleKeyframe(key, clipId: clipId) },
                prev: { model.seekKeyframe(forward: false, key: key) },
                next: { model.seekKeyframe(forward: true, key: key) },
                ease: KeyframeEditing.segmentEase(c, key: key, at: rel, tolerance: tol),
                setEase: { model.setKeyEase(key, $0, clipId: clipId) },
                canReset: true,
                reset: { _ = model.clearKeyframes(key, clipId: clipId) })
            : nil
        return LiveSlider(label: "パン", key: control, value: model.animatedValue(key, of: c), range: -1...1, step: 0.01, format: Self.panText,
                          begin: { model.beginGesture() },
                          change: { model.liveKeyed(key, $0, clipId: clipId) },
                          end: { model.commitGesture(ProjectModel.panUndoName) })
    }

    var body: some View {
        if let c = clip, AudioFxEditing.supports(c) {
            VStack(alignment: .leading, spacing: 8) {
                EssentialSoundPanel(model: model, clipId: clipId)
                InspectorSubsection("inspector.audioFx.basic") {
                panSlider(c)
                InspectorField(label: L10n.t("素材チャンネル")) {
                    Picker("", selection: Binding(get: { c.channelModeOrDefault }, set: { v in
                        model.setAudioFx({ _ = AudioFxEditing.setChannelMode(&$0, v) }, name: ProjectModel.channelModeUndoName, clipId: clipId)
                    })) {
                        ForEach(SourceChannelMode.allCases, id: \.self) { mode in Text(L10n.t(mode.label)).tag(mode) }
                    }
                    .labelsHidden()
                }
                Text(L10n.t("5.1chなどの素材はステレオにダウンミックスされます。センターやサラウンドだけを使いたいときは切り替えてください。"))
                    .font(MCDesign.Font.caption).foregroundStyle(MCDesign.Color.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                let pitchParts = AudioFx.splitPitch(c.audioFx?.pitchSemitones ?? 0)
                fxSlider("音程（半音）", value: Double(pitchParts.semitones), range: AudioFx.pitchRange, step: 1,
                         format: Self.pitchText, undo: ProjectModel.pitchUndoName) {
                    let cents = AudioFx.splitPitch($0.audioFx?.pitchSemitones ?? 0).cents
                    _ = AudioFxEditing.setPitch(&$0, AudioFx.composePitch(semitones: Int($1.rounded()), cents: cents))
                }
                fxSlider("音程の微調整（セント）", value: Double(pitchParts.cents), range: -50...50, step: 1,
                         format: Self.centsText, undo: ProjectModel.pitchUndoName) {
                    let st = AudioFx.splitPitch($0.audioFx?.pitchSemitones ?? 0).semitones
                    _ = AudioFxEditing.setPitch(&$0, AudioFx.composePitch(semitones: st, cents: Int($1.rounded())))
                }
                fxSlider("ノイズ除去", value: c.audioFx?.denoiseStrength ?? 0, range: 0...1, step: 0.01,
                         format: { "\(Int(($0 * 100).rounded()))%" }, undo: ProjectModel.denoiseUndoName) {
                    _ = AudioFxEditing.setDenoise(&$0, $1)
                }
                Toggle(L10n.t("強（スペクトル）"), isOn: Binding(
                    get: { c.audioFx?.spectralDenoiseOn ?? false },
                    set: { on in model.setAudioFx({ _ = AudioFxEditing.setDenoiseSpectral(&$0, on) }, name: ProjectModel.denoiseUndoName, clipId: clipId) }))
                    .help(L10n.t("いちばん静かな 0.5 秒をノイズとみなし、周波数ごとにノイズだけを減らします（声の最中のノイズにも効く。書き出しは少し時間がかかります）。静かな所が無いクリップでは効きが弱くなります"))
                Toggle(L10n.t("反響除去"), isOn: Binding(
                    get: { (c.audioFx?.dereverbStrength ?? 0) > 0 },
                    set: { on in model.setAudioFx({ _ = AudioFxEditing.setDereverb(&$0, on ? AudioFxEditing.defaultDereverb : 0) }, name: ProjectModel.dereverbUndoName, clipId: clipId) }))
                    .help(L10n.t("部屋の残響（直接音のあとに遅れて続く響き）を減らします。ノイズ除去のあとにかかります。学習型ではない簡易処理なので、強い残響・音楽・持続音では不自然になることがあります"))
                if (c.audioFx?.dereverbStrength ?? 0) > 0 {
                    fxSlider("反響除去の強さ", value: c.audioFx?.dereverbStrength ?? 0, range: 0.01...1, step: 0.01,
                             format: { "\(Int(($0 * 100).rounded()))%" }, undo: ProjectModel.dereverbUndoName) {
                        _ = AudioFxEditing.setDereverb(&$0, $1)
                    }
                }
                fxSlider("ノイズゲート", value: c.audioFx?.gateDb ?? AudioFx.gateRange.lowerBound - 1, range: (AudioFx.gateRange.lowerBound - 1)...AudioFx.gateRange.upperBound, step: 1,
                         format: { $0 < AudioFx.gateRange.lowerBound ? "なし" : String(format: L10n.t("−%.0f dB 以下を消す"), abs($0)) }, undo: ProjectModel.gateUndoName) {
                    _ = AudioFxEditing.setGate(&$0, $1 < AudioFx.gateRange.lowerBound ? nil : $1)
                }
                fxSlider("リミッター", value: c.audioFx?.limiterDb ?? AudioFx.limiterRange.lowerBound - 1, range: (AudioFx.limiterRange.lowerBound - 1)...AudioFx.limiterRange.upperBound, step: 0.5,
                         format: { $0 < AudioFx.limiterRange.lowerBound ? "なし" : "天井 " + Self.db($0) }, undo: ProjectModel.limiterUndoName) {
                    _ = AudioFxEditing.setLimiter(&$0, $1 < AudioFx.limiterRange.lowerBound ? nil : $1)
                }
                }
                eqGroup(c)
                compressorGroup(c)
                reverbGroup(c)
                delayGroup(c)
                outdoorSpeakerGroup(c)
                normalizeGroup(c)
                AudioFxExtendedPanel(model: model, clipId: clipId, forceExpanded: forceExpanded)
                VST3Panel(model: model, clipId: clipId, forceExpanded: forceExpanded)
                duckGroup(c)
                voiceDesignationToggle(c)
            }
            .controlSize(.small)
            .disabled(model.isLocked)
        }
    }

    // MARK: イコライザー

    @ViewBuilder private func eqGroup(_ c: Clip) -> some View {
        let eq = c.audioFx?.eq ?? AudioFx.EQ()
        DisclosureGroup(isExpanded: expanded($openEQ, id: "inspector.audioFx.eq", active: eq.isActive)) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(AudioFxEditing.Band.allCases, id: \.self) { band in
                    fxSlider(band.label, value: band.value(of: eq), range: AudioFx.EQ.range, step: 0.5, format: Self.db, undo: ProjectModel.eqUndoName) {
                        _ = AudioFxEditing.setEQ(&$0, band: band, db: $1)
                    }
                }
                DisclosureGroup(L10n.t("周波数とQ")) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(AudioFxEditing.Band.allCases, id: \.self) { band in
                            fxSlider(band.shortName + L10n.t("の周波数"), value: log10(band.freq(of: eq)), range: log10(AudioFx.EQ.freqRange.lowerBound)...log10(AudioFx.EQ.freqRange.upperBound),
                                     step: 0.005, format: { Self.hzText(pow(10, $0)) }, undo: "イコライザーの周波数の変更") {
                                _ = AudioFxEditing.setEQFreq(&$0, band: band, hz: pow(10, $1))
                            }
                            fxSlider(band.shortName + "Q", value: band.q(of: eq), range: band == .mid ? AudioFx.EQ.qRange : AudioFx.EQ.shelfQRange.lowerBound...AudioFx.EQ.shelfQDefaultDisplay, step: 0.05,
                                     format: { String(format: "%.2f", $0) }, undo: "イコライザーのQの変更") {
                                _ = AudioFxEditing.setEQQ(&$0, band: band, q: $1)
                            }
                        }
                        Button(L10n.t("周波数とQを初期値に戻す")) { model.setAudioFx({ _ = AudioFxEditing.resetEQShape(&$0) }, name: "イコライザーの周波数とQのリセット", clipId: clipId) }
                            .disabled(!eq.hasCustomShape)
                    }
                    .padding(.top, 4)
                }
                HStack {
                    Spacer()
                    Button(L10n.t("リセット")) { model.setAudioFx({ _ = AudioFxEditing.resetEQ(&$0) }, name: "イコライザーのリセット", clipId: clipId) }
                        .disabled(!(eq.isActive || eq.hasCustomShape))
                }
            }
            .padding(.top, 4)
        } label: {
            Text(L10n.t("イコライザー")).font(MCDesign.Font.calloutSemibold).foregroundStyle(eq.isActive ? Color.primary : Color.secondary)
        }
    }

    // MARK: コンプレッサー

    @ViewBuilder private func compressorGroup(_ c: Clip) -> some View {
        let comp = c.audioFx?.compressor
        let on = comp?.isActive ?? false
        DisclosureGroup(isExpanded: expanded($openComp, id: "inspector.audioFx.comp", active: on)) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L10n.t("コンプレッサーを使う"), isOn: Binding(get: { on }, set: { v in
                    model.setAudioFx({ _ = AudioFxEditing.setCompressorEnabled(&$0, v) }, name: "コンプレッサーの切り替え", clipId: clipId)
                }))
                .toggleStyle(.checkbox)
                let k = comp ?? AudioFx.Compressor()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(AudioFxEditing.CompressorParam.allCases, id: \.self) { p in
                        fxSlider(p.label, value: p.value(of: k), range: p.range, step: p == .ratio || p == .attack || p == .release ? 1 : 0.5,
                                 format: { p == .ratio ? String(format: "%.0f : 1", $0) : (p == .attack || p == .release ? String(format: "%.0f ms", $0) : Self.db($0)) },
                                 undo: p.undoName) { _ = AudioFxEditing.setCompressor(&$0, p, $1) }
                    }
                }
                .opacity(on ? 1 : 0.45)
            }
            .padding(.top, 4)
        } label: {
            Text(L10n.t("コンプレッサー")).font(MCDesign.Font.calloutSemibold).foregroundStyle(on ? Color.primary : Color.secondary)
        }
    }

    // MARK: リバーブ

    @ViewBuilder private func reverbGroup(_ c: Clip) -> some View {
        let rv = c.audioFx?.reverb
        let on = rv?.isActive ?? false
        DisclosureGroup(isExpanded: expanded($openReverb, id: "inspector.audioFx.reverb", active: on)) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L10n.t("リバーブを使う"), isOn: Binding(get: { rv?.enabled ?? false }, set: { v in
                    model.setAudioFx({ _ = AudioFxEditing.setReverbEnabled(&$0, v) }, name: "リバーブの切り替え", clipId: clipId)
                }))
                .toggleStyle(.checkbox)
                let k = rv ?? AudioFx.Reverb()
                VStack(alignment: .leading, spacing: 6) {
                    fxSlider("ミックス", value: k.mix, range: 0...1, step: 0.01, format: { "\(Int(($0 * 100).rounded()))%" }, undo: ProjectModel.reverbUndoName) {
                        _ = AudioFxEditing.setReverbMix(&$0, $1)
                    }
                    InspectorField(label: L10n.t("広さ")) {
                        Picker("", selection: Binding(get: { k.sizeOrDefault }, set: { v in
                            model.setAudioFx({ _ = AudioFxEditing.setReverbSize(&$0, v) }, name: ProjectModel.reverbUndoName, clipId: clipId)
                        })) {
                            ForEach(AudioFx.ReverbSize.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    DisclosureGroup(L10n.t("詳細")) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(AudioFxEditing.ReverbDetail.allCases, id: \.self) { p in
                                fxSlider(p.label, value: p.value(of: k), range: p.range, step: p == .preDelay ? 1 : 0.01,
                                         format: { p == .preDelay ? String(format: "%.0f ms", $0) : String(format: "%.2f", $0) },
                                         undo: ProjectModel.reverbUndoName) { _ = AudioFxEditing.setReverbDetail(&$0, p, $1) }
                            }
                            Text(L10n.t("広さのプリセットの値から調整できます。広さを選び直すとプリセットの値に戻ります。"))
                                .font(MCDesign.Font.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Button(L10n.t("詳細を初期値に戻す")) { model.setAudioFx({ _ = AudioFxEditing.resetReverbDetail(&$0) }, name: ProjectModel.reverbUndoName, clipId: clipId) }
                                .disabled(!k.hasCustomDetail)
                        }
                        .padding(.top, 4)
                    }
                }
                .opacity(rv?.enabled ?? false ? 1 : 0.45)
            }
            .padding(.top, 4)
        } label: {
            Text(L10n.t("リバーブ")).font(MCDesign.Font.calloutSemibold).foregroundStyle(on ? Color.primary : Color.secondary)
        }
    }

    // MARK: ディレイ

    @ViewBuilder private func delayGroup(_ c: Clip) -> some View {
        let dl = c.audioFx?.delay
        let on = dl?.isActive ?? false
        DisclosureGroup(isExpanded: expanded($openDelay, id: "inspector.audioFx.delay", active: on)) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L10n.t("ディレイを使う"), isOn: Binding(get: { dl?.enabled ?? false }, set: { v in
                    model.setAudioFx({ _ = AudioFxEditing.setDelayEnabled(&$0, v) }, name: "ディレイの切り替え", clipId: clipId)
                }))
                .toggleStyle(.checkbox)
                let k = dl ?? AudioFx.Delay()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(AudioFxEditing.DelayParam.allCases, id: \.self) { p in
                        fxSlider(p.label, value: p.value(of: k), range: p.range, step: p == .time ? 0.01 : 0.05,
                                 format: { p == .time ? String(format: L10n.t("%.2f 秒"), $0) : "\(Int(($0 * 100).rounded()))%" },
                                 undo: p.undoName) { _ = AudioFxEditing.setDelay(&$0, p, $1) }
                    }
                    BpmSyncGroup(clip: c, range: AudioFx.Delay.timeRange, currentSeconds: k.timeSeconds) { sec in
                        model.setAudioFx({ _ = AudioFxEditing.setDelayTime(&$0, seconds: sec) }, name: "ディレイの時間（BPM 同期）", clipId: clipId)
                    }
                    Text(L10n.t("遅れた音を重ねます(エコー)。繰り返しを大きくすると尾が長くなります。"))
                        .font(MCDesign.Font.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .opacity(dl?.enabled ?? false ? 1 : 0.45)
            }
            .padding(.top, 4)
        } label: {
            Text(L10n.t("ディレイ")).font(MCDesign.Font.calloutSemibold).foregroundStyle(on ? Color.primary : Color.secondary)
        }
    }

    // MARK: 屋外スピーカー

    @ViewBuilder private func outdoorSpeakerGroup(_ c: Clip) -> some View {
        let os = c.audioFx?.outdoorSpeaker
        let on = os?.isActive ?? false
        DisclosureGroup(isExpanded: expanded($openOutdoor, id: "inspector.audioFx.outdoor", active: on)) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L10n.t("屋外スピーカーを使う"), isOn: Binding(get: { os?.enabled ?? false }, set: { v in
                    model.setAudioFx({ _ = AudioFxEditing.setOutdoorSpeakerEnabled(&$0, v) }, name: "屋外スピーカーの切り替え", clipId: clipId)
                }))
                .toggleStyle(.checkbox)
                let k = os ?? AudioFx.OutdoorSpeaker()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(AudioFxEditing.OutdoorSpeakerParam.allCases, id: \.self) { p in
                        fxSlider(p.label, value: p.value(of: k), range: p.range, step: 0.01,
                                 format: { "\(Int(($0 * 100).rounded()))%" },
                                 undo: p.undoName) { _ = AudioFxEditing.setOutdoorSpeaker(&$0, p, $1) }
                    }
                    Text(L10n.t("遠くの屋外大型スピーカーから流れて聞こえる音にします。距離感を上げると遅れた音が長く・小さくなり、スピーカーの大きさを上げると低音が増えます。"))
                        .font(MCDesign.Font.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .opacity(os?.enabled ?? false ? 1 : 0.45)
            }
            .padding(.top, 4)
        } label: {
            Text(L10n.t("屋外スピーカー")).font(MCDesign.Font.calloutSemibold).foregroundStyle(on ? Color.primary : Color.secondary)
        }
    }

    // MARK: ノーマライズ

    @ViewBuilder private func normalizeGroup(_ c: Clip) -> some View {
        let nm = c.audioFx?.normalize
        let on = nm?.isActive ?? false
        DisclosureGroup(isExpanded: expanded($openNorm, id: "inspector.audioFx.norm", active: on)) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L10n.t("ノーマライズを使う"), isOn: Binding(get: { on }, set: { v in
                    model.setAudioFx({ _ = AudioFxEditing.setNormalizeEnabled(&$0, v) }, name: "ノーマライズの切り替え", clipId: clipId)
                }))
                .toggleStyle(.checkbox)
                let k = nm ?? AudioFx.Normalize()
                let mode = k.modeOrDefault
                VStack(alignment: .leading, spacing: 6) {
                    InspectorField(label: L10n.t("方式")) {
                        Picker("", selection: Binding(get: { mode }, set: { v in
                            model.setAudioFx({ _ = AudioFxEditing.setNormalizeMode(&$0, v) }, name: ProjectModel.normalizeUndoName, clipId: clipId)
                        })) {
                            ForEach(AudioFx.NormalizeMode.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    fxSlider(mode == .peak ? "目標ピーク（dBFS）" : "目標ラウドネス（LUFS）", value: k.targetDb, range: AudioFx.Normalize.range(for: mode), step: 0.5,
                             format: { String(format: "%.1f", $0) }, undo: ProjectModel.normalizeUndoName) { _ = AudioFxEditing.setNormalizeTarget(&$0, $1) }
                    Text(L10n.t("クリップ全体を一度測って、音量を合わせます。EQ・コンプレッサー・リバーブの後に測ります。"))
                        .font(MCDesign.Font.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .opacity(on ? 1 : 0.45)
            }
            .padding(.top, 4)
        } label: {
            Text(L10n.t("ノーマライズ")).font(MCDesign.Font.calloutSemibold).foregroundStyle(on ? Color.primary : Color.secondary)
        }
    }
}

extension AudioFxPanel {
    // MARK: 自動ダッキング(BGM の音声クリップだけ)

    @ViewBuilder fileprivate func duckGroup(_ c: Clip) -> some View {
        if DuckEditing.supports(c) {
            let on = c.hasDuck
            let d = c.duck ?? Duck()
            DisclosureGroup(isExpanded: expanded($openDuck, id: "inspector.audioFx.duck", active: on)) {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(L10n.t("声があるときに BGM を下げる"), isOn: Binding(get: { on }, set: { v in
                        model.setDuck({ _ = DuckEditing.setEnabled(&$0, v) }, name: v ? "自動ダッキングをオン" : "自動ダッキングをオフ", clipId: clipId)
                    }))
                    .toggleStyle(.checkbox)
                    VStack(alignment: .leading, spacing: 6) {
                        duckSlider("下げる量", value: d.amountDb, range: Duck.amountRange, step: 0.5, format: { String(format: "%.1f dB", $0) }) { _ = DuckEditing.setAmount(&$0, $1) }
                        duckSlider("下がる速さ（アタック）", value: d.attackSeconds, range: Duck.attackRange, step: 0.01, format: { String(format: L10n.t("%.2f 秒"), $0) }) { _ = DuckEditing.setAttack(&$0, $1) }
                        duckSlider("戻る速さ（リリース）", value: d.releaseSeconds, range: Duck.releaseRange, step: 0.05, format: { String(format: L10n.t("%.2f 秒"), $0) }) { _ = DuckEditing.setRelease(&$0, $1) }
                        Text(L10n.t("ボイスのクリップがある間、この音を下げます。声の少し前から下げ始め、終わると元に戻ります。プレビューも書き出しも同じです。"))
                            .font(MCDesign.Font.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .opacity(on ? 1 : 0.45)
                }
                .padding(.top, 4)
            } label: {
                Text(L10n.t("自動ダッキング")).font(MCDesign.Font.calloutSemibold).foregroundStyle(on ? Color.primary : Color.secondary)
            }
        }
    }

    /// 録音した話し声などの音声クリップを「声」として扱う(BGM の自動ダッキングの引き金になる)。音声クリップだけ。
    @ViewBuilder fileprivate func voiceDesignationToggle(_ c: Clip) -> some View {
        if ClipEditing.supportsVoiceDesignation(c) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(L10n.t("声として扱う"), isOn: Binding(get: { c.isTreatedAsVoice }, set: { v in
                    model.setTreatedAsVoice(ids: [clipId], v)
                }))
                .toggleStyle(.checkbox)
                Text(L10n.t("オンにすると、このクリップがある間、自動ダッキングをオンにした BGM を下げます。音や映像は変わりません。"))
                    .font(MCDesign.Font.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }

    private func duckSlider(_ label: String, value: Double, range: ClosedRange<Double>, step: Double, format: @escaping (Double) -> String,
                            apply: @escaping (inout Clip, Double) -> Void) -> some View {
        LiveSlider(label: label, value: value, range: range, step: step, format: format,
                   begin: { model.beginGesture() },
                   change: { v in model.liveDuck({ apply(&$0, v) }, clipId: clipId) },
                   end: { model.commitGesture("自動ダッキングの変更") })
    }
}
