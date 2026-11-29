import AppKit
import UniformTypeIdentifiers
import MovieCutCore

/// 保存パネルで選べる書き出しの種類(現在の設定 / 組み込みのプリセット / 保存したプリセット)。
enum ExportChoice {
    case current
    case builtin(ExportPreset)
    case custom(ExportSpec)

    var preset: ExportPreset? { if case .builtin(let p) = self { return p }; return nil }
    var spec: ExportSpec? {
        switch self {
        case .current: return nil
        case .builtin(let p): return p.spec
        case .custom(let s): return s
        }
    }
    var title: String { spec?.name ?? "現在の設定" }
    var audioOnly: Bool { spec?.audioOnly == true }
}

/// 保存パネルのアクセサリ: 書き出しの種類(ポップアップ)とビットレート(ポップアップ)。
/// 種類を変えると、提案名と保存先の種類(mp4 / m4a)も合わせて変える。
final class ExportPanelOptions: NSObject {
    /// ビットレートの選択肢(nil は「プリセットの既定」)。
    static let bitrateChoices: [Double?] = [nil, 4, 8, 16, 25, 50]

    let choices: [ExportChoice]
    private let documentName: String
    private let kindPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let ratePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    /// 完成ミックスのラウドネス正規化(既定オフ)と目標値。ピーク上限は Core 既定(-1 dBTP)のまま。
    static let loudnessTargetChoices: [Double] = [-11, -14, -16, -18, -20]
    private let loudnessBox = NSButton(checkboxWithTitle: L10n.t("ラウドネス正規化"), target: nil, action: nil)
    /// 字幕トラック(mov_text)の埋め込み(既定オフ = 従来どおり)。MP4 のときだけ効く。
    private let embedBox = NSButton(checkboxWithTitle: L10n.t("字幕を埋め込む"), target: nil, action: nil)
    private let loudnessPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    /// 音声チャンネル(ステレオ / 5.1 サラウンド。既定はステレオ = 従来どおり)。保存パネル内の一時選択で、プロジェクトには保存しない。
    private let channelsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    weak var panel: NSSavePanel?
    /// 「現在の設定」で書き出すときのコーデック(ProRes なら .mov)。
    private let projectCodec: String
    /// コンテナ(MP4 / MOV)。H.264 / HEVC の「現在の設定」のときだけ選べる(プリセットは自分の .mp4、ProRes は .mov 固定)。初期値はプロジェクトの設定。
    private let containerPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    init(documentName: String, initial: ExportChoice, custom: [ExportSpec], projectCodec: String = "h264", projectContainer: OutputContainer = .mp4) {
        self.documentName = documentName
        self.projectCodec = projectCodec
        var list: [ExportChoice] = [.current] + ExportPreset.allCases.map { .builtin($0) } + custom.map { .custom($0) }
        if initial.preset == nil, initial.spec != nil, !list.contains(where: { $0.spec == initial.spec }) { list.append(initial) }
        choices = list
        super.init()
        for c in list { kindPopup.addItem(withTitle: c.title) }
        if let i = list.firstIndex(where: { $0.spec == initial.spec && ($0.preset == initial.preset) }) { kindPopup.selectItem(at: i) }
        kindPopup.target = self
        kindPopup.action = #selector(kindChanged(_:))
        for r in Self.bitrateChoices {
            ratePopup.addItem(withTitle: r.map { String(format: "%g Mbps", $0) } ?? "プリセットの既定")
        }
        ratePopup.selectItem(at: 0)
        loudnessBox.state = .off
        loudnessBox.target = self
        loudnessBox.action = #selector(loudnessToggled(_:))
        loudnessBox.setAccessibilityIdentifier("export-loudness")
        for t in Self.loudnessTargetChoices {
            loudnessPopup.addItem(withTitle: String(format: "%g LUFS", t) + (t == LoudnessNormalizationSettings.defaultTargetLUFS ? "(YouTube)" : ""))
        }
        loudnessPopup.selectItem(at: Self.loudnessTargetChoices.firstIndex(of: LoudnessNormalizationSettings.defaultTargetLUFS) ?? 0)
        loudnessPopup.isEnabled = false
        loudnessPopup.setAccessibilityIdentifier("export-loudness-target")
        for c in ExportAudioChannels.allCases { channelsPopup.addItem(withTitle: L10n.t(c.label)) }
        channelsPopup.selectItem(at: ExportAudioChannels.allCases.firstIndex(of: .stereo) ?? 0)
        channelsPopup.toolTip = L10n.t("5.1 サラウンドは mp4 / m4a の AAC 6ch で書き出します。ラウドネス正規化と ProRes(.mov)の音声はステレオのままです。")
        channelsPopup.setAccessibilityIdentifier("export-audio-channels")
        for c in OutputContainer.allCases { containerPopup.addItem(withTitle: c.title) }
        containerPopup.selectItem(at: OutputContainer.allCases.firstIndex(of: projectContainer) ?? 0)
        containerPopup.target = self
        containerPopup.action = #selector(kindChanged(_:))
        containerPopup.setAccessibilityIdentifier("export-container")
        containerPopup.isEnabled = initial.spec == nil && !OutputPlan.isProRes(projectCodec)
        embedBox.state = .off
        embedBox.setAccessibilityIdentifier("export-embed-subtitles")
        // 最初の選択が音声のみ / ProRes のときは、最初から無効にしておく(kindChanged と同じ条件)
        embedBox.isEnabled = !initial.audioOnly && !(initial.spec == nil && OutputPlan.isProRes(projectCodec)) && !(initial.spec == nil && selectedContainer == .mov)
    }

