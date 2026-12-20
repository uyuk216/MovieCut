import Foundation
import Combine
import AppKit
import AVFoundation
import MovieCutCore

/// アプリ全体で 1 つだけ持つもの(VOICEVOX エンジンは終了時に止める)。
enum AppServices {
    static let engine = VoicevoxEngine()
    /// プラグインの置き場(`Application Support/MovieCut/Plugins`。版ごとのフォルダ名は DataLocations に従う)。
    static var pluginsDirectory: URL { DataLocations.current.root.appendingPathComponent("Plugins", isDirectory: true) }
    /// プラグインホストを作る。組み込みの VOICEVOX / AquesTalk プラグインと、プラグインフォルダの探索結果を登録する(探索の失敗は無視)。
    static func makePluginHost(for project: Project) -> PluginHost {
        let dir = pluginsDirectory
        let loader = BuiltinPluginLoader([
            VoicevoxPlugin.manifest.id: {
                LoadedPlugin(manifest: VoicevoxPlugin.manifest, directory: dir, voiceProvider: VoicevoxPluginProvider(project: project, engine: AppServices.engine))
            },
            AquesTalkPlugin.manifest.id: {
                LoadedPlugin(manifest: AquesTalkPlugin.manifest, directory: dir, voiceProvider: AquesTalkPluginProvider(project: project))
            },
            CoeiroinkPlugin.manifest.id: {
                LoadedPlugin(manifest: CoeiroinkPlugin.manifest, directory: dir, voiceProvider: CoeiroinkPlugin.makeAutoProvider())
            },
            SharevoxPlugin.manifest.id: {
                LoadedPlugin(manifest: SharevoxPlugin.manifest, directory: dir, voiceProvider: SharevoxPlugin.makeProvider())
            },
            InvertEffectPlugin.manifest.id: {
                LoadedPlugin(manifest: InvertEffectPlugin.manifest, directory: dir, effectProvider: InvertEffectProvider())
            },
            PosterizeEffectPlugin.manifest.id: {
                LoadedPlugin(manifest: PosterizeEffectPlugin.manifest, directory: dir, effectProvider: PosterizeEffectProvider())
            },
            GIFExportPlugin.manifest.id: {
                LoadedPlugin(manifest: GIFExportPlugin.manifest, directory: dir, exportBackend: GIFExportBackend())
            },
            ProjectInfoExportPlugin.manifest.id: {
                LoadedPlugin(manifest: ProjectInfoExportPlugin.manifest, directory: dir, exportBackend: ProjectInfoExportBackend())
            }
        ])
        let host = PluginHost(loader: loader)
        host.register(manifest: VoicevoxPlugin.manifest, directory: dir)
        host.register(manifest: AquesTalkPlugin.manifest, directory: dir)
        host.register(manifest: CoeiroinkPlugin.manifest, directory: dir)
        host.register(manifest: SharevoxPlugin.manifest, directory: dir)
        host.register(manifest: InvertEffectPlugin.manifest, directory: dir)
        host.register(manifest: PosterizeEffectPlugin.manifest, directory: dir)
        host.register(manifest: GIFExportPlugin.manifest, directory: dir)
        host.register(manifest: ProjectInfoExportPlugin.manifest, directory: dir)
        // 組み込みを先に登録する: 探索で見つかった外部マニフェストが組み込みと
        // 同じ id や担当 engine を名乗っても横取りできないように(全体精査 領域7 B-1)。
        // 登録は同 id 先勝ちで、解決も登録順の最初に当たったものが使われる。
        host.register(PluginDiscovery.discover(in: [dir]))
        return host
    }
    /// プラグインエフェクトのプロバイダ一覧(F-1 配線。プレビュー・書き出しの Renderer へ渡す)。
    /// エフェクトプロバイダはプロジェクトに依存しない組み込み 2 件(色反転・ポスタリゼーション)なので、
    /// ホストは 1 度だけ作って使い回す。プラグインが無い環境では空になり、描画は従来と完全一致する。
    static let pluginEffectProviders: [any VideoEffectProviding] = makePluginHost(for: Project.new()).allEffectProviders()
    /// プラグインエフェクトの記述子一覧(メニュー・インスペクタの表示用。実体は上のプロバイダと同じ組み込み分)。
    static let pluginEffectDescriptors: [PluginEffectDescriptor] = makePluginHost(for: Project.new()).effectDescriptors()
    /// VST3 音声プロバイダ(再生・書き出し・測定・試聴で共有する 1 つだけの生成元)。
    /// 生成経路は Core の `VST3EffectProvider.standard()`(= `VST3Panel` と同じ標準スキャン)に一本化し、
    /// ここ以外で組み立てない。スキャンはメタ情報だけを読むので軽い。プラグインが無い環境では
    /// 空のプロバイダになり、すべての経路の音は従来と一致する。
    static let vst3EffectProvider: VST3EffectProvider = VST3EffectProvider.standard()
    /// プラグイン書き出し形式の記述子一覧(出力メニューの表示用)。
    static let pluginExportFormats: [ExportFormatDescriptor] = makePluginHost(for: Project.new()).exportFormatDescriptors()
    /// 作業メモリの予算(キャッシュが経由する単一の管理)。上限は総 RAM から決める(24GB 以上の Mac は上限なし)。
    static let cacheBudget = CacheBudgetManager(limitBytes: MemoryBudget.currentLimitBytes(platform: .mac))
    /// メモリ逼迫の監視(警告・緊急で予算のキャッシュを全放出)。起動時に `start()` する。
    static let memoryPressure = MemoryPressureMonitor(manager: cacheBudget)
    /// 画面のドッキング(パネルの配置)。アプリ全体で 1 つ。静かな検証(MC_DEBUG_*)では UserDefaults に書かない。試験は差し替える。
    @MainActor static var panelDock: DockStore = makePanelDock()
    @MainActor static func makePanelDock(defaults: UserDefaults? = DebugHooks.isQuiet ? nil : DataLocations.current.defaults) -> DockStore {
        let s = DockStore(defaults: defaults)
        s.onChange = { ActiveDocument.shared.refresh() }
        return s
    }
    /// VOICEVOX の話者一覧(キャラの一覧とプロパティ欄で共有)。
    @MainActor static let speakers = SpeakerCatalog()
    /// 一度だけ出すお知らせ(Kyoko の代用など)。アプリを起動している間に 1 回。
    @MainActor static let notices = OneTimeNotices()
    /// Dock アイコンの進行バー(書き出し中)。
    @MainActor static let dock = DockProgressController(tile: NSApp?.dockTile)
    /// 書き出しキュー(アプリ全体で 1 つ。書類を切り替えても、待っている件は続く)。
    @MainActor static let exportQueue = ExportQueueController()
    /// 起動時の依存チェックとバナー(アプリ全体で 1 つ。閉じたらこの起動中は出さない)。
    @MainActor static let deps = DependencyNoticeCenter(checker: DependencyNoticeCenter.debugChecker() ?? { p in await DependencyStatus.check(project: p) })
}

/// 解像度のプリセット(renderer.js の #res-select と同じ並び)。
enum ResolutionPresets {
    static let items: [(key: String, label: String)] = [
        ("1366x768", "1366×768"),
        ("1280x720", "HD 1280×720"),
        ("1920x1080", "FHD 1920×1080"),
        ("2560x1440", "WQHD 2560×1440"),
        ("3840x2160", "4K 3840×2160"),
        ("5120x2880", "5K 5120×2880"),
        ("7680x4320", "8K 7680×4320"),
    ]
    static let customKey = "custom"
    static func isPreset(_ key: String) -> Bool { items.contains { $0.key == key } }
}

/// 書き出しの結果。
enum ExportOutcome {
    case success(URL)
    case cancelled
    case failure(Error)
}

/// 動画設定シートの下書き。
struct VideoSettingsDraft: Equatable {
    var width: Int
    var height: Int
    var fps: Double
    var bg: String
    var codec: String
    var container: OutputContainer
    var voicevoxUrl: String
    var aquestalkCommand: String

