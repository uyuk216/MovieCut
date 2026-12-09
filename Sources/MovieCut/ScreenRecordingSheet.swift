import SwiftUI
import AppKit
import MovieCutCore

/// 画面収録シート(ファイル ▸ 画面を収録…)。
/// 許可が無いときは始めずに案内を出す。収録が終わったら、できた .mov を既存の「素材を追加」と
/// 同じ経路(`addMedia`)でプロジェクトへ入れる。
struct ScreenRecordingSheet: View {
    @ObservedObject var model: ProjectModel
    @StateObject private var controller = ScreenRecordingController()
    @State private var addedToProject = false
    @State private var addFailure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("画面を収録"))
                .font(.headline)

            if !controller.permissionGranted {
                permissionGuide
            } else {
                settingsForm
            }

            if !controller.notices.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(controller.notices, id: \.self) { notice in
                        Label(notice, systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
            }

            if let error = controller.error {
                VStack(alignment: .leading, spacing: 4) {
                    Text(error.message)
                        .foregroundStyle(.red)
                    if let guidance = error.guidance {
                        Text(guidance)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if controller.phase == .finished, let url = controller.finishedURL {
                if let addFailure {
                    Label(addFailure, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.red)
                } else {
                    Label(addedToProject ? "収録をプロジェクトに追加しました: \(url.lastPathComponent)" : "収録しました: \(url.lastPathComponent)",
                          systemImage: "checkmark.circle")
                        .font(.callout)
                }
            }

            HStack {
                Spacer()
                if controller.phase == .recording || controller.phase == .paused || controller.phase == .stopping {
                    HStack(spacing: 8) {
                        Circle().fill(controller.phase == .paused ? Color.orange : Color.red).frame(width: 10, height: 10)
                        if controller.phase == .paused {
                            Text(L10n.t("一時停止中")).font(.callout)
                        }
                        Text(ScreenRecordingFileNaming.elapsedText(controller.elapsed))
                            .monospacedDigit()
                        if controller.phase == .recording {
                            Button(L10n.t("一時停止")) { Task { await controller.pauseRecording() } }
                        } else if controller.phase == .paused {
                            Button(L10n.t("再開")) { Task { await controller.resumeRecording() } }
                        }
                        Button(L10n.t("停止")) { Task { await controller.stopRecording() } }
                            .disabled(!(controller.phase == .recording || controller.phase == .paused))
                    }
                } else {
                    Button(L10n.t("閉じる")) { close() }
                        .keyboardShortcut(.cancelAction)
                    if controller.permissionGranted {
                        Button(controller.phase == .failed || controller.phase == .finished ? "もう一度" : "収録を開始") {
                            if controller.phase == .failed || controller.phase == .finished {
                                controller.backToIdle()
                            } else {
                                Task { await controller.startRecording() }
                            }
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(controller.machine.isActive)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        // 準備中・収録中・停止処理中に閉じると、収録ファイルが無言で消えてしまうため閉じさせない
        .interactiveDismissDisabled(controller.machine.isActive)
        .onAppear {
            controller.refreshPermission()
            if controller.permissionGranted { Task { await controller.refreshTargets() } }
        }
        .onChange(of: controller.finishedURL) { _, url in
            guard let url else { return }
            Task { @MainActor in
                addedToProject = false
                addFailure = nil
                addFailure = await model.addRecordedMedia(url)
                addedToProject = addFailure == nil
            }
        }
        .onDisappear {
            Task { await controller.cancelIfNeeded() }
        }
    }

    // MARK: 許可の案内

    private var permissionGuide: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.t("画面収録の許可が必要です"), systemImage: "lock.shield")
                .font(.subheadline).bold()
            Text(L10n.t("Mac の画面を収録するには、システム設定で Movie Cut に「画面収録」の許可が必要です。許可がない間は収録を始めません。"))
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Button(L10n.t("許可を求める")) { controller.requestPermission() }
                Button(L10n.t("システム設定を開く")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button(L10n.t("許可の状態を確認")) {
                    controller.refreshPermission()
                    if controller.permissionGranted { Task { await controller.refreshTargets() } }
                }
            }
        }
    }

    // MARK: 設定

    private var settingsForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(L10n.t("対象"), selection: $controller.kind) {
                ForEach(ScreenCaptureSourceKind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .disabled(controller.machine.isActive)

            switch controller.kind {
            case .display, .region, .applications:
                HStack {
                    Picker(L10n.t("ディスプレイ"), selection: $controller.displayID) {
                        ForEach(controller.targets.displays, id: \.displayID) { d in
                            Text(d.title).tag(d.displayID)
                        }
                    }
                    Button(L10n.t("更新")) { Task { await controller.refreshTargets() } }
                }
                .disabled(controller.machine.isActive)
            case .window:
                HStack {
                    Picker(L10n.t("ウィンドウ"), selection: $controller.windowID) {
                        ForEach(controller.targets.windows, id: \.windowID) { w in
                            Text(w.title).tag(w.windowID)
                        }
                    }
                    Button(L10n.t("更新")) { Task { await controller.refreshTargets() } }
                }
                .disabled(controller.machine.isActive)
            }

            if controller.kind == .applications {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.t("アプリ(複数選べます)"))
                            .font(.callout)
                        Spacer()
                        Text(String(format: L10n.t("%d 個選択中"), controller.applicationSelection.count))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if controller.targets.applications.isEmpty {
                        Text(L10n.t("起動中のアプリがありません。「更新」で一覧を取り直してください。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(controller.targets.applications, id: \.bundleID) { app in
                                    Toggle(app.name, isOn: Binding(
                                        get: { controller.applicationSelection.contains(app.bundleID) },
                                        set: { controller.setApplicationSelected(app.bundleID, selected: $0) }))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 132)
                    }
                    Text(L10n.t("選んだアプリだけが写ります。システムの音を入れる場合、入るのは選んだアプリの音だけです。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .disabled(controller.machine.isActive)
            }

            if controller.kind == .region {
                HStack(spacing: 10) {
                    numberField("X", value: $controller.regionX)
                    numberField("Y", value: $controller.regionY)
                    numberField("幅", value: $controller.regionWidth)
                    numberField("高さ", value: $controller.regionHeight)
                }
                .disabled(controller.machine.isActive)
                Text(L10n.t("ディスプレイの左上からの位置と大きさ(ポイント)です。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle(L10n.t("システムの音を入れる"), isOn: $controller.includeSystemAudio)
                .disabled(controller.machine.isActive)
            Toggle(L10n.t("マイクを入れる"), isOn: $controller.includeMicrophone)
                .disabled(controller.machine.isActive)
            HStack {
                Picker(L10n.t("解像度"), selection: $controller.resolutionScale) {
                    ForEach(ScreenRecordingResolutionScale.allCases, id: \.self) { scale in
                        Text(scale.title).tag(scale)
                    }
                }
                .fixedSize()
                Picker(L10n.t("カメラ小窓"), selection: $controller.cameraOverlay) {
                    ForEach(ScreenRecordingCameraOverlay.allCases, id: \.self) { overlay in
                        Text(overlay.title).tag(overlay)
                    }
                }
                .fixedSize()
            }
            .disabled(controller.machine.isActive)
            HStack {
                Picker(L10n.t("フレームレート"), selection: $controller.fps) {
                    Text("15 fps").tag(15)
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
                .fixedSize()
                Spacer()
                Text(String(format: L10n.t("保存先: %@"), controller.outputDirectory.lastPathComponent))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button(L10n.t("変更…")) { chooseOutputDirectory() }
                    .disabled(controller.machine.isActive)
            }
            .disabled(controller.machine.isActive)
        }
    }

    private func numberField(_ label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(L10n.t(label))
            TextField(L10n.t(label), value: value, format: .number)
                .frame(width: 64)
        }
    }

    private func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = controller.outputDirectory
        panel.prompt = L10n.t("選択")
        if FilePanelPresenter.shared.runModal(panel) == .OK, let url = panel.url {
            controller.outputDirectory = url
        }
    }

    private func close() {
        Task { await controller.cancelIfNeeded() }
        model.showScreenRecordingSheet = false
    }
}
