import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MovieCutCore

// MARK: - 色の変換

extension Color {
    init(hex: String) {
        let c = parseHexColor(hex) ?? NSColor.systemBlue.cgColor
        self.init(cgColor: c)
    }

    /// "#rrggbb"(sRGB)
    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .black
        func b(_ v: CGFloat) -> Int { max(0, min(255, Int((v * 255).rounded()))) }
        return String(format: "#%02x%02x%02x", b(ns.redComponent), b(ns.greenComponent), b(ns.blueComponent))
    }
}

/// "00:04.68" 形式
func timecode(_ t: Double) -> String {
    let c = Int((max(0, t) * 100).rounded())
    return String(format: "%02d:%02d.%02d", c / 6000, (c / 100) % 60, c % 100)
}

/// ウィンドウを取り出す(検証用のスナップショットとダイアログの親に使う)。
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { onWindow(w) } }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { if let w = nsView.window { onWindow(w) } }
    }
}

// MARK: - 画面全体

struct ContentView: View {
    @ObservedObject var model: ProjectModel
    var fileURL: URL?
    @ObservedObject var dock: DockStore
    /// false なら、別ウインドウのパネルを画面に出さない(試験用)。
    private let presentsDockWindows: Bool
    @Environment(\.undoManager) private var undoManager
    /// 文字サイズの段が変わったら進め、本体を作り直して新しいサイズに追随させる。
    @State private var fontScaleEpoch = 0

    @MainActor init(model: ProjectModel, fileURL: URL?, dock: DockStore? = nil, presentsDockWindows: Bool = true) {
        self.model = model
        self.fileURL = fileURL
        self.presentsDockWindows = presentsDockWindows
        self.dock = dock ?? AppServices.panelDock
    }