    init(_ p: Project) {
        width = p.width; height = p.height; fps = p.fps; bg = p.bg; codec = p.codec; container = p.container
        voicevoxUrl = p.voicevoxUrl; aquestalkCommand = p.aquestalkCommand
    }
}

/// 声を作る間、進み具合を知らせるためにくるむ VoiceProvider。
final class ProgressVoiceProvider: VoiceProvider {
    let inner: VoiceProvider
    let total: Int
    let report: (String) -> Void
    private var index = 0
    private let lock = NSLock()

    init(inner: VoiceProvider, total: Int, report: @escaping (String) -> Void) {
        self.inner = inner; self.total = total; self.report = report
    }

    func synthesize(character: Character, text: String, in directory: URL) async throws -> VoiceResult {
        let n: Int = lock.withLock { index += 1; return index }
        let shown = text.count > 40 ? String(text.prefix(40)) + "…" : text
        report("音声を作っています \(n)/\(total)\n\(character.name): \(shown)")
        return try await inner.synthesize(character: character, text: text, in: directory)
    }
}

/// プロジェクトの写し(どのスレッドからでも読める)。保存は SwiftUI が主スレッド以外から snapshot を呼び、
/// そのあいだ主スレッドは保存の完了を待つので、snapshot が主スレッドを待つとデッドロックする。そのための写し。
final class ProjectMirror: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Project
    private var script: String
    private var folder: String?
    init(_ p: Project) { value = p; script = p.scriptText }
    /// タイムラインの編集(台本の文字は変えない。台本は `setScript` が持つ)。
    func set(_ p: Project) { lock.withLock { value = p } }
    func setScript(_ s: String) { lock.withLock { script = s } }
    /// 保存する中身: 編集の最新 + 台本の最新。
    func get() -> Project { lock.withLock { var p = value; p.scriptText = script; return p } }
    /// 保存先のフォルダ(相対パスの素材の基準)。未保存の書類は nil。
    func setFolder(_ f: String?) { lock.withLock { folder = f } }
    var projectFolder: String? { lock.withLock { folder } }
}

