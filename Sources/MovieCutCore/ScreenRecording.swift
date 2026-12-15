import Foundation
import CoreGraphics

// MARK: - 画面収録の設定(フェーズ D-2 / X-3)
//
// 画面収録の「何を・どう撮るか」と状態遷移の純粋な部分。実物のキャプチャ(ScreenCaptureKit)は
// アプリ側の `ScreenCaptureKitEngine` が担い、ここは権限に依存しない検証・状態・名前付けだけを持つ。
// 収録を使わない限り、既存の読み込み・編集・書き出しの挙動は一切変わらない(追加のみ)。

/// 収録対象の種類。
public enum ScreenCaptureSourceKind: String, Equatable, Sendable, CaseIterable {
    case display       // 画面全体
    case window        // ウィンドウ 1 つ
    case applications  // アプリ(複数選択可。選んだアプリだけを撮る)
    case region        // 画面の一部の矩形

    public var title: String {
        switch self {
        case .display: return "画面全体"
        case .window: return "ウィンドウ"
        case .applications: return "アプリ"
        case .region: return "範囲(矩形)"
        }
    }
}

/// 矩形の範囲(ディスプレイの左上を原点とするポイント単位)。
public struct ScreenRecordingRegion: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    /// これより小さい範囲は収録しない(幅・高さの下限)。
    public static let minSide: Double = 16

    /// 値が有限で、最小サイズ以上あるか。
    public var isValidSize: Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite && width >= Self.minSide && height >= Self.minSide
    }

    /// ディスプレイの大きさに切り詰めた範囲。重なりが最小サイズ未満なら nil。
    public func clamped(toDisplayWidth displayWidth: Double, height displayHeight: Double) -> ScreenRecordingRegion? {
        guard isValidSize, displayWidth > 0, displayHeight > 0 else { return nil }
        // 画面との交差を取る(原点を寄せるだけだと、はみ出した分だけ幅が広がってしまう)
        let nx = max(0, x)
        let ny = max(0, y)
        let nw = min(x + width, displayWidth) - nx
        let nh = min(y + height, displayHeight) - ny
        guard nw >= Self.minSide, nh >= Self.minSide else { return nil }
        return ScreenRecordingRegion(x: nx, y: ny, width: nw, height: nh)
    }

    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

/// 起動中アプリの情報(アプリ対象の選択肢)。bundle ID が同一性で、名前は表示用。
public struct ScreenCaptureApplication: Equatable, Sendable {
    public var bundleID: String
    public var name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID; self.name = name
    }
}

/// アプリ対象の選択(bundle ID の集合)。重複・空白を取り除いた正規形で保持する。
/// 保存・復元は `storedValue`([String])との往復で行う(UserDefaults へそのまま書ける形)。
public struct ScreenRecordingApplicationSelection: Equatable, Sendable {
    /// 選択中の bundle ID(正規形: 空白除去・空要素なし・重複なし。順序は最初に現れた順)。
    public private(set) var bundleIDs: [String]

    public init(_ bundleIDs: [String] = []) {
        self.bundleIDs = Self.canonical(bundleIDs)
    }

    /// 保存された値([String])から復元する。
    public init(storedValue: [String]) {
        self.init(storedValue)
    }

    /// 保存用の値。そのまま UserDefaults の配列として書ける。
    public var storedValue: [String] { bundleIDs }

    /// 空白を除き、空要素と重複を取り除く。
    public static func canonical(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in ids {
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            out.append(id)
        }
        return out
    }

    public var isEmpty: Bool { bundleIDs.isEmpty }
    public var count: Int { bundleIDs.count }
    public func contains(_ bundleID: String) -> Bool { bundleIDs.contains(bundleID) }

    public mutating func select(_ bundleID: String) {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !bundleIDs.contains(id) else { return }
        bundleIDs.append(id)
    }

    public mutating func deselect(_ bundleID: String) {
        bundleIDs.removeAll { $0 == bundleID }
    }

    /// 切り替える。切り替え後の選択状態を返す。
    @discardableResult
    public mutating func toggle(_ bundleID: String) -> Bool {
        if contains(bundleID) { deselect(bundleID); return false }
        select(bundleID); return contains(bundleID)
    }

    /// 起動中のアプリに含まれない選択(=すでに終了したアプリ)を外した選択を返す。
    public func pruned(toRunningBundleIDs running: some Collection<String>) -> ScreenRecordingApplicationSelection {
        let runningSet = Set(running)
        return ScreenRecordingApplicationSelection(bundleIDs.filter { runningSet.contains($0) })
    }