    var body: some View {
        VStack(spacing: 0) {
            DependencyBannerBar(center: AppServices.deps)
            ToolbarBar(model: model)
            Divider()
            // キャラクター・プレビュー・プロパティ・タイムライン(初期配置はこれまでの画面と同じ。並べ替えは DockLayout)
            DockHost(model: model, store: dock)
            if model.showScopePanel { ScopePanelStrip(model: model) }
            Divider()
            StatusBar(model: model)
        }
        .id(fontScaleEpoch)
        .onReceive(NotificationCenter.default.publisher(for: FontScaleStore.didChange)) { _ in fontScaleEpoch += 1 }
        .frame(minWidth: 1100, minHeight: 700)
        .background(MCDesign.Color.background)
        .preferredColorScheme(.dark)
        .overlay { BusyOverlay(message: model.busyMessage, onCancel: model.transcribeCancel ?? model.aiCancel ?? model.proxyCancel ?? model.imageGenCancel) }
        .sheet(isPresented: $model.showResolutionSheet) { ResolutionSheet(model: model) }
        .sheet(isPresented: $model.showFpsSheet) { FrameRateSheet(model: model) }
        .sheet(isPresented: $model.showReframeSheet) { ReframeSheet(model: model) }
        .sheet(isPresented: $model.showLoudnessSheet) { LoudnessSheet(model: model) }
        .sheet(isPresented: $model.showTrackMixerSheet) { TrackMixerSheet(model: model) }
        .sheet(isPresented: $model.showScopeSheet) { ScopeSheet(model: model) }
        .sheet(isPresented: $model.showMatchGuideSheet) { MatchGuideSheet(model: model) }
        .sheet(isPresented: $model.showPseudoCameraSheet) { PseudoCameraSheet(model: model) }
        .sheet(isPresented: $model.showJumpSheet) { JumpToTimeSheet(model: model) }
        .sheet(isPresented: $model.showSubtitleSheet) { SubtitleQuickSheet(model: model) }
        .sheet(isPresented: $model.showTachieSheet) { TachieAddSheet(model: model) }
        .sheet(item: $model.rigGroupPlan) { _ in RigGroupSheet(model: model) }
        .sheet(isPresented: $model.showRollSheet) { RollSlipSheet(model: model, slip: false) }
        .sheet(isPresented: $model.showSlipSheet) { RollSlipSheet(model: model, slip: true) }
        .sheet(isPresented: $model.showSlideSheet) { RollSlipSheet(model: model, kind: .slide) }
        .sheet(isPresented: $model.showSplitEditSheet) { RollSlipSheet(model: model, kind: .splitEdit) }
        .modifier(MulticamSheets(model: model))
        .sheet(isPresented: $model.showSilenceSheet) { SilenceCutSheet(model: model) }
        .sheet(isPresented: $model.showScreenRecordingSheet) { ScreenRecordingSheet(model: model) }
        .modifier(EditBasicsSheets(model: model))
        .sheet(isPresented: $model.showSceneSheet) { SceneSplitSheet(model: model) }
        .sheet(isPresented: $model.showDictionarySheet) { ReadingDictionarySheet(model: model) }
        .sheet(isPresented: $model.showScaleSheet) { ScaleDuplicateSheet(model: model) }
        .sheet(isPresented: $model.showBeatPlaceSheet) { BeatPlaceSheet(model: model) }
        .sheet(isPresented: $model.showIntervalPlaceSheet) { IntervalPlaceSheet(model: model) }
        .sheet(isPresented: $model.showSequencePlaceSheet) { SequencePlaceSheet(model: model) }
        .sheet(isPresented: $model.showImageCropSheet) { ImageCropSheet(model: model) }
        .sheet(isPresented: $model.showVideoCropSheet) { VideoCropSheet(model: model) }
        .sheet(isPresented: $model.showFillerSheet) { FillerCutSheet(model: model) }
        .sheet(isPresented: Binding(get: { model.thumbnailMaker != nil }, set: { if !$0 { model.thumbnailMaker = nil } })) { ThumbnailMakerSheet(model: model) }
        .sheet(isPresented: $model.showRemixSheet) { RemixSheet(model: model) }
        .sheet(isPresented: $model.showTranscriptEditSheet) { TranscriptEditSheet(model: model) }
        .sheet(isPresented: $model.showFindSheet) { FindReplaceSheet(model: model) }
        .sheet(isPresented: $model.showMediaSearchSheet) { MediaSearchSheet(model: model) }
        .sheet(isPresented: $model.showClipListSheet) { ClipListSheet(model: model) }
        .sheet(isPresented: $model.showSceneListSheet) { SceneListSheet(model: model) }
        .sheet(isPresented: $model.showScriptTableSheet) { ScriptTableSheet(model: model) }
        .sheet(isPresented: $model.showDialogueSuggestionSheet) { DialogueSuggestionSheet(model: model) }
        .sheet(isPresented: $model.showAIRoughCutSheet) { AIRoughCutSheet(model: model) }
        .sheet(isPresented: $model.showDiarizationSheet) { DiarizationSheet(model: model) }
        .sheet(isPresented: Binding(get: { model.candidateSession != nil }, set: { if !$0 { model.cancelCandidateSwap() } })) { CandidateSwapSheet(model: model) }
        .sheet(isPresented: $model.showSubclipSheet) { SubclipBatchSheet(model: model) }
        .sheet(isPresented: $model.showTakeSheet) { TakeCompareSheet(model: model) }
        .sheet(isPresented: $model.showNoteListSheet) { NoteListSheet(model: model) }
        .sheet(isPresented: $model.showUnusedMediaSheet) { UnusedMediaSheet(model: model) }
        .sheet(isPresented: $model.showProxySheet) { ProxyManagementSheet(model: model) }
        .sheet(item: $model.relinkReport) { report in RelinkResultSheet(model: model, report: report) }
        .sheet(isPresented: $model.showExportQueueSheet) { ExportQueueSheet(controller: AppServices.exportQueue) { model.showExportQueueSheet = false } }
        .onChange(of: model.showAudioLibrary) { _, open in
            // 素材ブラウザは非モーダルの別ウインドウ(開いたままタイムラインへドラッグできる)
            if model.mediaBrowserWindow == nil { model.mediaBrowserWindow = MediaBrowserWindow(model: model) }
            model.mediaBrowserWindow?.sync(open: open)
        }
        .sheet(isPresented: Binding(get: { model.renamingMarkerId != nil }, set: { if !$0 { model.renamingMarkerId = nil } })) { RenameMarkerSheet(model: model) }
        .sheet(isPresented: $model.showReviewCommentsSheet) { ReviewCommentsSheet(model: model) }
        .sheet(isPresented: Binding(get: { model.isExporting }, set: { _ in })) { ExportSheet(model: model) }
        .alert(L10n.t(model.errorTitle), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button(L10n.t("OK")) { model.errorMessage = nil }
        } message: { Text(L10n.t(model.errorMessage ?? "")) }
        .alert(L10n.t(model.pendingDeleteCharId.flatMap { model.deleteConfirmation(for: $0)?.title } ?? ""), isPresented: Binding(get: { model.pendingDeleteCharId != nil }, set: { if !$0 { model.pendingDeleteCharId = nil } })) {
            Button(L10n.t("消す"), role: .destructive) { if let id = model.pendingDeleteCharId { model.deleteCharacter(id) } }
            Button(L10n.t("キャンセル"), role: .cancel) { model.pendingDeleteCharId = nil }
        } message: { Text(L10n.t(model.pendingDeleteCharId.flatMap { model.deleteConfirmation(for: $0)?.message } ?? "")) }
        .background(WindowAccessor { w in AppWindowPolicy.apply(to: w); model.window = w; model.markRestoredAsEditedIfNeeded(); if w.isMainWindow { ActiveDocument.shared.activate(model) } })
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            // タイムライン以外にドロップされたとき: 再生ヘッドの位置に置く(タイムライン上は TimelineCanvas が受ける)
            DropLoader.loadFileURLs(providers) { urls in
                // 他社プロジェクト形式は素材ではなくプロジェクトとして取り込む(今のプロジェクトを置き換える。取り消しで戻せる)
                if let foreign = urls.first(where: { ForeignProjectFormat.detect(fileExtension: $0.pathExtension) != nil }) {
                    model.importForeignProject(at: foreign)
                }
                let rest = urls.filter { ForeignProjectFormat.detect(fileExtension: $0.pathExtension) == nil }
                // フォント(.ttf/.otf/.ttc)は取り込んで登録する。それ以外は素材として扱う
                let fonts = rest.filter(FontLibrary.isFontFile)
                if !fonts.isEmpty { model.addFonts(urls: fonts) }
                let media = rest.filter { !FontLibrary.isFontFile($0) }
                if !media.isEmpty { Task { @MainActor in _ = await model.addMedia(urls: media) } }
            }
        }
        .onAppear {
            model.undoManager = undoManager
            model.fileURL = fileURL
            RecentProjectsController.shared.record(url: fileURL)
            model.presentPendingImportReportIfNeeded()
            model.warnNewerFormatOnOpen { model.offerMissingMediaOnOpen() }
            model.installKeyboard()
            model.installDock(store: dock, presents: presentsDockWindows)
            if model.window?.isMainWindow == true { ActiveDocument.shared.activate(model) }
            DebugHooks.shared.attach(model)
        }
        .task { await AppServices.deps.refresh(project: model.project) }
        .task(id: model.project.voicevoxUrl) { await AppServices.speakers.load(baseURL: model.project.voicevoxUrl) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let w = note.object as? NSWindow, w === model.window { model.closeRecovery(); model.shutdown(); ActiveDocument.shared.deactivate(model) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) { note in
            if let w = note.object as? NSWindow, w === model.window { ActiveDocument.shared.activate(model) }
        }
        .onChange(of: undoManager) { _, new in model.undoManager = new }
        .onChange(of: fileURL) { _, new in model.fileURL = new; RecentProjectsController.shared.record(url: new) }
    }
}