/// 1 つのドキュメントの状態。すべての編集は `edit(_:_:)` を通し、UndoManager に登録する(Project 全体のスナップショット式)。
@MainActor
final class ProjectModel: ObservableObject {
    @Published var project: Project {
        // タイムラインが「変わったか」を安く調べるための通し番号
        // 複合クリップの中に入っているあいだ、`project` は「中身を見せるための見え方」。根(書類全体)へ戻して写す
        didSet {
            projectRevision &+= 1
            if !compoundPath.isEmpty, let r = scopeRoot, let e = CompoundScope.embed(view: project, into: r, path: compoundPath) { scopeRoot = e }
            mirror.set(rootProject)
            schedulePrewarm()
        }
    }
    /// 「複合クリップの中を編集」で入っている複合クリップの id(外側から順)。空なら書類の一番上。
    @Published var compoundPath: [String] = []
    /// 中に入っているあいだの書類全体(根)。入っていないときは nil。
    var scopeRoot: Project?
    /// 「シーンを開いて編集」で入っているシーンの id(W3-01)。入っていないときは nil。複合スコープとは同時に入らない(入る側で断る)。
    @Published var editingSceneId: String? = nil
    /// シーンの中にいるあいだの書類全体(根)。入っていないときは nil。
    var sceneScopeRoot: Project?
    /// 書類全体(中に入っていても根を返す。保存・Undo・書き出しの単位)。
    var rootProject: Project {
        let base = compoundPath.isEmpty ? project : (scopeRoot ?? project)
        if let sid = editingSceneId, let sr = sceneScopeRoot, let e = SceneScope.embed(view: base, into: sr, sceneId: sid) { return e }
        return base
    }
    nonisolated let mirror: ProjectMirror
    /// 保存・自動保存のときの素材フィンガープリントの記録(ハッシュの読み直しを減らす)。保存の写しを作る側からも読める。
    nonisolated let fingerprintCache = MediaFingerprintCache()
    /// メディアインテリジェンス検索(第 1 段)の元になる文字起こしの保存庫(再構築可能なキャッシュ)。
    nonisolated let mediaTranscriptStore = MediaTranscriptStore.standard
    private(set) var projectRevision = 0
    /// 欠け素材・台本の表情画像の確認で使う、ファイルの存在確認の写し(BC11-02/03)。
    let existsMemo = ExistsMemo()
    /// 欠け素材の有無の写しと、それを計算したときの `projectRevision`(BC11-02)。
    var missingMediaCache: (revision: Int, value: Bool)?
    /// 台本の表情画像が無い行の写しと、計算したときの版(BC11-03)。
    var scriptMissingCache: (project: Int, script: Int, value: [String])?
    /// 自動保存(復元の写し)の持ち主の番号と、最後に写したときの版・タイマー。
    let recoverySessionID = UUID().uuidString
    var recoveryWrittenRevision: Int?
    var recoveryTimer: Timer?
    /// 写しの符号化・書き込み・削除を順番に行う直列キュー(主スレッドを止めない)。
    nonisolated let recoveryQueue = DispatchQueue(label: "jp.local.moviecut.autosave", qos: .utility)
    var recoveryWriteInFlight = false
    /// 写しを消すたびに増やす(消す前に始めた書き込みの結果を捨てるため)。
    var recoveryEpoch = 0
    /// 書き込みの失敗の数え方(続けて失敗したら 1 度だけ状態欄に知らせる)。
    var recoveryFailures = AutosaveRecovery.FailureTracker()
    /// 復元で開いた書類は、保存するまで「編集済み」扱い(写しを消さない)。
    var restoredFromRecovery = false
    /// 復元した書類を編集済みにしたか(B1: WindowAccessor から 1 度だけ)。
    var restoredEditedMarked = false
    /// 復元した旧写しの削除の確認が届いたか(B2: 新写しの書き込み・実ファイルへの保存・閉じるのいずれかで 1 度だけ)。
    var restoredCopyConfirmed = false
    /// ドラッグ中の編集の出発点(M4a。ドラッグの間は Undo に積まず、離したときに 1 回だけ登録する)。
    var gestureBase: Project?
    @Published var selectedClipId: String? {
        // クリップを選んだら、プロパティ欄はキャラの表示をやめてクリップの表示にする
        didSet {
            if selectedClipId != nil { characterPanelActive = false; selectedLayerIndex = nil; selectedTachieId = nil }
            if selectedClipId != oldValue { focusedAnimatableKey = nil }
            // A6: 複数選択。主(selectedClipId)を直接入れ替えたときは単一選択に戻す(setSelection は先に集合を入れるので、含まれていれば残す)
            if let id = selectedClipId {
                if !selectedClipIDs.contains(id) { selectedClipIDs = [id] }
            } else if !selectedClipIDs.isEmpty {
                selectedClipIDs = []
            }
        }
    }
    /// A6: 選んでいるクリップの全部(主を含む)。単一選択のときは主だけ。主が nil なら空。
    @Published var selectedClipIDs: Set<String> = []
    /// クリップのダブルクリックで増える。プロパティ欄の文字入力が、増えたらフォーカスを取る。
    @Published var textFocusRequest = 0
    /// A6: ヘッダーを押して選んだレイヤー(貼り付けの行き先)。クリップを選ぶと外れる。
    @Published var selectedLayerIndex: Int?
    /// A6: コピーしたクリップ(アプリ内。一般のペーストボードにも JSON で書く)。
    var clipClipboard: ClipClipboard?
    /// A6: クリップをコピーする先のペーストボード(テストでは専用のものに差し替える)。
    var clipPasteboard: NSPasteboard = .general
    /// テキスト(チャプター・タイトル案・検出文字・使用クリップ一覧)をコピーする先のペーストボード(テストでは専用のものに差し替える)。
    var textPasteboard: NSPasteboard = .general
    /// 最後に触った(◇ を押した・値を編集した)動かせる項目。メニューの「キーフレームを追加/削除」などの対象(無ければ全項目)。
    @Published var focusedAnimatableKey: String?
    /// 文字スタイルの保存先(アプリ全体で共有。テストでは専用のものに差し替える)。
    var textStyles: TextStyleStore = .shared
    /// 「エフェクトのコピー」で覚えたエフェクト(貼り付けで、選択クリップの後ろに足す。キーフレームは付いてこない)。
    @Published var effectClipboard: [Effect] = []
    @Published var selectedCharId: String?
    /// 左の一覧でキャラを選んだ状態(クリップが選ばれていなければ、プロパティ欄にキャラの設定が出る)。
    @Published var characterPanelActive = false
    /// 左の一覧で選んだ立ち絵素材(クリップもキャラも選ばれていなければ、プロパティ欄に立ち絵の設定が出る)。
    @Published var selectedTachieId: String?
    /// タイムラインで中身を開いている立ち絵クリップ(表示だけの状態。保存しない)。
    @Published var expandedTachieClipIds: Set<String> = []
    /// 「このキャラを消す」の確認待ち(確認の警告を出す)。
    @Published var pendingDeleteCharId: String?
    @Published var currentTime: Double = 0
    @Published var isExporting = false
    @Published var statusText = ""
    @Published var exportProgress: Double = 0
    /// オブジェクトトラッキング(W3-03)実行中の進捗(0〜1。nil なら実行していない)。
    @Published var objectTrackingProgress: Double? = nil
    /// 「動きに追従」の処理中(二重起動のガード)。
    var isMotionTracking = false
    /// 画面分割の適用待ち(素材の縦横比を背景で調べている間。再入のガードと、テストが完了を待つための入れ物)。
    var splitLayoutTask: Task<Void, Never>?
    /// 実行中の追跡セッション(キャンセル用。保存しない)。
    var objectTrackingSession: ObjectTrackingSession? = nil
    /// 3D カメラ解析(フェーズ1)実行中の進捗(0〜1。nil なら実行していない)。
    @Published var cameraAnalysisProgress: Double? = nil
    /// 3D カメラ解析の処理中(二重起動のガード)。
    var isCameraAnalyzing = false
    /// 実行中の 3D カメラ解析セッション(キャンセル用。保存しない)。
    var cameraAnalysisSession: CameraAnalysisSession? = nil
    /// オブジェクトマスク作成中の進捗(0〜1。nil なら実行していない)。
    @Published var objectMaskProgress: Double? = nil
    /// 実行中のオブジェクトマスク作成セッション(キャンセル用。保存しない)。
    var objectMaskSession: ObjectTrackingSession? = nil
    /// プレビューで対象をクリック指定する待ち状態のクリップ(nil なら待ち状態でない。保存しない)。
    @Published var objectMaskPickingClipId: String? = nil
    /// 当てはめ(仕様12)の自動検出候補と、その土台クリップ。保存しない。
    @Published var screenFitCandidates: [ScreenFitCandidate] = []
    @Published var screenFitCandidateClipId: String? = nil
    /// 当てはめ拡張: 任意輪郭・顔の自動認識候補。保存しない。
    @Published var screenFitContourCandidates: [ScreenFitContourCandidate] = []
    @Published var screenFitFaceCandidates: [ScreenFitFaceCandidate] = []
    /// インスペクタで開いている当てはめ先。保存しない。
    @Published var screenFitSelectedRegionId: String? = nil
    /// オブジェクトマスクの矩形指定の下書き(キャンバスに対する割合・左上原点。保存しない)。
    var objectMaskSeedRect = TrackRect(x: 0.35, y: 0.35, w: 0.3, h: 0.3)
    /// 声を作っている間のメッセージ(nil なら作っていない)。
    @Published var busyMessage: String?
    @Published var errorMessage: String?
    @Published var errorTitle = "エラー"
    /// 「解像度を入力」「フレームレートを入力」のシート。
    @Published var showResolutionSheet = false
    @Published var showFpsSheet = false
    /// クリップ ▸ 縦動画に自動リフレーム のオプションシート。
    @Published var showReframeSheet = false
    /// 出力 ▸ ラウドネスを測る…(プロジェクトの音の全体を測って見せる)
    @Published var showLoudnessSheet = false
    @Published var showTrackMixerSheet = false
    /// 表示 ▸ スコープ…(今のプレビューのコマの波形・ヒストグラム)
    @Published var showScopeSheet = false
    /// 表示 ▸ スコープパネル(画面の下に常駐。アプリ側の設定で、プロジェクトには書かない)
    @Published var showScopePanel: Bool = DataLocations.current.defaults.bool(forKey: "scopePanelVisible") {
        didSet { DataLocations.current.defaults.set(showScopePanel, forKey: "scopePanelVisible") }
    }
    /// 位置合わせガイド（マッチカット支援、仕様 06）のシート。
    @Published var showMatchGuideSheet = false
    /// 位置合わせガイドをプレビューに出すか（アプリ側の表示状態。プロジェクトには書かない）。
    @Published var matchGuideShown = true
    /// 基準画像をプレビューへ半透明で重ねるか（同上）。
    @Published var matchGuideImageShown = false
    /// 基準画像の重ねの濃さ 0...1（同上）。
    @Published var matchGuideImageOpacity: Double = 0.5
    /// 合わせ込み作業中の対象枠（保存しない作業中の状態。仕様 S-01）。
    @Published var matchGuideTargetBox: MatchGuideBox? = nil
    /// 擬似カメラロール（仕様 07）のシート。
    @Published var showPseudoCameraSheet = false
    /// 擬似カメラロールの窓を主プレビューへ重ねて出すか（アプリ側の表示状態。プロジェクトには書かない）。
    @Published var pseudoCameraWindowShown = true
    /// 擬似カメラロールの追従生成の進捗（実行中だけ 0〜1）。
    @Published var pseudoCameraProgress: Double? = nil
    /// 擬似カメラロールの生成セッション（キャンセル旗）。
    var pseudoCameraSession: ObjectTrackingSession? = nil
    /// 出力 ▸ 書き出しキューを表示… / 素材ブラウザ(ファイル ▸ 素材ブラウザを開く…)のシート。
    @Published var showExportQueueSheet = false
    @Published var showAudioLibrary = false
    /// 「時間を指定して移動…」のシート。
    @Published var showJumpSheet = false
    /// 「字幕を追加…」のシート。直すときは対象の文字クリップの id を入れる(新規なら nil)。
    @Published var showSubtitleSheet = false
    /// クリップ ▸ 立ち絵を追加… のシート。
    @Published var showTachieSheet = false
    /// 立ち絵パーツのフォルダに大きさの違う画像のグループが複数あるときの、取り込みシート(nil = 出さない)
    @Published var rigGroupPlan: RigGroupPlan?
    var subtitleSheetTargetId: String?
    /// クリップ ▸ ロール編集… / スリップ編集… のシート(コマ数で境界・素材の区間をずらす)。
    @Published var showRollSheet = false
    @Published var showSlipSheet = false
    @Published var showSlideSheet = false
    @Published var showSplitEditSheet = false
    /// 「読み辞書を編集…」のシート。
    @Published var showDictionarySheet = false
    /// 「無音をカット…」のシートと、その対象のクリップ。
    @Published var showSilenceSheet = false
    /// ファイル ▸ 画面を収録… のシート(フェーズ D-2)。
    @Published var showScreenRecordingSheet = false
    /// ファイル ▸ ボイスオーバー・カメラを収録… のシート(第5波)。
    @Published var showCaptureRecordingSheet = false
    /// クリップ ▸ 素材を挿入・上書き… のシート(第5波)と、開いたときの素材・開始位置(マッチフレームから開くときに入る)。
    @Published var showSourceEditSheet = false
    var sourceEditRequest: SourceEditRequest?
    var silenceClipId: String?
    /// 「シーンで分割…」のシートと、その対象のクリップ。
    @Published var showSceneSheet = false
    var sceneClipId: String?
    /// 「選択クリップを音階で複製…」「ビートに合わせてクリップを並べる…」のシートと、その対象のクリップ。
    @Published var showScaleSheet = false
    var scaleClipId: String?
    @Published var showBeatPlaceSheet = false
    var beatPlaceClipId: String?
    @Published var showIntervalPlaceSheet = false
    var intervalPlaceClipId: String?
    @Published var showSequencePlaceSheet = false
    /// 「画像を切り抜いて素材にする…」のシートと、その対象(元の画像・大きさ・初期の範囲)。
    @Published var showImageCropSheet = false
    var imageCropSource: URL?
    var imageCropSize: (width: Int, height: Int) = (0, 0)
    var imageCropInitial: ImageCrop.PixelRect?
    /// 「動画を切り出して素材にする…」(X2)のシートと、その対象(元の動画・長さ・初期の範囲(素材の秒))。
    @Published var showVideoCropSheet = false
    var videoCropSource: URL?
    /// 直近の切り出しが失敗した理由(シート内に出す)。成功・開始時は nil。
    @Published var videoCropFailure: String?
    /// 切り出しの実行中(再入して並行に走らせない)。
    var videoCropInFlight = false
    /// 直近のサブクリップ一括作成が 0 件だった理由(シート内に出す)。成功・開始時は nil。
    var lastSubclipFailure: String?
    var videoCropSourceDuration: Double = 0
    var videoCropInitial: (start: Double, end: Double)?
    var sequencePlaceClipIds: Set<String> = []
    @Published var showFillerSheet = false {
        didSet { if !showFillerSheet { fillerScannedClip = nil } }  // 閉じたら古いスキャン時のクリップを残さない
    }
    @Published var thumbnailMaker: ThumbnailMakerSession?
    var fillerClipId: String?
    /// フィラー語を探し始めたときのクリップ。カット時に変わっていたら(解析中にトリム・分割・移動)ずれるので捨てる。
    var fillerScannedClip: Clip?
    /// 「Remixツール…」のシートと、その対象のクリップ。
    @Published var showRemixSheet = false
    var remixClipId: String?
    @Published var showTranscriptEditSheet = false
    var transcriptEditClipId: String?
    /// 「検索と置換…」のシート(テロップとセリフの一括置換)。
    @Published var showFindSheet = false
    /// 出力 ▸ 素材の内容を検索…(メディアインテリジェンス検索 第 1 段)のシート。
    @Published var showMediaSearchSheet = false
    /// 出力 ▸ 使用クリップ一覧…(表・TSV コピー・CSV 書き出し)のシート。
    @Published var showClipListSheet = false
    /// クリップ ▸ シーン一覧…(W3-01: シーンの作成・名前変更・複製・削除・配置・開く)のシート。
    @Published var showSceneListSheet = false
    /// クリップ ▸ 台本を編集…(ボイスクリップの一覧編集)のシート。
    @Published var showScriptTableSheet = false
    /// AIでセリフ案を作る(W3-08)のシート。
    @Published var showDialogueSuggestionSheet = false
    /// AIでラフカットを作る(第 1 版)のシート。
    @Published var showAIRoughCutSheet = false
    /// クリップ ▸ 話者分離…(W3-27)のシート。
    @Published var showDiarizationSheet = false
    /// 同じセリフのテイク比較シート(表示の状態)と、試聴の出口・鳴らしているテイクの id
    @Published var showTakeSheet = false
    @Published var takePlayingId: String?
    @Published var showSubclipSheet = false
    /// 候補クリップの比較(オーディション)中の状態と、素材の長さを測る手段(テストでは差し替える)
    @Published var candidateSession: CandidateSession?
    var candidateProbe: (URL, ClipType) async -> Double? = { url, kind in await ClipEditing.probeDuration(url: url, kind: kind) }
    var takePlayer: AuditionPlaying = AVAuditionPlayer()
    /// 出力 ▸ 注記一覧…(注記のあるクリップの表・テキストと CSV の書き出し)のシート。
    @Published var showNoteListSheet = false
    @Published var showUnusedMediaSheet = false
    /// 出力 ▸ プロキシを管理…(素材ごとのプロキシ・外部の関連付け・削除)のシート。
    @Published var showProxySheet = false
    /// 素材の場所の再指定の結果(つながった・見つからなかった)。出すと結果のシートを表示する。
    @Published var relinkReport: MediaRelinkReport?
    /// 名前を変えているマーカー(シートを出す)。
    @Published var renamingMarkerId: String?
    /// レビューコメント一覧シートの表示。
    @Published var showReviewCommentsSheet = false
    /// 左の台本欄の文字(ツールバー・メニューの「台本から音声を作る」が読む)。
    /// 保存するプロジェクトの一部(`Project.scriptText`)。Undo の対象にはしない(文字の Undo は TextEditor が持つ)が、変えたら書類を編集済みにする。
    /// 本体は `mirror`(保存・自動保存はそこから読む)。`project.scriptText` は開いたときの値のまま古くなるので読まない。
    @Published var scriptText = "" {
        didSet {
            guard scriptText != oldValue else { return }
            mirror.setScript(scriptText)
            scriptRevision &+= 1
            noteDocumentChanged(undoing: false, redoing: false)
        }
    }
    /// 台本を変えた回数(自動保存が「変わったか」を見るのに使う)。
    private(set) var scriptRevision = 0
    /// 保存・復元の写しに入れるプロジェクト(台本の最新を含む)。
    var savedProject: Project { var p = rootProject; p.scriptText = scriptText; return p }
    /// タイムラインの拡大率(pt/秒)と吸着(M4 のドラッグで使う)。
    @Published var pps: Double = TimelineLayout.defaultPps
    @Published var snapEnabled = true
    /// リップルトリムが、同じレイヤーだけでなくすべてのレイヤーの後ろのクリップを動かす(表示の設定。保存しない)。
    @Published var rippleTrimAllLayers = false
    /// クリップ ▸ マルチカメラを作る… / マルチカメラ切替… のシート(作る対象の選択は開くときに控える)。
    @Published var showMulticamCreateSheet = false
    @Published var showMulticamSwitchSheet = false
    var multicamCreateIds: Set<String> = []
    @Published var isPlaying = false
    /// 書き出し範囲だけをループ再生する(表示の状態。プロジェクトには保存せず、Undo にも載せない)。
    @Published var rangeLoop = false
    /// トリム点・選択クリップの反復再生の範囲(表示の状態。保存せず Undo にも載せない。止まると nil に戻る)。
    @Published var trimLoop: ExportRange?
    /// 範囲選択(ルーラーの ⌥ ドラッグ。表示の状態。保存せず Undo にも載せない)。範囲の削除・範囲内のクリップ選択の対象。
    @Published var rangeSelection: RangeSelection?
    /// 重なったクリップの音だけの試聴(表示の状態。保存せず Undo にも載せない)。オンの間、止まっている再生位置を動かすと対象のクリップだけが短く鳴る。
    @Published var auditionOn = false
    /// 試聴している(solo にしている)クリップの id。
    @Published var auditionClipId: String?
    /// 試聴の音の出口(テストでは差し替える)と、鳴らす準備の仕事・通し番号・いま鳴らしている一時ファイル。
    var auditionPlayer: AuditionPlaying = AVAuditionPlayer()
    var auditionTask: Task<Void, Never>?
    var auditionSeq = 0
    var auditionFile: URL?
    /// 増やすと、同じ時刻でもプレビューを描き直す(再生を止めたとき)。
    @Published var previewEpoch = 0