    /// 選んだコンテナ(音声のみ・プリセット・ProRes のときはプロジェクト側の値を使わせないよう nil)。
    var selectedContainer: OutputContainer {
        let i = containerPopup.indexOfSelectedItem
        return i >= 0 && i < OutputContainer.allCases.count ? OutputContainer.allCases[i] : .mp4
    }
    /// 「現在の設定」で、実際に書くコンテナ(ProRes は MOV 固定)。
    private var currentContainer: OutputContainer { OutputPlan.resolvedContainer(codec: projectCodec, container: selectedContainer) }
    /// 書き出しに渡すコンテナの上書き(「現在の設定」のときだけ。それ以外は nil = プリセット優先)。
    var containerOverride: OutputContainer? { selectedChoice.spec == nil ? selectedContainer : nil }

    @objc func loudnessToggled(_ sender: Any?) { loudnessPopup.isEnabled = loudnessBox.state == .on }

    /// 選んだラウドネス正規化の設定(チェックがオフなら .disabled)。
    var selectedLoudness: LoudnessNormalizationSettings {
        guard loudnessBox.state == .on else { return .disabled }
        let i = loudnessPopup.indexOfSelectedItem
        let t = i >= 0 && i < Self.loudnessTargetChoices.count ? Self.loudnessTargetChoices[i] : LoudnessNormalizationSettings.defaultTargetLUFS
        return .enabled(targetLUFS: t)
    }

    /// 選んだ字幕埋め込みの設定(チェックがオフなら .disabled)。
    var selectedSubtitleEmbed: SubtitleEmbedSettings {
        embedBox.state == .on ? SubtitleEmbedSettings(enabled: true) : .disabled
    }

    /// 選んだ音声チャンネル(既定はステレオ)。
    var selectedAudioChannels: ExportAudioChannels {
        let i = channelsPopup.indexOfSelectedItem
        return i >= 0 && i < ExportAudioChannels.allCases.count ? ExportAudioChannels.allCases[i] : .stereo
    }

    var selectedChoice: ExportChoice { choices[max(0, min(kindPopup.indexOfSelectedItem, choices.count - 1))] }
    var selectedBitrate: Double? {
        let i = ratePopup.indexOfSelectedItem
        return i >= 0 && i < Self.bitrateChoices.count ? Self.bitrateChoices[i] : nil
    }

    /// 種類が変わったら、保存パネルの提案名と保存先の種類を合わせる。
    @objc func kindChanged(_ sender: Any?) {
        let c = selectedChoice
        guard let panel else { return }
        containerPopup.isEnabled = c.spec == nil && !OutputPlan.isProRes(projectCodec)
        panel.allowedContentTypes = [contentType(for: c)]
        panel.nameFieldStringValue = c.spec?.suggestedFileName(documentName: documentName) ?? documentName + "." + currentContainer.fileExtension
        panel.title = c.spec.map { String(format: L10n.t("書き出し — %@"), $0.name) } ?? (OutputPlan.isProRes(projectCodec) ? String(format: L10n.t("%@ 書き出し"), OutputPlan.codecLabel(projectCodec)) : String(format: L10n.t("%@ 書き出し"), currentContainer.title))
        // 埋め込みは MP4 だけ(音声のみ・プリセット以外の ProRes / MOV では字幕トラックを入れない)
        embedBox.isEnabled = !c.audioOnly && !(c.spec == nil && currentContainer == .mov)
    }

    /// 保存先の種類。音声のみは m4a、「現在の設定」で MOV(ProRes を含む)なら .mov、他は mp4。
    func contentType(for c: ExportChoice) -> UTType {
        if c.audioOnly { return .mpeg4Audio }
        if c.spec == nil, currentContainer == .mov { return .quickTimeMovie }
        return .mpeg4Movie
    }

    /// 保存パネルのアクセサリ(範囲のチェックがあれば上に置く)。
    func accessoryView(rangeBox: NSButton?) -> NSView {
        let rows: [(String, NSView)] = [("書き出しの種類", kindPopup), ("コンテナ", containerPopup), ("ビットレート", ratePopup), ("音声チャンネル", channelsPopup), ("目標ラウドネス", loudnessPopup)]
        // 行: 範囲(あれば)+ 種類・ビットレート + ラウドネスのチェック + 目標ラウドネス + 字幕埋め込みのチェック
        let h: CGFloat = CGFloat(rows.count + 2 + (rangeBox == nil ? 0 : 1)) * 30 + 8
        let wrap = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: h))
        var y = h - 30
        if let box = rangeBox {
            box.frame = NSRect(x: 12, y: y, width: 360, height: 22)
            wrap.addSubview(box)
            y -= 30
        }
        for (label, control) in rows {
            if label == "目標ラウドネス" {
                loudnessBox.frame = NSRect(x: 12, y: y, width: 360, height: 22)
                wrap.addSubview(loudnessBox)
                y -= 30
            }
            let l = NSTextField(labelWithString: L10n.t(label))
            l.frame = NSRect(x: 12, y: y + 2, width: 96, height: 20)
            control.frame = NSRect(x: 112, y: y, width: 250, height: 24)
            switch label {
            case "ビットレート": control.setAccessibilityIdentifier("export-bitrate")
            case "書き出しの種類": control.setAccessibilityIdentifier("export-kind")
            default: break   // 音声チャンネル / 目標ラウドネスは生成時に設定済み
            }
            wrap.addSubview(l)
            wrap.addSubview(control)
            y -= 30
        }
        embedBox.frame = NSRect(x: 12, y: y, width: 360, height: 22)
        wrap.addSubview(embedBox)
        return wrap
    }
}