// MARK: - ツールバー

struct ToolbarBar: View {
    @ObservedObject var model: ProjectModel
    /// 解像度・fps の表示を出す最小のツールバー幅。これより狭いときは時刻の .help に回す。
    static let resolutionMinWidth: CGFloat = 1280
    static func showsResolution(forWidth w: CGFloat) -> Bool { w >= resolutionMinWidth }

    /// ツールバーのボタンの題(試験が「解像度・設定・書き出しがウィンドウに無い」ことを確かめるための一覧。解像度・設定・書き出しはメニューバーの「出力」へ移した)。
    enum Title {
        static let addMedia = "素材を追加", text = "テキスト", blur = "ぼかし範囲", split = "分割", delete = "削除"
        static let all = [addMedia, text, blur, split, delete]
    }

    /// ツールバーの SF Symbols(題と対)。
    enum Symbol {
        static let addMedia = "plus.rectangle.on.folder", text = "textformat", blur = "eye.slash", split = "scissors", delete = "trash"
    }

    /// アイコン + ラベルの標準スタイルのボタンの中身。
    private func label(_ title: String, _ symbol: String) -> some View {
        Label(L10n.t(title), systemImage: symbol)
    }

    var body: some View {
        HStack(spacing: 8) {
            Group {
                Button { model.chooseAndAddMedia() } label: { label(Title.addMedia, Symbol.addMedia) }
                    .help(L10n.t("画像・動画・音声を再生ヘッドの位置に追加(Finder からのドラッグ&ドロップも可)"))
                Button { model.addTextClip() } label: { label(Title.text, Symbol.text) }
                    .help(L10n.t("一番上のレイヤーに文字を追加"))
                Button { model.addBlurClip() } label: { label(Title.blur, Symbol.blur) }
                    .help(L10n.t("一番上のレイヤーにぼかし範囲を追加"))
            }
            .disabled(model.isLocked)
            Divider().frame(height: 18)
            Group {
                Button { model.splitSelected() } label: { label(Title.split, Symbol.split) }
                    .disabled(model.isLocked || !model.canSplit)
                    .help(L10n.t("選択中のクリップを再生ヘッドで分割(S)"))
                Button { model.deleteSelected() } label: { label(Title.delete, Symbol.delete) }
                    .disabled(model.isLocked || model.selectedClip == nil)
                    .help(L10n.t("選択中のクリップを削除(Delete)"))
            }
            Divider().frame(height: 18)
            // 再生コントロール(⏮ ▶ 時刻)は、プレビューの下ではなくここに置く。解像度・fps は下部のステータスバーへ移した
            TransportBar(model: model, showsResolution: false)
            Spacer(minLength: 12)
        }
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, MCDesign.Spacing.m)
        .padding(.vertical, MCDesign.Spacing.xs)
        .background(MCDesign.Color.barBackground.opacity(0.5))
    }
}