    /// 保存先(ドキュメントから渡される。無題なら nil)。フォルダは保存の写し(主スレッド以外から読む)にも渡す。
    var fileURL: URL? {
        didSet {
            mirror.setFolder(fileURL?.deletingLastPathComponent().path)
            proxyFolderDidChange(from: oldValue)
        }
    }
    /// 開いたときの「欠けた素材」案内を出したか(書類ごとに 1 回だけ)。
    var offeredMissingMediaOnOpen = false
    /// 新しい版の形式のファイルを開いたときの、開いたままの中身(最初の保存の前に世代バックアップへ残す)。バックアップ済み・通常のファイルは nil。
    var newerFormatOriginal: Data?
    /// 他社形式のファイルを「開く」で取り込んだ直後の変換レポート。開いた画面で 1 度だけ見せる(ProjectDocument が入れる)。
    var pendingImportReport: (title: String, lines: [String], hasLoss: Bool)?
    /// 新しい版の警告を出したか(書類ごとに 1 回だけ)。
    var warnedNewerFormat = false
    weak var window: NSWindow?
    /// ドキュメントウィンドウの UndoManager(ビューが渡す)。無ければ自前のもの(テスト用)。
    var undoManager: UndoManager?
    let fallbackUndoManager: UndoManager = {
        let u = UndoManager()
        u.groupsByEvent = false
        return u
    }()
    /// プレビューと共有する素材キャッシュ(書き出しは別に作る: 書き出し専用モードがあるため)。
    let assets = RenderAssets()
    /// プレビュー画質の設定変更の購読(deinit で外す)。
    private var previewTierObserver: NSObjectProtocol?
    /// アプリが前面に戻ったときに、ファイルの存在の写しを捨てる購読(BC11-02/03。deinit で外す)。
    private var activationObserver: NSObjectProtocol?
    /// 立ち絵パーツの先読み(`ProjectModel+Prewarm`): 先読み済みの指紋と、主スレッドでの予約の有無
    var prewarmSignature: Int?
    var prewarmScheduled = false
    /// AI 連携の画面部品(テストで差し替える)と、問い合わせ中のキャンセル。
    var aiUI = AIUI()
    var aiCancel: (() -> Void)?
    /// 音声認識(出力 ▸ 音声から字幕を作る)の取り消し。
    var transcribeCancel: (() -> Void)?
    /// AIテキスト生成(W3-08)の画面部品(テストで差し替える)と、生成中のキャンセル。
    var textGenUI = TextGenUI()
    var textGenCancel: (() -> Void)?
    /// AIラフカット(第 1 版)の画面部品(テストで差し替える)と、生成中のキャンセル。
    var roughCutUI = RoughCutUI()
    var roughCutCancel: (() -> Void)?
    /// 生成メディア(API)の画面部品(テストで差し替える)と、生成中のキャンセル。
    var genMediaUI = GenMediaUI()
    var genMediaCancel: (() -> Void)?
    /// 話者分離(W3-27)の対象クリップ。
    var diarizationClipId: String?
    /// プロキシの作成(出力 ▸ プロキシを作成)と AI 画像生成(クリップ ▸ AIで画像を作る)の取り消し。
    var proxyCancel: (() -> Void)?
    /// プロキシを置く場所(テストでは一時フォルダに差し替える)。作成・解決・削除はすべてこれを使う。
    var proxyDirectory: URL = ProxyStore.defaultDirectory()
    /// `fileURL` を一度でも設定したか(開いた直後の最初の設定と、あとの保存・名前を付けて保存を区別する)。
    var fileURLInitialized = false
    var imageGenCancel: (() -> Void)?
    var voiceProviderFactory: (Project) -> VoiceProvider = { project in PluginVoiceRoutingProvider(host: AppServices.makePluginHost(for: project), fallback: RealVoiceProvider(project: project, engine: AppServices.engine)) }
    /// タイムラインの「全体表示」(タイムラインのビューが差し込む)。
    var onFitTimeline: () -> Void = {}
    /// 表示 ▸ 選択クリップにズーム(キャンバスが実装する)。
    var onZoomSelection: () -> Void = {}
    /// プレビューの状態(検証用)。
    var previewFrameCount = 0
    var previewIdle = false
    /// 描画が間に合わず、描かれずに捨てられたフレームの数(再生中の検証用)。
    var previewDropped = 0
    /// 再生・キー操作(ドキュメントを閉じるときに手放す)。
    var playback: PlaybackController!
    /// 別ウインドウに出したパネル(画面のドッキング)。
    var dockWindows: DockWindowManager?
    /// 素材ブラウザの別ウインドウ(非モーダル。`showAudioLibrary` に合わせる)。
    var mediaBrowserWindow: MediaBrowserWindow?
    /// 編集済みの通知の差し替え(テスト用)。nil なら NSDocument に伝える。
    var editedTimer: Timer?
    var documentChangeHook: ((NSDocument.ChangeType) -> Void)?
    /// 一度だけ出すお知らせの入れ物(テストでは差し替える。nil ならアプリ全体のもの)。
    var notices: OneTimeNotices?
    /// Dock の進行バー(テストでは差し替える。nil ならアプリ全体のもの)。
    var dockOverride: DockProgressController?
    /// 書き出しキューの差し替え(テスト用。通常は `AppServices.exportQueue`)。
    var exportQueueOverride: ExportQueueController?
    /// PSD 取り込みの「レイヤー分け/統合」を聞くシートの差し替え(テスト用。nil なら NSAlert)。
    /// PSD の画像キャッシュ置き場の差し替え(テスト用。nil なら既定の場所)。
    var psdCacheRootOverride: URL?
    var psdModeOverride: ((URL, PSDDocument) -> PSDImportMode?)?
    let keyRouter = KeyRouter()