    /// 選択のうち、起動中一覧に無いもの(=終了したアプリ)の bundle ID。選択順で返す。
    public func missing(fromRunningBundleIDs running: some Collection<String>) -> [String] {
        let runningSet = Set(running)
        return bundleIDs.filter { !runningSet.contains($0) }
    }
}

/// アプリ対象の録画中に、選択したアプリの終了を追跡する純粋ロジック。
/// アプリ側は NSWorkspace の終了通知を受けたら `noteTermination(of:)` を呼び、戻り値で
/// 「表示だけ出す(残りで続ける)」か「全て終了したので自動停止する」かを決める。
public enum ScreenRecordingApplicationTermination: Equatable, Sendable {
    /// 対象外のアプリ、または二重の終了通知。
    case notTracked
    /// 対象アプリが1つ終了したが、残りのアプリで録画を続けられる。
    case continues(terminatedBundleID: String)
    /// 選択したアプリが全て終了した。録画は自動停止して確定する。
    case allTerminated(terminatedBundleID: String)
}

public struct ScreenRecordingApplicationTracker: Equatable, Sendable {
    /// 録画開始時に選択されていた bundle ID。
    public private(set) var selectedBundleIDs: [String]
    /// 終了が確認できた bundle ID(通知順)。
    public private(set) var terminatedBundleIDs: [String] = []

    public init(selection: ScreenRecordingApplicationSelection) {
        self.selectedBundleIDs = selection.bundleIDs
    }

    /// まだ終了していない選択アプリ。
    public var remainingBundleIDs: [String] {
        let terminated = Set(terminatedBundleIDs)
        return selectedBundleIDs.filter { !terminated.contains($0) }
    }

    /// 選択が空でなく、全て終了したか。
    public var allTerminated: Bool { !selectedBundleIDs.isEmpty && remainingBundleIDs.isEmpty }

    @discardableResult
    public mutating func noteTermination(of bundleID: String) -> ScreenRecordingApplicationTermination {
        guard selectedBundleIDs.contains(bundleID), !terminatedBundleIDs.contains(bundleID) else { return .notTracked }
        terminatedBundleIDs.append(bundleID)
        return allTerminated ? .allTerminated(terminatedBundleID: bundleID) : .continues(terminatedBundleID: bundleID)
    }
}

/// 収録対象(ディスプレイ / ウィンドウ / 矩形)。ID は ScreenCaptureKit の一覧と突き合わせるためのもの。
public struct ScreenCaptureTarget: Equatable, Sendable {
    public var kind: ScreenCaptureSourceKind
    /// 対象ディスプレイの ID(CGDirectDisplayID と同じ値)。window のときは、そのウィンドウがあるディスプレイ(不明なら 0)。
    public var displayID: UInt32
    /// window のときだけ使うウィンドウ ID(CGWindowID と同じ値)。
    public var windowID: UInt32
    /// 表示用の名前(ディスプレイ名・ウィンドウのタイトル)。
    public var title: String
    /// ディスプレイの大きさ(ポイント)。region の切り詰めと出力サイズの目安に使う。
    public var displayWidth: Double
    public var displayHeight: Double
    /// region のときの範囲(ディスプレイ座標)。
    public var region: ScreenRecordingRegion?
    /// applications のときだけ使う、対象アプリの bundle ID(正規形で保持)。
    public var applicationBundleIDs: [String]

    public init(kind: ScreenCaptureSourceKind, displayID: UInt32, windowID: UInt32 = 0, title: String,
                displayWidth: Double = 0, displayHeight: Double = 0, region: ScreenRecordingRegion? = nil,
                applicationBundleIDs: [String] = []) {
        self.kind = kind; self.displayID = displayID; self.windowID = windowID; self.title = title
        self.displayWidth = displayWidth; self.displayHeight = displayHeight; self.region = region
        self.applicationBundleIDs = ScreenRecordingApplicationSelection.canonical(applicationBundleIDs)
    }

    /// applications のときの選択(読み書きとも正規形を通す)。
    public var applicationSelection: ScreenRecordingApplicationSelection {
        get { ScreenRecordingApplicationSelection(applicationBundleIDs) }
        set { applicationBundleIDs = newValue.bundleIDs }
    }

    /// 出力映像の大きさ(ピクセル数の目安。偶数に丸める)。決まらなければ nil。
    public var outputPixelSize: (width: Int, height: Int)? {
        let w: Double, h: Double
        switch kind {
        case .display, .applications:
            // アプリ対象はディスプレイを土台にしたフィルタなので、大きさの目安はディスプレイ全体
            w = displayWidth; h = displayHeight
        case .window:
            return nil   // ウィンドウの大きさはエンジンが実物から決める
        case .region:
            guard let r = region else { return nil }
            w = r.width; h = r.height
        }
        guard w >= 2, h >= 2 else { return nil }
        return (Int(w) / 2 * 2, Int(h) / 2 * 2)
    }
}