// MARK: - ステータスバー(ウィンドウ下部)

/// 左: 状態文(従来ツールバー右端にあった文と同じ出所)。右: クリップ数・解像度・fps。
struct StatusBar: View {
    @ObservedObject var model: ProjectModel

    /// 左に出す状態文。statusText が空のときは何も出さない(クリップ数は右に常時出す)。
    static func leftText(_ model: ProjectModel) -> String { model.statusText }
    static func clipCountText(_ n: Int) -> String { String(format: L10n.t("クリップ %d 個"), n) }

    var body: some View {
        HStack(spacing: MCDesign.Spacing.m) {
            Text(L10n.t(Self.leftText(model)))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: MCDesign.Spacing.m)
            Text(Self.clipCountText(model.project.allClips.count))
            Text(TransportBar.chipText(model))
        }
        .font(MCDesign.Font.subheadline)
        .monospacedDigit()
        .foregroundStyle(MCDesign.Color.textSecondary)
        .padding(.horizontal, MCDesign.Spacing.m)
        .padding(.vertical, MCDesign.Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MCDesign.Color.barBackground.opacity(0.5))
    }
}

// MARK: - 左パネル

/// 台本欄の説明と書き方の例(試験が内容を確かめる)。
enum ScriptHelp {
    static let caption = "1行に1セリフ。「キャラ名: 読み上げ文」でそのキャラが読み上げます。「キャラ名: 読み上げ文 | 字幕文」と書くと、字幕だけ別の文にできます（| のあとを空にすると字幕なし）。"
    static let placeholder = "キャラ1: こんにちは！\nキャラ2: 今日はよろしくお願いします | 今日はよろしく！\nキャラ1: （効果音だけ） |"
}