    private var exportTask: Task<Void, Error>?
    /// 書き出し中のファイル名(メニューバーのアイコンに出す)。
    private(set) var exportFileName = ""
    /// 書き出しシートの見出し(プリセットや音声のみのとき変わる)。
    private(set) var exportTitle = "MP4 を書き出しています"
    /// 書き出しシートの補足(H.264 で書けない大きさのとき「HEVC で書き出します」など)。なければ空。
    private(set) var exportNotice = ""
    /// 書き出しの進み具合の共有(テストでは差し替える。nil ならアプリ全体のもの)。
    /// スライダー以外の連続した編集(ステッパー・色・文字入力)を 1 回の Undo にまとめるための待ち。
    var coalesceTask: Task<Void, Never>?
    var coalesceName: String?
    /// 「試しに読み上げる」の再生中のもの。
    var testPlayer: AVAudioPlayer?
    /// 試し読み上げの再生を差し替える(テスト用。nil なら AVAudioPlayer で鳴らす)。
    var playTestAudio: ((URL) throws -> Void)?

    init(project: Project = .new()) {
        self.mirror = ProjectMirror(project)
        self.project = project
        self.selectedCharId = project.characters.first?.id
        self.scriptText = project.scriptText   // init 中の代入では didSet は動かない(編集済みにならない)
        self.playback = PlaybackController(model: self)
        OpenProjects.register(self)
        schedulePrewarm()
        // プロキシ編集の設定(アプリ全体)を、この書類の素材キャッシュへ。設定が変わったら付け直す。
        installPreviewProxies()
        weak let model: ProjectModel? = self
        NotificationCenter.default.addObserver(forName: ProxySettings.didChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { model?.installPreviewProxies() }
        }
        // メモリ予算(アプリ全体で 1 つ)と、プレビュー画質の縮小率を、この書類の素材キャッシュへ。画質の設定が変わったら縮小率だけ付け直す。
        assets.setBudgetManager(AppServices.cacheBudget)
        assets.setVST3Provider(AppServices.vst3EffectProvider)   // プレビュー側の合成音声解析も VST3 を効かせる
        assets.setPreviewVideoScale(currentPreviewTier().resolutionScale)
        nonisolated(unsafe) weak let tierAssets: RenderAssets? = assets
        previewTierObserver = NotificationCenter.default.addObserver(forName: PreviewTierStore.didChange, object: nil, queue: .main) { _ in
            tierAssets?.setPreviewVideoScale(PreviewTierStore.effectiveTier().resolutionScale)
        }
        // Finder でファイルを戻した・外付けドライブをつないだ等の外部変更は、前面に戻ったときに読み直す(BC11-11 と同じ扱い)
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { model?.invalidateExistenceCaches() }
        }
    }

    deinit {
        if let previewTierObserver { NotificationCenter.default.removeObserver(previewTierObserver) }
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
    }

    var documentName: String {
        fileURL?.deletingPathExtension().lastPathComponent ?? "無題"
    }

    var effectiveUndoManager: UndoManager { undoManager ?? fallbackUndoManager }

    /// いまのプレビュー画質(上書きがなければ作業メモリの予算から決まる実効階級)。
    func currentPreviewTier() -> PreviewTier { PreviewTierStore.effectiveTier() }

    /// 編集中は触らせない(書き出し・音声生成)。
    var isLocked: Bool { isExporting || busyMessage != nil }

    var effectiveSelectedCharId: String? {
        if let id = selectedCharId, project.characters.contains(where: { $0.id == id }) { return id }
        return project.characters.first?.id
    }

    // MARK: 編集 / Undo

    /// すべての編集の入口。変化があれば Undo に登録する。
    /// ロックされたレイヤーのクリップに触れる編集は、`enforcesLock` が true(既定)のとき断る(状態欄に理由を出す)。
    /// 解像度の変更のように、ロックされたレイヤーも含めて全体を直す編集だけ false で呼ぶ。
    @discardableResult
    func edit(_ name: String, enforcesLock: Bool = true, _ body: (inout Project) -> Void) -> Bool {
        var p = project
        body(&p)
        guard p != project else { return false }
        // 中に入っている複合クリップ(またはそのレイヤー)がロックされていれば、中の編集は断る
        if enforcesLock, !compoundPath.isEmpty, let r = scopeRoot, CompoundScope.ancestorLocked(r, path: compoundPath) {
            statusText = Self.lockedNotice
            return false
        }
        p = TachieEditing.syncProjectEnd(p, old: project)   // 「プロジェクトの長さに合わせる」立ち絵クリップは、同じ Undo 1 回の中で終わりを合わせ直す
        UnusedMedia.adoptRemoved(from: project, into: &p)
        if enforcesLock, LayerEditing.violatesLock(old: project, new: p) {
            statusText = Self.lockedNotice
            return false
        }
        replace(with: p, name: name)
        return true
    }

    static let scopeLostNotice = "複合クリップの中の状態を根へ戻せなかったため、この編集は反映されませんでした"
    static let lockedNotice = "ロックされたレイヤー・クリップは編集できません"

    private func replace(with newView: Project, name: String) {
        // シーンの中にいるあいだは、見え方をシーンの定義へ戻してから根にする(複合スコープとは同時に入らない)
        var rootCandidate = newView
        if let sid = editingSceneId, let sr = sceneScopeRoot {
            // シーンの定義へ戻せなかったときは、シーンの中身を根として適用しない(複合スコープと同じ防御)
            guard let e = SceneScope.embed(view: newView, into: sr, sceneId: sid) else {
                statusText = Self.scopeLostNotice
                return
            }
            rootCandidate = e
        }
        guard let rootNew = compoundPath.isEmpty ? rootCandidate : scopeRoot.flatMap({ CompoundScope.embed(view: rootCandidate, into: $0, path: compoundPath) }) else {
            // 通常は届かない(applyRoot が「path 非空 ⇒ scopeRoot あり・path は根に実在」を保つ)。崩れたときに無言で捨てない
            statusText = Self.scopeLostNotice
            return
        }
        // シーンの循環を新しく作る編集は断る(貼り付け・複製で、開いているシーン自身への参照が入るのを防ぐ)。
        // 既に循環がある書類では、循環を新たに作らない編集まで止めない
        if !SceneEditing.hasCycle(in: rootProject), SceneEditing.hasCycle(in: rootNew) {
            statusText = "シーンの循環参照ができるため、この操作はできません"
            return
        }
        applyRoot(rootNew, name: name)
    }

    /// 書類全体(根)を差し替える入口(編集・Undo・Redo の共通)。中に入っている複合クリップが無くなったら、その分だけ外へ出る。
    /// Undo には「差し替える前の根」を登録するので、中に入った編集も、出た後の Undo でも 1 回で戻る(Undo の列は 1 本)。
    func applyRoot(_ rootNew: Project, name: String) {
        let old = project
        let oldRoot = rootProject
        var path = compoundPath
        while !path.isEmpty, CompoundScope.view(of: rootNew, path: path) == nil { path.removeLast() }
        let newView = path.isEmpty ? rootNew : (CompoundScope.view(of: rootNew, path: path) ?? rootNew)
        var new = newView
        // シーンの中にいるあいだは、根からシーンの見え方を取り直す(シーンが消えていたら一番上へ戻る)
        if let sid = editingSceneId {
            if let v = SceneScope.view(of: rootNew, sceneId: sid) { sceneScopeRoot = rootNew; new = v }
            else { editingSceneId = nil; sceneScopeRoot = nil }
        }
        scopeRoot = path.isEmpty ? nil : rootNew
        if path != compoundPath { compoundPath = path }
        project = new
        // Undo / Redo でプロキシの関連付けが変わったら、プレビューの参照先(キャッシュ含む)も入れ直す
        if oldRoot.proxyLinks != rootNew.proxyLinks { installPreviewProxies() }
        // Undo / Redo でクリップが無くなったら、選択も外す
        if let id = selectedClipId, !new.allClips.contains(where: { $0.id == id }) {
            let s = TimelineSelection.pruned(selection, in: new)
            if s.primary == nil { selectedClipId = nil } else { setSelection(s) }
        } else if selectedClipIDs.count > 1 {
            let s = TimelineSelection.pruned(selection, in: new)
            if s != selection { setSelection(s) }
        }
        // レイヤーの選択(行番号)は、その行が別のレイヤーになったら外す(削除とその Undo)
        if let li = selectedLayerIndex,
           !(old.tracks.indices.contains(li) && new.tracks.indices.contains(li) && old.tracks[li].id == new.tracks[li].id) {
            selectedLayerIndex = nil
        }
        playback?.projectDidChange()   // 編集したら再生は止める
        let um = effectiveUndoManager
        um.beginUndoGrouping()
        um.registerUndo(withTarget: self) { m in
            MainActor.assumeIsolated { m.applyRoot(oldRoot, name: name) }
        }
        um.setActionName(L10n.t(name))
        um.endUndoGrouping()
        noteDocumentChanged(undoing: um.isUndoing, redoing: um.isRedoing)
    }

    /// 書類を「編集済み」にする(ウィンドウのタイトルの点・閉じる/終了時の保存確認)。
    /// SwiftUI の ReferenceFileDocument は Undo の登録だけでは編集済みにならなかったので、NSDocument に直接伝える。
    /// Undo / Redo のときは NSDocument の数え方(changeUndone / changeRedone)に合わせ、元に戻れば編集済みが消える。
    func noteDocumentChanged(undoing: Bool, redoing: Bool) {
        let kind: NSDocument.ChangeType = undoing ? .changeUndone : (redoing ? .changeRedone : .changeDone)
        if let hook = documentChangeHook { hook(kind); return }
        guard let w = window, let d = NSDocumentController.shared.document(for: w) else { return }
        d.updateChangeCount(kind)
        // タイトルバーの点(SwiftUI のウィンドウは自動では変わらない)。書類の編集済み(保存で消えるのも)を 0.25 秒ごとに写す
        if editedTimer == nil {
            editedTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak w, weak d] t in
                guard let w, let d else { t.invalidate(); return }
                if w.isDocumentEdited != d.isDocumentEdited { w.isDocumentEdited = d.isDocumentEdited }
            }
        }
        w.isDocumentEdited = d.isDocumentEdited
    }

    // MARK: レイヤー

    /// ＋レイヤー: 末尾に「レイヤー{n+1}」を足す。
    func addTrack() {
        edit("レイヤーの追加") { $0.tracks.append(Track(name: "レイヤー\($0.tracks.count + 1)")) }
    }

    enum TrackFlag { case hidden, muted }

    /// 行ヘッダーの「隠す」「消音」。
    func toggleTrack(_ index: Int, _ flag: TrackFlag) {
        guard project.tracks.indices.contains(index) else { return }
        edit(flag == .hidden ? "レイヤーを隠す/表示" : "レイヤーの消音") { p in
            switch flag {
            case .hidden: p.tracks[index].hidden = p.tracks[index].isHidden ? nil : true
            case .muted: p.tracks[index].muted = p.tracks[index].isMuted ? nil : true
            }
        }
    }

    // MARK: ウィンドウの付き合い(キー操作・終了)

    /// ドキュメントの画面が出たときに 1 回。Space / ←→ / Home を受ける。
    func installKeyboard() {
        keyRouter.windows = { [weak self] in [self?.window] + (self?.dockWindows?.allWindows ?? []) }
        keyRouter.handlers = [
            .playPause: { [weak self] in guard let m = self, !m.isLocked else { return false }; m.playback.togglePlay(); return true },
            .stepBack: { [weak self] in guard let m = self, !m.isLocked else { return false }; m.playback.step(frames: -1); return true },
            .stepForward: { [weak self] in guard let m = self, !m.isLocked else { return false }; m.playback.step(frames: 1); return true },
            .toStart: { [weak self] in guard let m = self, !m.isLocked else { return false }; m.playback.goToStart(); return true },
            .shuttleBack: { [weak self] in guard let m = self, !m.isLocked else { return false }; m.playback.shuttle(by: -1); return true },
            .shuttleStop: { [weak self] in guard let m = self, !m.isLocked else { return false }; m.playback.shuttleStop(); return true },
            .shuttleForward: { [weak self] in guard let m = self, !m.isLocked else { return false }; m.playback.shuttle(by: 1); return true },
            .toEnd: { [weak self] in guard let m = self, !m.isLocked else { return false }; m.goToEnd(); return true },
            // 分割 / 削除 / 選択解除は、ドキュメントのウィンドウが前面のときだけ
            .split: { [weak self] in guard let m = self, !m.isLocked, m.isDocumentKeyWindow, m.canSplit else { return false }; return m.splitSelected() },
            .delete: { [weak self] in guard let m = self, !m.isLocked, m.isDocumentKeyWindow, m.selectedClip != nil else { return false }; return m.deleteSelected() },
            .zoomIn: { [weak self] in guard let m = self, !m.isLocked, m.isDocumentKeyWindow else { return false }; m.zoomTimeline(by: AppMenu.zoomStep); return true },
            .deselect: { [weak self] in guard let m = self, m.isDocumentKeyWindow, m.selectedClipId != nil else { return false }; m.selectedClipId = nil; return true },
            // Premiere互換プリセットで割り当てる通常キー(既定ではキーなし。KeyRouter の上書きでのみ届く)
            .markIn: { [weak self] in guard let m = self, !m.isLocked, m.isDocumentKeyWindow else { return false }; return m.setRangeInAtCurrent() },
            .markOut: { [weak self] in guard let m = self, !m.isLocked, m.isDocumentKeyWindow else { return false }; return m.setRangeOutAtCurrent() },
            .rippleHead: { [weak self] in guard let m = self, !m.isLocked, m.isDocumentKeyWindow else { return false }; return m.rippleTrimSelectedToPlayhead(edge: .head) },
            .rippleTail: { [weak self] in guard let m = self, !m.isLocked, m.isDocumentKeyWindow else { return false }; return m.rippleTrimSelectedToPlayhead(edge: .tail) },
        ]
        // 数字キー 1〜9: マルチカムクリップを選んでいる(または再生位置にある)とき、その位置からアングルを切り替える(再生中も効く)
        keyRouter.angleKeyHandler = { [weak self] i in
            guard let m = self, !m.isLocked, m.isDocumentKeyWindow, let c = m.multicamClipTarget, i < Multicam.angleCount(c) else { return false }
            m.multicamClipCut(angle: i, atPlayhead: true)
            return true
        }
        keyRouter.install()
        playback.warmUp()
    }

    /// ドキュメントを閉じるとき: 再生・エンジン・キー監視を手放す。
    func shutdown() {
        editedTimer?.invalidate(); editedTimer = nil
        keyRouter.uninstall()
        dockWindows?.closeAll(); dockWindows = nil
        mediaBrowserWindow?.closeAll(); mediaBrowserWindow = nil
        stopAudition()
        takePlayer.stop()
        OpenProjects.unregister(self)
        playback.shutdown()
    }

    // MARK: 解像度

    var resolutionKey: String { "\(project.width)x\(project.height)" }

    /// renderer.js applyVideoSize: 文字・字幕・ぼかしを面積比の平方根で直し、4K 以上(または H.264 の上限を超えるサイズ)は HEVC にする。
    /// 書き出せない大きさ(8192×4320 相当の面積を超える)は断って理由を出す。Undo は 1 回。
    func applyVideoSize(_ w: Int, _ h: Int) {
        let w = max(16, w), h = max(16, h)
        guard w != project.width || h != project.height else { return }
        guard OutputPlan.hevcSupports(width: w, height: h) else {
            errorTitle = "解像度を変えられません"
            errorMessage = "このサイズ(\(w)×\(h))は大きすぎて書き出せません。8192×4320 相当の面積までです。"
            return
        }
        edit("解像度の変更", enforcesLock: false) { p in
            p = p.scaledForResolution(newWidth: w, newHeight: h)
            if !OutputPlan.isProRes(p.codec), w * h >= 3840 * 2160 || !OutputPlan.h264Supports(width: w, height: h) { p.codec = "hevc" }
        }
    }

    /// 「解像度を入力」シートの適用。定番でないサイズは「最近使ったカスタム」に残す。
    func applyCustomResolution(width: Int, height: Int) {
        guard !isLocked else { return }
        if let msg = ResolutionInput.validate(width: width, height: height) {
            errorTitle = "解像度を変えられません"; errorMessage = msg; return
        }
        applyVideoSize(width, height)
        rememberCustomResolution(width: width, height: height)
    }

    func rememberCustomResolution(width: Int, height: Int) {
        if !ResolutionPresets.isPreset("\(width)x\(height)") { RecentCustoms.resolutions().addSize(width: width, height: height) }
        ActiveDocument.shared.refresh()
    }

    /// Picker(と MC_DEBUG_SIZE)の入口。"WxH" か "custom"(= 「解像度を入力」シートを開く)。
    func selectResolution(_ key: String) {
        if key == ResolutionPresets.customKey { openResolutionSheet(); return }
        guard let sz = ResolutionInput.parseSize(key) else { return }
        applyVideoSize(sz.width, sz.height)
    }

    /// 出力 ▸ 解像度 ▸ 縦横を入れ替える。いまの幅と高さを入れ替える(文字の大きさ直しも同じ道。Undo は 1 回)。
    func swapResolution() {
        guard !isLocked, project.width != project.height else { return }
        applyVideoSize(project.height, project.width)
    }

    func openResolutionSheet() { if !isLocked { showResolutionSheet = true } }

    /// 設定シートの「適用」。1 回の Undo にまとめる。
    func applySettings(_ d: VideoSettingsDraft, original: VideoSettingsDraft) {
        let sizeBefore = (project.width, project.height)
        edit("動画設定", enforcesLock: false) { p in
            let w = max(16, d.width), h = max(16, d.height)
            if w != p.width || h != p.height, OutputPlan.hevcSupports(width: w, height: h) {
                p = p.scaledForResolution(newWidth: w, newHeight: h)
                if !OutputPlan.isProRes(p.codec), w * h >= 3840 * 2160 || !OutputPlan.h264Supports(width: w, height: h) { p.codec = "hevc" }
            }
            if d.codec != original.codec { p.codec = d.codec }
            if d.container != original.container { p.container = d.container }
            p.fps = FrameRate.canonical(d.fps)
            p.bg = d.bg
            p.voicevoxUrl = d.voicevoxUrl
            p.aquestalkCommand = d.aquestalkCommand
        }
        // 「最近使った大きさ」には、実際に project へ反映された大きさだけを残す(HEVC 非対応で捨てられた入力値や、変化なしは残さない)
        if (project.width, project.height) != sizeBefore { rememberCustomResolution(width: project.width, height: project.height) }
        if !FrameRate.same(d.fps, original.fps) { rememberCustomFps(d.fps) }
    }

    // MARK: キャラクター

    /// renderer.js btn-add-char と同じ。
    func addCharacter() {
        var c = Character()
        c.name = "キャラ\(project.characters.count + 1)"
        c.engine = "voicevox"
        c.speaker = 3; c.speed = 1; c.pitch = 0; c.intonation = 1
        c.color = "#4f8cff"
        c.x = 0.5; c.flip = false   // charDefaults(9)
        edit("キャラクターの追加") { $0.characters.append(c) }
        selectCharacter(c.id)
    }

    // MARK: 台本 → タイムライン

    /// 台本ボタンの処理。全体で 1 回の Undo。
    func generateVoices(from script: String) async {
        guard !isLocked else { return }
        let lines = script.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }
        busyMessage = "音声を作っています 0/\(lines.count)"
        defer { busyMessage = nil }
        var work = project
        let provider = ProgressVoiceProvider(inner: voiceProviderFactory(work), total: lines.count) { [weak self] msg in
            Task { @MainActor in self?.busyMessage = msg }
        }
        do {
            let added = try await ScriptTimeline.add(lines: lines, to: &work, voice: provider, directory: FileManager.default.temporaryDirectory, selectedCharId: effectiveSelectedCharId)
            edit("台本から音声を作る", enforcesLock: false) { $0.tracks = work.tracks }
            statusText = "\(added.count) 個のセリフを並べました"
            onFitTimeline()
            noteFallbackIfUsed(provider.inner)
        } catch {
            errorTitle = "音声を作れませんでした"
            errorMessage = error.localizedDescription
        }
    }

    // MARK: 書き出し

    /// 書き出し(ツールバーのボタンも MC_DEBUG_EXPORT もこれを呼ぶ)。
    /// `preset` があれば、プロジェクトの「写し」にプリセットを当てて書き出す(ドキュメント自体は変えない)。
    func runExport(to url: URL, preset: ExportPreset? = nil, spec: ExportSpec? = nil, bitrateMbps: Double? = nil, range: ExportRange? = nil, loudness: LoudnessNormalizationSettings = .disabled, subtitleEmbed: SubtitleEmbedSettings = .disabled, audioChannels: ExportAudioChannels = .stereo, container: OutputContainer? = nil) async -> ExportOutcome {
        guard !directExportBlocked() else { return .failure(ExportError.writerFailed(nil)) }
        // 素材が欠けたまま書き出すと、その部分が静かに抜けるので止める(保存パネルの前にも同じ確認をする)
        if reportMissingMediaForExport() { return .failure(ExportError.writerFailed(nil)) }
        let chosen = spec ?? preset?.spec
        // 書き出しパネルで選んだコンテナは「現在の設定」のときだけ効く(プリセットは自分の .mp4 が優先)
        var current = project
        if chosen == nil, let container { current.container = container }
        let exporting = chosen?.apply(to: current) ?? current
        let plan = OutputPlan.make(width: exporting.width, height: exporting.height, codec: exporting.codec, container: exporting.container)
        let isVideo = chosen?.audioOnly != true
        var notices: [String] = []
        if isVideo, plan.error == nil {
            if plan.usesFallbackCodec { notices.append(OutputPlan.fallbackNotice) }
            if let h = OutputPlan.heavyWarning(width: plan.width, height: plan.height, fps: exporting.fps) { notices.append(h) }
        }
        let snapshot = current
        let title = (chosen.map { $0.audioOnly ? L10n.t("音声を書き出しています") : String(format: L10n.t("%@ で書き出しています"), $0.name) } ?? (plan.isProRes ? String(format: L10n.t("%@ の .mov を書き出しています"), OutputPlan.codecLabel(plan.codec)) : (plan.container == .mov ? L10n.t("MOV を書き出しています") : L10n.t("MP4 を書き出しています"))))
        return await runJob(title: title, fileName: url.lastPathComponent, notices: notices,
                            success: String(format: L10n.t("%@ に書き出しました"), url.lastPathComponent) + (plan.usesFallbackCodec && isVideo ? "(HEVC)" : ""), result: url) { progress in
            try await ExportJob.run(project: snapshot, preset: preset, spec: spec, bitrateMbps: bitrateMbps, range: range, to: url, loudness: loudness, pluginEffectProviders: AppServices.pluginEffectProviders, vst3Provider: AppServices.vst3EffectProvider, subtitleEmbed: subtitleEmbed, audioChannels: audioChannels, progress: progress)
        }
    }

    /// 連番画像を `directory` に書き出す(進み具合とキャンセルは動画の書き出しと同じ)。
    func runSequenceExport(to directory: URL, base: String, format: StillFormat, range: ExportRange?) async -> ExportOutcome {
        guard !directExportBlocked() else { return .failure(ExportError.writerFailed(nil)) }
        let snapshot = project
        let n = ImageSequenceExporter.plan(project: snapshot, range: range, base: base, format: format).frames
        return await runJob(title: String(format: L10n.t("連番画像(%@)を書き出しています"), format.title), fileName: directory.lastPathComponent, notices: [],
                            success: String(format: L10n.t("%@ に %d 枚書き出しました"), directory.lastPathComponent, n), result: directory) { progress in
            try await ImageSequenceExporter.export(project: snapshot, range: range, to: directory, base: base, format: format, pluginEffectProviders: AppServices.pluginEffectProviders, progress: progress)
        }
    }

    /// 直接の書き出しを始めてよいか。書き出し中、またはキューの件が動いている間は始めない(同時に 2 つ走らせない)。
    func directExportBlocked() -> Bool {
        exitAllCompoundScopes()   // 書き出しは書類全体。複合クリップの中にいるときは、先に一番上へ戻る
        exitSceneScope()          // シーンの中にいるときも同じ(中身は根へ戻し済みなので、見え方を戻すだけ)
        if isExporting { return true }
        if (exportQueueOverride ?? AppServices.exportQueue).queue.isBusy {
            statusText = "書き出しキューが動いています。終わってから書き出してください"
            return true
        }
        return false
    }

    func runJob(title: String, fileName: String, notices: [String], success: String, result: URL,
                        _ job: @escaping (@escaping (Double) -> Void) async throws -> Void) async -> ExportOutcome {
        isExporting = true
        // 直接の書き出しの間は、キューの待っている件を始めない(終わったら自動で再開する)
        let queue = exportQueueOverride ?? AppServices.exportQueue
        queue.queue.acquireHold()
        exportProgress = 0
        exportFileName = fileName
        exportTitle = title
        statusText = "書き出し中…"
        exportNotice = notices.joined(separator: "\n")
        let dock = dockOverride ?? AppServices.dock
        dock.update(0)
        defer { isExporting = false; exportTask = nil; queue.queue.releaseHold() }
        let task = Task { [weak self] in
            try await job { v in
                Task { @MainActor in
                    // 終わったあとに遅れて届いた進み具合では Dock を出し直さない
                    guard let self, self.isExporting else { return }
                    self.exportProgress = v
                    dock.update(v)
                }
            }
        }
        exportTask = task
        do {
            try await task.value
            exportProgress = 1
            statusText = success
            dock.finish(notify: true)
            return .success(result)
        } catch is CancellationError {
            statusText = "書き出しをキャンセルしました"
            dock.finish(notify: false)
            return .cancelled
        } catch {
            statusText = "書き出しに失敗しました"
            errorTitle = "書き出せませんでした"
            errorMessage = error.localizedDescription
            dock.finish(notify: true)
            return .failure(error)
        }
    }

    func cancelExport() { exportTask?.cancel() }

    // MARK: プレビューからの通知(検証用)

    func previewRequested() { previewIdle = false }
    func previewDisplayed(idle: Bool) { previewFrameCount += 1; if idle { previewIdle = true } }
}
