import SwiftUI
import AppKit
import AVFoundation
import MovieCutCore

/// 第5波(編集の基本)のシートをまとめて付ける(ContentView の式を短く保つ)。
struct EditBasicsSheets: ViewModifier {
    @ObservedObject var model: ProjectModel
    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $model.showCaptureRecordingSheet) { CaptureRecordingSheet(model: model) }
            .sheet(isPresented: $model.showSourceEditSheet) { SourceEditSheet(model: model) }
    }
}

// MARK: - 素材を挿入・上書き

/// クリップ ▸ 素材を挿入・上書き…: 素材リストから選んだ素材を、再生ヘッドの位置へ挿入・上書きで置く。
/// マッチフレームから開くと、その素材とそのコマ(開始位置)が選ばれた状態で開く。
struct SourceEditSheet: View {
    @ObservedObject var model: ProjectModel
    @State private var selected: String?
    @State private var inPoint: Double = 0
    @State private var useLength = false
    @State private var length: Double = 5
    @State private var sourceDuration: Double?
    @State private var thumbnail: CGImage?
    @State private var busy = false

    private var items: [String] {
        var list = model.project.mediaPool.filter { ClipEditing.isSupportedMedia(path: $0) }
        // マッチフレームで開いた素材が素材リストに無い(古いプロジェクト等)ときも、選べるように先頭へ足す
        if let p = model.sourceEditRequest?.path, !list.contains(p), ClipEditing.isSupportedMedia(path: p) { list.insert(p, at: 0) }
        return list
    }
    private var kind: ClipType? { selected.map { ClipEditing.kindOf(path: $0) } }
    private var hasTimeline: Bool { kind.map(ClipEditing.hasSourceTimeline) ?? false }
    private var trackName: String {
        let tracks = model.project.tracks
        guard !tracks.isEmpty else { return L10n.t("新しいレイヤー") }
        return tracks[min(max(0, model.sourcePlacementTrack), tracks.count - 1)].name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("素材を挿入・上書き・置換")).font(.title3.bold())
            Text(String(format: L10n.t("再生位置 %.2f 秒に、レイヤー「%@」へ置きます。挿入は後ろ(と同期ロックのレイヤー)をずらし、上書きはその範囲を置き換えます。"), model.currentTime, trackName))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 14) {
                List(items, id: \.self, selection: $selected) { path in
                    VStack(alignment: .leading, spacing: 1) {
                        Text((path as NSString).lastPathComponent).lineLimit(1)
                        Text(path).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(width: 280, height: 240)
                VStack(alignment: .leading, spacing: 10) {
                    preview.frame(width: 240, height: 135)
                    if hasTimeline {
                        HStack {
                            Text(L10n.t("開始位置"))
                            TextField("", value: $inPoint, format: .number.precision(.fractionLength(2)))
                                .frame(width: 80)
                            Text(sourceDuration.map { String(format: L10n.t("/ %.2f 秒"), $0) } ?? L10n.t("秒"))
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    Toggle(L10n.t("長さを指定する"), isOn: $useLength)
                    if useLength {
                        HStack {
                            TextField("", value: $length, format: .number.precision(.fractionLength(2))).frame(width: 80)
                            Text(L10n.t("秒"))
                        }
                    } else {
                        Text(hasTimeline ? L10n.t("長さ: 素材の終わりまで") : L10n.t("長さ: 5 秒"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Spacer()
                Button(L10n.t("閉じる")) { close() }.keyboardShortcut(.cancelAction)
                Button(L10n.t("置換")) { replace() }.disabled(!canPlace || useLength)
                    .help(L10n.t("再生位置のクリップを、この素材で置き換えます(範囲は元のまま。素材の開始位置のコマを再生位置に合わせます)"))
                Button(L10n.t("3点編集")) { threePoint() }.disabled(!canPlace || useLength || !hasTimeline || model.project.rangeIn == nil || model.project.rangeOut == nil)
                    .help(L10n.t("素材の開始位置と、タイムラインのイン・アウトの範囲で、上書きで置きます"))
                Button(L10n.t("上書き")) { place(.overwrite) }.disabled(!canPlace)
                Button(L10n.t("挿入")) { place(.insert) }.keyboardShortcut(.defaultAction).disabled(!canPlace)
            }
        }
        .padding(20)
        .frame(width: 600)
        .onAppear {
            let req = model.sourceEditRequest
            selected = req?.path ?? items.first
            inPoint = max(0, req?.inPoint ?? 0)
            refresh(keepInPoint: true)
        }
        .onChange(of: selected) { _, _ in
            // マッチフレーム経由(開始位置が与えられている)なら、素材を選び直しても開始位置を保つ(BC11-20)
            let keep = Self.keepsInPointOnReselect(request: model.sourceEditRequest)
            if !keep { inPoint = 0 }
            refresh(keepInPoint: keep)
        }
        .onChange(of: inPoint) { _, _ in refreshThumbnail() }
    }

    /// 素材の選び直しで開始位置を保つか。開始位置つきで開いた(マッチフレーム経由)ときだけ保つ。通常経由は従来どおり 0 から。
    static func keepsInPointOnReselect(request: SourceEditRequest?) -> Bool { request?.inPoint != nil }

    /// 素材の長さを超えない開始位置(素材の長さが分かるときだけ収める)。
    static func clampedInPoint(_ inPoint: Double, duration: Double?) -> Double {
        guard let d = duration else { return max(0, inPoint) }
        return min(max(0, inPoint), max(0, d - 1.0 / 30))
    }

    private var canPlace: Bool { selected != nil && !busy && !model.isLocked && (!useLength || length > 0) }

    @ViewBuilder private var preview: some View {
        ZStack {
            Rectangle().fill(Color.black.opacity(0.6))
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: kind == .audio ? "waveform" : "film").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func place(_ mode: ProjectModel.SourcePlacement) {
        guard let path = selected else { return }
        busy = true
        Task { @MainActor in
            let ok = await model.placeSource(path: path, sourceIn: hasTimeline ? inPoint : 0, duration: useLength ? length : nil,
                                             mode: mode, sourceDuration: sourceDuration)
            busy = false
            if ok { close() }
        }
    }

    private func replace() {
        guard let path = selected else { return }
        busy = true
        Task { @MainActor in
            let ok = await model.replaceUnderPlayhead(path: path, sourceIn: hasTimeline ? inPoint : 0, sourceDuration: sourceDuration)
            busy = false
            if ok { close() }
        }
    }

    private func threePoint() {
        guard let path = selected else { return }
        busy = true
        Task { @MainActor in
            let ok = await model.placeSourceThreePoint(path: path, sourceIn: inPoint, sourceDuration: sourceDuration)
            busy = false
            if ok { close() }
        }
    }

    private func close() {
        model.sourceEditRequest = nil
        model.showSourceEditSheet = false
    }

    private func refresh(keepInPoint: Bool) {
        sourceDuration = nil
        thumbnail = nil
        guard let path = selected else { return }
        let k = ClipEditing.kindOf(path: path)
        Task { @MainActor in
            let d = await ClipEditing.probeDuration(url: URL(fileURLWithPath: path), kind: k)
            guard selected == path else { return }
            sourceDuration = d
            if keepInPoint, ClipEditing.hasSourceTimeline(k) { inPoint = Self.clampedInPoint(inPoint, duration: d) }
            refreshThumbnail()
        }
    }

    private func refreshThumbnail() {
        guard let path = selected else { thumbnail = nil; return }
        let url = URL(fileURLWithPath: path), t = inPoint
        switch ClipEditing.kindOf(path: path) {
        case .image:
            thumbnail = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        case .video:
            Task { @MainActor in
                let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 480, height: 270)
                gen.requestedTimeToleranceBefore = .zero
                gen.requestedTimeToleranceAfter = .zero
                let img = try? await gen.image(at: CMTime(seconds: max(0, t), preferredTimescale: 600)).image
                guard selected == path, inPoint == t else { return }
                thumbnail = img
            }
        default:
            thumbnail = nil
        }
    }
}

// MARK: - ボイスオーバー録音・Web カメラ収録

/// 収録シートの状態(録音器の状態・経過時間・できたファイル)。
@MainActor
final class CaptureRecordingController: ObservableObject {
    @Published var mode: CaptureRecorder.Mode = .voiceOver
    @Published private(set) var state: CaptureRecorder.State = .idle
    @Published var message: String?
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var finishedURL: URL?
    /// 置く時刻(録り始めた時の再生ヘッド)。
    private(set) var placeAt: Double = 0
    private let recorder = CaptureRecorder()
    private var timer: Timer?
    private var startedAt: Date?

    init() {
        recorder.onUnexpectedFinish = { [weak self] result in self?.finish(result, unexpected: true) }
    }

    var isActive: Bool { state != .idle }

    func start(at time: Double, directory: URL? = nil) {
        guard state == .idle else { return }
        let directory = directory ?? ScreenRecordingController.defaultOutputDirectory()
        message = nil
        finishedURL = nil
        placeAt = max(0, time)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            message = error.localizedDescription
            return
        }
        let url = CaptureRecorder.outputURL(mode: mode, in: directory, date: Date())
        recorder.start(mode: mode, to: url) { [weak self] result in
            guard let self else { return }
            self.state = self.recorder.state
            switch result {
            case .success:
                self.startedAt = Date()
                self.elapsed = 0
                self.timer?.invalidate()
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, let s = self.startedAt else { return }
                        self.elapsed = Date().timeIntervalSince(s)
                    }
                }
            case .failure(let e):
                self.message = e.description
            }
        }
        state = recorder.state
    }

    func stop() {
        guard state == .recording else { return }
        recorder.stop { [weak self] result in self?.finish(result, unexpected: false) }
        state = recorder.state
    }

    /// シートを閉じたとき。録音中なら止めてファイルを消す。
    func cancel() {
        timer?.invalidate(); timer = nil
        recorder.cancel()
        state = recorder.state
    }

    private func finish(_ result: Result<URL, CaptureRecorder.RecorderError>, unexpected: Bool) {
        timer?.invalidate(); timer = nil
        state = recorder.state
        switch result {
        case .success(let url):
            if unexpected { message = L10n.t("録音・収録が途中で止まりました(機器が外れた等)。そこまでの分を取り込みます") }
            finishedURL = url
        case .failure(let e):
            message = e.description
        }
    }
}

/// ファイル ▸ ボイスオーバー・カメラを収録…: マイク(ボイスオーバー)か、Web カメラ+マイクで録る。
/// 止めたら、できたファイルを素材として取り込み、録り始めた時の再生位置へ置く(「素材を追加」と同じ経路)。
struct CaptureRecordingSheet: View {
    @ObservedObject var model: ProjectModel
    @StateObject private var controller = CaptureRecordingController()
    @State private var added: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("ボイスオーバー・カメラを収録")).font(.headline)
            Picker(L10n.t("収録するもの"), selection: $controller.mode) {
                ForEach(CaptureRecorder.Mode.allCases, id: \.self) { m in Text(L10n.t(m.title)).tag(m) }
            }
            .pickerStyle(.segmented)
            .disabled(controller.isActive)
            Text(L10n.t("止めると、できたファイルを素材に取り込み、録り始めた時の再生位置へ置きます。保存先は「ムービー」フォルダです。初回はマイク・カメラの許可を求められます。"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let m = controller.message {
                Text(m).foregroundStyle(.red).font(.callout)
            }
            if let added {
                Label(String(format: L10n.t("取り込みました: %@"), added), systemImage: "checkmark.circle").font(.callout)
            }
            HStack {
                Spacer()
                if controller.state == .recording || controller.state == .stopping {
                    Circle().fill(.red).frame(width: 10, height: 10)
                    Text(ScreenRecordingFileNaming.elapsedText(controller.elapsed)).monospacedDigit()
                    Button(L10n.t("停止")) { controller.stop() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(controller.state != .recording)
                } else {
                    Button(L10n.t("閉じる")) { model.showCaptureRecordingSheet = false }
                        .keyboardShortcut(.cancelAction)
                    Button(controller.state == .starting ? L10n.t("準備中…") : L10n.t("録音・収録を開始")) {
                        added = nil
                        controller.start(at: model.currentTime)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(controller.isActive || model.isLocked)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        // 録音中・停止処理中に閉じると、ファイルが無言で消えてしまうため閉じさせない(画面収録と同じ)
        .interactiveDismissDisabled(controller.isActive)
        .onChange(of: controller.finishedURL) { _, url in
            guard let url else { return }
            let at = controller.placeAt
            Task { @MainActor in
                let ids = await model.addMedia(urls: [url], at: at)
                added = ids.isEmpty ? nil : url.lastPathComponent
                if ids.isEmpty { controller.message = L10n.t("ファイルはできましたが、プロジェクトに取り込めませんでした") + ": " + url.path }
            }
        }
        .onDisappear { controller.cancel() }
    }
}