struct LeftPanel: View {
    @ObservedObject var model: ProjectModel
    @ObservedObject var speakers: SpeakerCatalog
    @Binding var scriptText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MCDisclosure("left.characters", defaultOpen: true) {
                HStack {
                    Text(L10n.t("キャラクター")).font(.headline)
                    Spacer()
                    Button(L10n.t("＋")) { model.addCharacter() }
                        .help(L10n.t("キャラクターを追加"))
                        .accessibilityLabel(L10n.t("キャラクターを追加"))
                }
            } content: {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(model.project.characters) { ch in
                            CharacterRow(ch: ch, speakerName: ch.speaker.flatMap { speakers.label(for: $0) }, selected: ch.id == model.effectiveSelectedCharId, canDelete: model.project.characters.count > 1,
                                         onDelete: { model.requestDeleteCharacter(ch.id) }) { model.selectCharacter(ch.id) }
                                .contextMenu {
                                    Button(L10n.t("このキャラを消す"), role: .destructive) { model.requestDeleteCharacter(ch.id) }
                                        .disabled(model.project.characters.count <= 1)
                                }
                        }
                    }
                }
                .frame(maxHeight: 176)
                .fixedSize(horizontal: false, vertical: model.project.characters.count <= 3)
            }
            TachieListSection(model: model).padding(.top, 10)
            Text(L10n.t("台本")).font(.headline).padding(.top, 14).padding(.bottom, 4)
            Text(ScriptHelp.caption)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 6)
            Button(L10n.t("AIでセリフ案を作る…")) { model.openDialogueSuggestionSheet() }
                .font(.caption)
                .padding(.bottom, 6)
            ZStack(alignment: .topLeading) {
                PlainTextEditor(text: $scriptText, font: NSFont.systemFont(ofSize: MCDesign.FontSize.body))
                    .padding(4)
                    .background(MCDesign.Color.fieldBackground)
                    .clipShape(RoundedRectangle(cornerRadius: MCDesign.Radius.control))
                    .overlay(RoundedRectangle(cornerRadius: MCDesign.Radius.control).stroke(MCDesign.Color.divider))
                if scriptText.isEmpty {
                    Text(ScriptHelp.placeholder)
                        .font(MCDesign.Font.body)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
            let missingExpressions = model.scriptMissingExpressions
            if !missingExpressions.isEmpty {
                Text(L10n.t("表情の画像が無い行: ") + missingExpressions.joined(separator: "、"))
                    .font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .help(L10n.t("表情の画像を差し替えるか、表情を消してください(キャラのパネルの「表情」)"))
            }
            if model.project.characters.isEmpty {
                Text(L10n.t("先にキャラクターを追加してください"))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
            Button {
                Task { await model.generateVoicesFromScript() }
            } label: {
                Text(L10n.t("台本から音声を作ってタイムラインに並べる"))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 8)
        }
        .padding(12)
    }
}