/// 解像度の縮小(仕様11 §2)。設定項目を最小限にするため「元のまま／半分」の2択だけ。
public enum ScreenRecordingResolutionScale: String, Equatable, Sendable, CaseIterable {
    case full   // 元のまま
    case half   // 縦横 1/2

    public var title: String {
        switch self {
        case .full: return "元のまま"
        case .half: return "半分"
        }
    }
    /// 1辺にかける倍率。
    public var factor: Double {
        switch self {
        case .full: return 1.0
        case .half: return 0.5
        }
    }
    /// 元の大きさ(ピクセル)に倍率をかけ、偶数に丸めた出力の大きさ。
    public func scaledSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let w = max(2, Int((Double(width) * factor).rounded()))
        let h = max(2, Int((Double(height) * factor).rounded()))
        return (w - w % 2, h - h % 2)
    }
}

/// Webカメラ小窓の位置(仕様11 §2・§6)。大きさは録画幅の約1/5固定。
public enum ScreenRecordingCameraOverlay: String, Equatable, Sendable, CaseIterable {
    case none
    case bottomRight
    case bottomLeft
    case topRight
    case topLeft

    public var title: String {
        switch self {
        case .none: return "なし"
        case .bottomRight: return "右下"
        case .bottomLeft: return "左下"
        case .topRight: return "右上"
        case .topLeft: return "左上"
        }
    }
    public var isEnabled: Bool { self != .none }
}

/// 収録の設定一式。
public struct ScreenRecordingSettings: Equatable, Sendable {
    public var target: ScreenCaptureTarget
    /// システムの音(アプリの音など)を一緒に入れるか。
    public var includeSystemAudio: Bool
    /// マイクの音を一緒に入れるか(既定は入れない)。Mac では AVCapture の音声を別トラックで書く。
    public var includeMicrophone: Bool
    /// 解像度の縮小。
    public var resolutionScale: ScreenRecordingResolutionScale
    /// Webカメラ小窓の位置。
    public var cameraOverlay: ScreenRecordingCameraOverlay
    /// 1 秒あたりのコマ数。
    public var fps: Int

    public static let fpsRange: ClosedRange<Int> = 1...60

    public init(target: ScreenCaptureTarget, includeSystemAudio: Bool = true, fps: Int = 30,
                includeMicrophone: Bool = false, resolutionScale: ScreenRecordingResolutionScale = .full,
                cameraOverlay: ScreenRecordingCameraOverlay = .none) {
        self.target = target
        self.includeSystemAudio = includeSystemAudio
        self.includeMicrophone = includeMicrophone
        self.resolutionScale = resolutionScale
        self.cameraOverlay = cameraOverlay
        self.fps = min(max(Self.fpsRange.lowerBound, fps), Self.fpsRange.upperBound)
    }

    /// ソースのピクセル寸法から、縮小設定を反映した出力寸法(偶数丸め)を返す。
    public func scaledOutputSize(width: Int, height: Int) -> (width: Int, height: Int) {
        resolutionScale.scaledSize(width: width, height: height)
    }

    /// 収録を始める前の検証。問題があれば理由を返す(エンジンは呼ばない)。
    public func validate() -> ScreenRecordingError? {
        guard Self.fpsRange.contains(fps) else { return .invalidSettings("フレームレートは \(Self.fpsRange.lowerBound)〜\(Self.fpsRange.upperBound) fps で指定してください") }
        switch target.kind {
        case .display:
            guard target.displayID != 0 else { return .noTargetAvailable }
            guard target.displayWidth >= 2, target.displayHeight >= 2 else { return .invalidSettings("ディスプレイの大きさが分かりませんでした") }
        case .window:
            guard target.windowID != 0 else { return .noTargetAvailable }
        case .applications:
            guard target.displayID != 0 else { return .noTargetAvailable }
            guard !target.applicationBundleIDs.isEmpty else {
                return .invalidSettings("アプリを1つ以上選んでください")
            }
            guard target.displayWidth >= 2, target.displayHeight >= 2 else { return .invalidSettings("ディスプレイの大きさが分かりませんでした") }
        case .region:
            guard target.displayID != 0 else { return .noTargetAvailable }
            guard let r = target.region, r.isValidSize else {
                return .invalidRegion("範囲の幅と高さは \(Int(ScreenRecordingRegion.minSide)) 以上で指定してください")
            }
            if target.displayWidth > 0, target.displayHeight > 0,
               r.clamped(toDisplayWidth: target.displayWidth, height: target.displayHeight) == nil {
                return .invalidRegion("範囲がディスプレイの外に出ています")
            }
        }
        return nil
    }

