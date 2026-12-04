import AppKit
import MovieCutCore

/// 素材の場所の再指定の結果: つながった素材(旧 → 新)と、見つからなかった素材(旧パス)。結果のシートに出す。
struct MediaRelinkReport: Identifiable {
    struct Link: Identifiable, Equatable {
        /// 旧パス(対応表のキー)。プロジェクト内で一意。
        var id: String { from }
        var from: String
        var to: String
    }
    let id = UUID()
    var relinked: [Link]
    var unresolved: [String]
}

/// 素材の欠落: 書き出し前の確認、開いたときの案内、場所の再指定、パッケージ保存(ロジックは Core の `MissingMedia` / `MediaPackage`)。
extension ProjectModel {
    /// 欠けている素材があれば、書き出しを止める文言を出して true。無ければ false。
    @discardableResult
    func reportMissingMediaForExport() -> Bool {
        let missing = MissingMedia.find(in: project)
        guard !missing.isEmpty else { return false }
        errorTitle = "書き出せません(素材が見つかりません)"
        errorMessage = MissingMedia.blockMessage(missing)
        statusText = "欠けている素材が \(missing.count) 件あります。ファイル ▸ 素材の場所を再指定… で直せます"
        return true
    }

    /// 書類を開いたとき(書類ごとに 1 回): 欠けた素材があれば案内を出す。
    /// 目印(相対パス)で直るものは先に直す(Undo は 1 回)。直らないものが残ったら、
    /// 「フォルダから探す」「パッケージとして保存…」「あとで」を選ばせる。
    func offerMissingMediaOnOpen() {
        guard !offeredMissingMediaOnOpen, let window else { return }
        offeredMissingMediaOnOpen = true
        var missing = MissingMedia.find(in: project)
        guard !missing.isEmpty else { return }
        let projectDir = fileURL?.deletingLastPathComponent().path
        let hinted = MissingMedia.relink(project, candidates: [:], projectDir: projectDir)
        if hinted.relinked > 0, edit("素材の場所の復元", { $0 = hinted.project }) {
            missing = MissingMedia.find(in: project)
        }
        guard !missing.isEmpty else { statusText = "目印から素材の場所を直しました"; return }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(format: L10n.t("欠けている素材が %d 件あります"), missing.count)
        alert.informativeText = MissingMedia.blockMessage(missing, limit: 5)
        alert.addButton(withTitle: L10n.t("フォルダから探す"))
        alert.addButton(withTitle: L10n.t("パッケージとして保存…"))
        alert.addButton(withTitle: L10n.t("あとで"))
        alert.beginSheetModal(for: window) { [weak self] resp in
            guard let self else { return }
            switch resp {
            case .alertFirstButtonReturn: self.chooseAndRelinkMedia()
            case .alertSecondButtonReturn: self.saveAsPackage()
            default: break
            }
        }
    }