struct CharacterRow: View {
    let ch: Character
    /// VOICEVOX の話者一覧が読めていれば「キャラ2（ノーマル）」
    var speakerName: String?
    let selected: Bool
    /// 選択中の行だけに出す削除ボタン(右クリックのメニューと同じ操作)。キャラが 1 件のときは押せない。
    var canDelete = true
    var onDelete: (() -> Void)? = nil
    let action: () -> Void

    private var engineLabel: String { L10n.t(CharacterRowSubtitle.text(for: ch, speakerName: speakerName)) }

    var body: some View {
        ZStack(alignment: .trailing) {
            rowButton
            if selected, let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "xmark").font(MCDesign.Font.badge)
                }
                .buttonStyle(.borderless)
                .disabled(!canDelete)
                .help(L10n.t(canDelete ? "このキャラを消す" : "キャラクターが 1 件のときは消せません"))
                .accessibilityLabel(L10n.t("このキャラを消す"))
                .padding(.trailing, 8)
            }
        }
    }

    private var rowButton: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: ch.color)).frame(width: 11, height: 11)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ch.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(engineLabel).font(MCDesign.Font.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MCDesign.Color.control)
            .clipShape(RoundedRectangle(cornerRadius: MCDesign.Radius.control))
            .overlay(RoundedRectangle(cornerRadius: MCDesign.Radius.control).stroke(selected ? MCDesign.Color.selection : MCDesign.Color.separator, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 中央(プレビュー + 再生バー)

struct CenterPanel: View {
    @ObservedObject var model: ProjectModel

    var body: some View {
        VStack(spacing: 0) {
            PreviewView(project: model.project, time: model.currentTime, assets: model.assets, model: model, epoch: model.previewEpoch)
            .overlay {
                // クリップが 1 つも無いときだけ出す案内(クリックは通す。書き出しには関係しない SwiftUI の重ね表示)。
                if model.project.allClips.isEmpty {
                    QuickStartHint()
                        .padding(14)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                        .environment(\.colorScheme, .dark)
                        .allowsHitTesting(false)
                }
            }
            .padding(4)
        }
    }
}

struct TransportBar: View {
    @ObservedObject var model: ProjectModel
    /// false なら解像度・fps を行に出さず、時刻の .help に回す(狭い幅)。
    var showsResolution = true

    /// 再生バーの固定の題(解像度ピッカーは「出力」メニューへ移した)。
    enum Title {
        static let toStart = "⏮", play = "▶", pause = "⏸"
        static let all = [toStart, play, pause]
    }

    /// 再生バーの SF Symbols。
    enum Symbol {
        static let toStart = "backward.end.fill", play = "play.fill", pause = "pause.fill"
    }

    static func chipText(_ model: ProjectModel) -> String { VideoText.chip(width: model.project.width, height: model.project.height, fps: model.project.fps) }

    var body: some View {
        HStack(spacing: 10) {
            Button { model.playback.goToStart() } label: { Image(systemName: Symbol.toStart) }
                .help(L10n.t("先頭へ(Home)"))
                .accessibilityLabel(L10n.t("先頭へ"))
            Button { model.playback.togglePlay() } label: { Image(systemName: model.isPlaying ? Symbol.pause : Symbol.play) }
                .help(L10n.t("再生 / 一時停止(Space)"))
                .accessibilityLabel(L10n.t(model.isPlaying ? "一時停止" : "再生"))
                .disabled(model.isLocked)
            Text("\(timecode(model.currentTime)) / \(timecode(model.project.endTime))")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(showsResolution ? "現在の時刻 / 全体の長さ" : "現在の時刻 / 全体の長さ。" + Self.chipText(model))
            // 解像度・fps は映像の上に重ねず、再生コントロールの時刻の右に小さく出す(狭い幅では省く)
            if showsResolution {
                Text(Self.chipText(model))
                    .font(MCDesign.Font.subheadline)
                    .foregroundStyle(MCDesign.Color.textTertiary)
                    .lineLimit(1)
                    .help(L10n.t("プロジェクトの解像度とフレームレート(出力メニューで変えられます)"))
            }
        }
    }
}

// MARK: - オーバーレイとシート

struct BusyOverlay: View {
    let message: String?
    /// 取り消せる処理(AI への問い合わせ)のときだけ。
    var onCancel: (() -> Void)? = nil
    var body: some View {
        if let message {
            ZStack {
                Color.black.opacity(0.55).ignoresSafeArea()
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text(message).multilineTextAlignment(.center).font(.system(size: 14))
                    if let onCancel { Button(L10n.t("キャンセル"), action: onCancel).keyboardShortcut(.cancelAction) }
                }
                .padding(24)
                .frame(minWidth: 280)
                .background(RoundedRectangle(cornerRadius: 10).fill(MCDesign.Color.window))
                .shadow(radius: 20)
            }
        }
    }
}

struct ExportSheet: View {
    @ObservedObject var model: ProjectModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t(model.exportTitle)).font(.headline)
            if !model.exportNotice.isEmpty {
                Text(model.exportNotice).font(.caption).foregroundStyle(.orange).frame(width: 320, alignment: .leading)
            }
            ProgressView(value: model.exportProgress).frame(width: 320)
            HStack {
                Text("\(Int((model.exportProgress * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button(L10n.t("キャンセル")) { model.cancelExport() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .interactiveDismissDisabled()
    }
}

// MARK: - 時間を指定して移動 / マーカーの名前変更(M7)

/// 「時間を指定して移動…」(⌘J)。`12.5` `1:23` `1:23.5` `00:01:23.50` を受ける。Return で決定、Esc で取り消し。
struct JumpToTimeSheet: View {
    @ObservedObject var model: ProjectModel
    @State private var text = ""
    @State private var failed = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("時間を指定して移動")).font(.headline)
            TextField(L10n.t("例: 12.5 / 1:23 / 1:23.5 / 00:01:23.50"), text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 340)
                .focused($focused)
                .onSubmit { commit() }
                .onChange(of: text) { _, _ in failed = false }
            if failed {
                Text(L10n.t("時間を読み取れませんでした。例: 12.5(秒)・1:23(分:秒)・00:01:23.50(時:分:秒)")).font(.caption).foregroundStyle(.red)
            } else {
                Text(String(format: L10n.t("全体の長さ %@。範囲を超えた値は先頭か末尾に収めます。"), timecode(model.project.endTime))).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(L10n.t("キャンセル")) { model.showJumpSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.t("移動")) { commit() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .onAppear { text = timecode(model.currentTime); focused = true }
    }

    private func commit() { failed = !model.commitJump(text) }
}

/// 「マーカーを名前変更…」。
struct RenameMarkerSheet: View {
    @ObservedObject var model: ProjectModel
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("マーカーの名前")).font(.headline)
            TextField(L10n.t("名前"), text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 300)
                .focused($focused)
                .onSubmit { commit() }
            HStack {
                Spacer()
                Button(L10n.t("キャンセル")) { model.renamingMarkerId = nil }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.t("変更")) { commit() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .onAppear {
            name = model.project.markers.first { $0.id == model.renamingMarkerId }?.name ?? ""
            focused = true
        }
    }

    private func commit() {
        if let id = model.renamingMarkerId { model.renameMarker(id: id, to: name) }
        model.renamingMarkerId = nil
    }
}

// MARK: - ドロップされたファイルの取り出し

enum DropLoader {
    /// NSItemProvider から file URL を取り出す(順番はそのまま)。取り出せる物があれば true。
    static func loadFileURLs(_ providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) -> Bool {
        let list = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !list.isEmpty else { return false }
        var urls = [URL?](repeating: nil, count: list.count)
        let group = DispatchGroup()
        let lock = NSLock()
        for (i, p) in list.enumerated() {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                lock.withLock { urls[i] = url }
                group.leave()
            }
        }
        group.notify(queue: .main) { completion(urls.compactMap { $0 }) }
        return true
    }
}