    /// region をディスプレイ内に切り詰めた設定(開始直前にエンジンが使う)。
    public var clampedToDisplay: ScreenRecordingSettings {
        var s = self
        if target.kind == .region, let r = target.region, target.displayWidth > 0, target.displayHeight > 0,
           let c = r.clamped(toDisplayWidth: target.displayWidth, height: target.displayHeight) {
            s.target.region = c
        }
        return s
    }
}

// MARK: - エラー

/// 画面収録の失敗理由。どれもアプリを落とさず、案内文と一緒に画面へ出すためのもの。
public enum ScreenRecordingError: Error, Equatable, Sendable {
    /// 画面収録の許可が無い(システム設定で許可が要る)。
    case permissionDenied
    /// 対象(ディスプレイ・ウィンドウ)が無い・選ばれていない。
    case noTargetAvailable
    /// 範囲の指定が不正。
    case invalidRegion(String)
    /// 設定が不正。
    case invalidSettings(String)
    /// 書き込み(ファイル)に失敗した。
    case writerFailed(String)
    /// キャプチャ側(ScreenCaptureKit)に失敗した。
    case captureFailed(String)
    /// すでに収録中。
    case alreadyRunning
    /// 収録していないのに停止しようとした。
    case notRecording

    /// 利用者向けの短い説明。
    public var message: String {
        switch self {
        case .permissionDenied: return "画面収録の許可がありません"
        case .noTargetAvailable: return "収録できる画面やウィンドウがありません"
        case .invalidRegion(let m), .invalidSettings(let m), .writerFailed(let m), .captureFailed(let m): return m
        case .alreadyRunning: return "すでに収録中です"
        case .notRecording: return "収録していません"
        }
    }

    /// 次に何をすればよいかの案内(許可が無いときだけ具体的な手順を出す)。
    public var guidance: String? {
        switch self {
        case .permissionDenied:
            return "システム設定 ▸ プライバシーとセキュリティ ▸ 画面収録 で「Movie Cut」を許可してから、もう一度お試しください。許可のあとアプリの再起動が必要なことがあります。"
        case .noTargetAvailable:
            return "対象の一覧を更新して、ディスプレイまたはウィンドウを選んでください。"
        default:
            return nil
        }
    }
}

extension ScreenRecordingError: LocalizedError {
    public var errorDescription: String? { message }
}

// MARK: - 状態遷移

/// 収録の段階。
public enum ScreenRecordingPhase: String, Equatable, Sendable {
    case idle        // 止まっている(開始できる)
    case preparing   // 対象の確認・書き込みの準備中
    case recording   // 収録中
    case paused      // 一時停止中(サンプルは捨て、再開時に詰める)
    case stopping    // 停止してファイルを閉じている最中
    case finished    // 終わった(ファイルができた)
    case failed      // 失敗した(理由は別に持つ)
}

/// 収録の状態遷移(純粋な判定)。あり得ない遷移は false を返して状態を変えない。
public struct ScreenRecordingStateMachine: Equatable, Sendable {
    public private(set) var phase: ScreenRecordingPhase = .idle

    public init() {}

    public var isActive: Bool { phase == .preparing || phase == .recording || phase == .paused || phase == .stopping }
    public var canStart: Bool { phase == .idle || phase == .finished || phase == .failed }
    public var canStop: Bool { phase == .recording || phase == .paused }
    public var canPause: Bool { phase == .recording }
    public var canResume: Bool { phase == .paused }
    public var isPaused: Bool { phase == .paused }

    /// 遷移できるかどうか(状態は変えない)。
    public func canTransition(to next: ScreenRecordingPhase) -> Bool {
        switch (phase, next) {
        case (.idle, .preparing),
             (.preparing, .recording), (.preparing, .failed), (.preparing, .idle),
             (.recording, .stopping), (.recording, .failed),
             (.recording, .paused), (.paused, .recording),
             (.paused, .stopping), (.paused, .failed),
             (.stopping, .finished), (.stopping, .failed),
             (.finished, .idle), (.finished, .preparing),
             (.failed, .idle), (.failed, .preparing):
            return true
        default:
            return false
        }
    }