    /// ファイル ▸ 素材の場所を再指定…: フォルダを選び、その中から同じファイル名の素材を探して差し替える。Undo は 1 回。
    func chooseAndRelinkMedia() {
        guard !isLocked, !MissingMedia.find(in: project).isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.t("素材を探すフォルダを選ぶ(中のフォルダも探します)")
        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            self.relinkMedia(in: url)
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    /// フォルダの中を再帰的に探し、欠けた素材を差し替える(ロジックは Core の `MediaRelinker`)。
    /// フィンガープリントのある素材はハッシュが一致したものだけつなぐ。つながった数を返す(0 なら何も変えない)。
    /// つながった素材と見つからなかった素材の一覧を `relinkReport` に出し、結果のシートを表示する。
    @discardableResult
    func relinkMedia(in folder: URL) -> Int {
        guard !isLocked else { return 0 }
        let dir = fileURL?.deletingLastPathComponent().path
        let r = MediaRelinker.relinkProject(project, projectDir: dir, candidateFolders: [folder])
        let applied = !r.mapping.isEmpty && edit("素材の場所の再指定") { $0 = MediaRelinker.applying(r.mapping, to: $0) }
        let linked = applied ? r.mapping.count : 0
        let links = applied ? r.mapping.keys.sorted().map { MediaRelinkReport.Link(from: $0, to: r.mapping[$0] ?? "") } : []
        if !links.isEmpty || !r.unresolved.isEmpty {
            relinkReport = MediaRelinkReport(relinked: links, unresolved: r.unresolved)
        }
        guard linked > 0 else {
            statusText = "フォルダ内に一致する素材が見つかりませんでした(欠けている素材 \(r.unresolved.count) 件)"
            return 0
        }
        statusText = "素材 \(linked) 件の場所を直しました。残り \(r.unresolved.count) 件"
        return linked
    }

    /// 保存データを作る(主スレッドを待たない。保存も自動保存も、この形で符号化する)。
    /// 素材のフィンガープリントを最新にしてから符号化する。編集中のプロジェクトは変えない。
    /// 読めない(欠けている)素材は今回は付かないが、いまも参照されていれば以前の記録を残す(再リンクの手がかり)。
    nonisolated static func encodeForSave(_ p: Project, folder: String?, cache: MediaFingerprintCache) throws -> Data {
        var saved = MediaFingerprintCollector.attaching(to: p, projectDir: folder, compute: cache.fingerprint(atPath:))
        let referenced = Set(MediaFingerprintCollector.referencedSources(in: p))
        for (src, fp) in p.mediaFingerprints where referenced.contains(src) && saved.mediaFingerprints[src] == nil {
            saved.mediaFingerprints[src] = fp
        }
        return try saved.encoded()
    }

    /// パッケージの計画づくり(素材ごとの属性読み)とコピーを行う。重いので背景から呼ぶ(メインアクターに依存しない)。
    /// テスト用: `buildPackage` が実行されたスレッド(メインか)を記録する仕掛け。本番では nil。
    nonisolated(unsafe) static var packageThreadProbe: (@Sendable (Bool) -> Void)?

    /// `buildPackage` を背景で実行する本番の入口(`saveAsPackage` が使う)。
    nonisolated static func buildPackageInBackground(_ saved: Project, folder: URL, name: String, projectDir: URL?, legacyProxyDirectory legacy: URL) async -> Result<MediaPackage.Plan, Error> {
        await Task.detached(priority: .userInitiated) { () -> Result<MediaPackage.Plan, Error> in
            Result { try Self.buildPackage(saved, folder: folder, name: name, projectDir: projectDir, legacyProxyDirectory: legacy) }
        }.value
    }

    nonisolated static func buildPackage(_ saved: Project, folder: URL, name: String, projectDir: URL?, legacyProxyDirectory legacy: URL) throws -> MediaPackage.Plan {
        packageThreadProbe?(Thread.isMainThread)
        let fm = FileManager.default
        let plan = MediaPackage.plan(saved, size: { p in
            (try? fm.attributesOfItem(atPath: p)[.size] as? NSNumber)?.int64Value
        }, modified: { p in
            (try? fm.attributesOfItem(atPath: p)[.modificationDate] as? Date)?.timeIntervalSince1970
        }, proxyFile: { src in
            ProxyAssets.locate(source: src, in: saved, projectDir: projectDir, legacyDirectory: legacy)?.url
        })
        try MediaPackage.write(plan, to: folder, projectName: name)
        return plan
    }

    /// ファイル ▸ パッケージとして保存…: 親フォルダを選び、その中に「<書類名> パッケージ」を作って
    /// プロジェクトと使っている素材(media/)を入れる。今の書類は変えない。
    func saveAsPackage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.t("パッケージを作るフォルダを選ぶ")
        panel.prompt = L10n.t("ここに作る")
        let name = documentName
        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let parent = panel.url, let self else { return }
            let fm = FileManager.default
            var folder = parent.appendingPathComponent("\(name) パッケージ", isDirectory: true)
            var n = 2
            while fm.fileExists(atPath: folder.path) {
                folder = parent.appendingPathComponent("\(name) パッケージ \(n)", isDirectory: true)
                n += 1
            }
            let saved = self.savedProject
            let curFolder = self.projectFolderURL, legacy = self.proxyDirectory
            self.busyMessage = "パッケージを作っています…"
            Task { @MainActor [weak self] in
                // 属性読み(plan)とコピー一式(write)は重いので、メインアクターの外で実行する
                let result = await Self.buildPackageInBackground(saved, folder: folder, name: name, projectDir: curFolder, legacyProxyDirectory: legacy)
                guard let self else { return }
                self.busyMessage = nil
                switch result {
                case .success(let plan):
                    self.statusText = "パッケージを作りました: \(folder.lastPathComponent)(素材 \(plan.copies.count) 件)"
                    if !plan.skipped.isEmpty { self.statusText += "。見つからず入れなかった素材 \(plan.skipped.count) 件" }
                case .failure(let error):
                    self.errorTitle = "パッケージを作れませんでした"
                    self.errorMessage = error.localizedDescription
                }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }
}

/// 未使用の素材の整理(ロジックは Core の `UnusedMedia`)。ディスクのファイルは消さない。
extension ProjectModel {
    /// `paths` を素材リストから外す。nil なら未使用をすべて外す(一括削除)。どちらも Undo は 1 回。
    @discardableResult
    func removeUnusedMedia(_ paths: Set<String>?) -> Bool {
        guard !isLocked else { return false }
        let ok = edit(paths == nil ? "未使用の素材の一括削除" : "未使用の素材の削除") { p in
            if let paths { UnusedMedia.remove(paths, from: &p) } else { UnusedMedia.removeAll(from: &p) }
        }
        if ok { statusText = "未使用の素材を素材リストから外しました(ディスクのファイルは消えません)" }
        return ok
    }
}