    /// 遷移する。できない遷移は false を返し、状態は変えない。
    @discardableResult
    public mutating func transition(to next: ScreenRecordingPhase) -> Bool {
        guard canTransition(to: next) else { return false }
        phase = next
        return true
    }

    /// どの段階からでも止まった状態へ戻す(シートを閉じるときなどの後片付け用)。
    public mutating func reset() { phase = .idle }
}

// MARK: - 一時停止の時刻計算(純粋ロジック)

/// 一時停止区間を差し引いて PTS を詰めるための計算(仕様11 §3)。
/// 単位は秒(Double)。アプリ側は映像・音声・マイクで同じ時計を使い、サンプルの
/// 元 PTS を `adjustedTime(for:)` で変換する。一時停止中のサンプルは nil(破棄)。
public struct ScreenRecordingPauseClock: Equatable, Sendable {
    /// 確定した一時停止区間の合計(秒)。
    public private(set) var totalPausedDuration: Double = 0
    /// 現在の一時停止が始まった元の時刻(秒)。一時停止中でなければ nil。
    public private(set) var pauseStart: Double?
    /// 再開直後、最初のサンプルで区間を確定させるための印。
    public private(set) var awaitingResumeSample = false

    public init() {}

    public var isPaused: Bool { pauseStart != nil }

    /// 一時停止を始める。すでに一時停止中なら false。
    /// ただし再開直後(次のサンプルで区間を確定させる前)に再度の一時停止が来た場合は、
    /// サンプルが1つも流れていないので最初の一時停止から続いているものとして扱い true を返す
    /// (以前は pauseStart が残っているため false で捨てられ、UI 表示と実態がずれていた)。
    @discardableResult
    public mutating func pause(at sourceTime: Double) -> Bool {
        guard sourceTime.isFinite else { return false }
        if awaitingResumeSample {
            awaitingResumeSample = false
            return true
        }
        guard pauseStart == nil else { return false }
        pauseStart = sourceTime
        return true
    }

    /// 再開する。次のサンプルの時刻で一時停止区間を確定する(再開時点の実時刻は不要)。
    @discardableResult
    public mutating func resume() -> Bool {
        guard pauseStart != nil, !awaitingResumeSample else { return false }
        awaitingResumeSample = true
        return true
    }

    /// 元の時刻を、詰めた後の時刻へ変換する。一時停止中のサンプルは nil。
    /// 再開後の最初のサンプルで一時停止区間を確定させ、そのサンプルから詰めて返す。
    public mutating func adjustedTime(for sourceTime: Double) -> Double? {
        guard sourceTime.isFinite else { return nil }
        if let pauseStart {
            if awaitingResumeSample {
                // 再開後の最初のサンプル: ここまでの区間を確定し、このサンプルは pauseStart の位置へ詰める
                totalPausedDuration += max(0, sourceTime - pauseStart)
                self.pauseStart = nil
                awaitingResumeSample = false
                return sourceTime - totalPausedDuration
            }
            // 一時停止中: 停止開始より前のサンプル(遅れて届いた分)だけ通す
            if sourceTime < pauseStart { return sourceTime - totalPausedDuration }
            return nil
        }
        return sourceTime - totalPausedDuration
    }

    /// 表示用の経過時間(元の経過から一時停止分を引いたもの)。一時停止中は止まる。
    public func elapsed(sourceElapsed: Double) -> Double {
        var paused = totalPausedDuration
        if let pauseStart { paused += max(0, sourceElapsed - pauseStart) }
        return max(0, sourceElapsed - paused)
    }
}

// MARK: - 保存先の名前付け

/// 収録ファイルの名前と保存先(純粋な計算)。
public enum ScreenRecordingFileNaming {
    /// 拡張子は .mov(H.264 + AAC。既存の素材の取り込みがそのまま読める)。
    public static let fileExtension = "mov"

    /// 「画面収録 2026-11-19 12.03.04」の形の基本名。
    public static func baseName(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "画面収録 " + f.string(from: date)
    }

    /// 保存先フォルダの中の出力 URL。同名があれば「-2」「-3」を付けてぶつからないようにする。
    public static func outputURL(in directory: URL, date: Date, fileExists: (URL) -> Bool) -> URL {
        let base = baseName(for: date)
        var candidate = directory.appendingPathComponent(base).appendingPathExtension(fileExtension)
        var n = 2
        while fileExists(candidate) {
            candidate = directory.appendingPathComponent("\(base)-\(n)").appendingPathExtension(fileExtension)
            n += 1
        }
        return candidate
    }

    /// 経過時間の表示(0:07 / 1:02:03)。
    public static func elapsedText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}
