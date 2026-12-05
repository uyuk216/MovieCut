import Foundation
import AppKit
import UniformTypeIdentifiers
import MovieCutCore

/// ファイル ▸ FCP XMLを読み込む… / 出力 ▸ FCP XML形式(.xml)で書き出す… / EDL形式(.edl)で書き出す…。
/// 交換形式(FCP XML = XMEML、EDL = CMX 3600)による他ソフトとのプロジェクト受け渡し(移行支援)。
/// 対応できない要素は、書き出し・読み込みのどちらでもレポート(理由つき)をアラートで必ず見せる
/// (黙って落とさない。YmmpExporter と同じ作法)。対応範囲の詳細は docs/FCPXMLとEDL.md。
extension ProjectModel {

    // MARK: FCP XML 書き出し

    func chooseAndExportFcpXml() {
        guard canExport else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "xml") ?? .data]
        panel.nameFieldStringValue = documentName + ".xml"
        panel.canCreateDirectories = true
        panel.title = L10n.t("FCP XML形式(.xml)で書き出す")
        panel.message = L10n.t("Premiere Pro 等で開ける FCP XML(XMEML)として書き出します。対応できない要素は、書き出し後に一覧でお知らせします。")

        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let picked = panel.url, let self else { return }
            let url = picked.pathExtension.lowercased() == "xml" ? picked : picked.appendingPathExtension("xml")
            do {
                let report = try FcpXmlExporter.write(project: self.project, to: url, sequenceName: self.documentName)
                NSWorkspace.shared.activateFileViewerSelecting([url])
                showInterchangeReport(title: "FCP XML形式で書き出しました", lines: report.summaryLines, hasLoss: report.hasLoss)
            } catch {
                let alert = NSAlert(error: error)
                if let w = self.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    // MARK: EDL 書き出し

    func chooseAndExportEdl() {
        guard canExport else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "edl") ?? .data]
        panel.nameFieldStringValue = documentName + ".edl"
        panel.canCreateDirectories = true
        panel.title = L10n.t("EDL形式(.edl)で書き出す")
        panel.message = L10n.t("CMX 3600 形式のカットリストとして書き出します(映像 1 トラック + 音声最大 4 トラック)。対応できない要素は、書き出し後に一覧でお知らせします。")

        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let picked = panel.url, let self else { return }
            let url = picked.pathExtension.lowercased() == "edl" ? picked : picked.appendingPathExtension("edl")
            do {
                let report = try EdlExporter.write(project: self.project, to: url, title: self.documentName)
                NSWorkspace.shared.activateFileViewerSelecting([url])
                let lines = report.summaryLines
                showInterchangeReport(title: "EDL形式で書き出しました", lines: lines, hasLoss: report.hasLoss)
            } catch {
                let alert = NSAlert(error: error)
                if let w = self.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    // MARK: FCP XML 読み込み

    /// 開くパネルで .xml を選び、内容を確認してから今のプロジェクトを置き換える(1 回の Undo で戻せる)。
    func chooseAndImportFcpXml() {
        guard !isLocked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "xml") ?? .data]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.t("FCP XMLを読み込む")
        panel.message = L10n.t("FCP XML(XMEML)を読み込み、今のプロジェクトをその内容に置き換えます(取り消しで戻せます)。対応できない要素は、読み込み後に一覧でお知らせします。")

        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            self.importForeignProject(at: url)
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    // MARK: Premiere Pro プロジェクト(.prproj)読み込み

    /// 開くパネルで .prproj を選び、内容を確認してから今のプロジェクトを置き換える(1 回の Undo で戻せる)。
    func chooseAndImportPrproj() {
        guard !isLocked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "prproj") ?? .data]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.t("Premiere Pro プロジェクト(.prproj)を読み込む")
        panel.message = L10n.t("Premiere Pro プロジェクト(.prproj)を読み込み、今のプロジェクトをその内容に置き換えます(取り消しで戻せます)。対応できない要素は、読み込み後に一覧でお知らせします。")

        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            self.importForeignProject(at: url)
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    // MARK: OTIO 書き出し・読み込み

    func chooseAndExportOtio() {
        guard canExport else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "otio") ?? .data]
        panel.nameFieldStringValue = documentName + ".otio"
        panel.canCreateDirectories = true
        panel.title = L10n.t("OTIO で書き出す")
        panel.message = L10n.t("OpenTimelineIO(.otio, JSON)として書き出します。対応できない要素は、書き出し後に一覧でお知らせします。")

        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let picked = panel.url, let self else { return }
            let url = picked.pathExtension.lowercased() == "otio" ? picked : picked.appendingPathExtension("otio")
            do {
                let report = try OtioExporter.write(project: self.project, to: url, name: self.documentName)
                NSWorkspace.shared.activateFileViewerSelecting([url])
                self.showInterchangeReport(title: "OTIO で書き出しました", lines: report.summaryLines, hasLoss: report.hasLoss)
            } catch {
                let alert = NSAlert(error: error)
                if let w = self.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    /// 開くパネルで .otio を選び、今のプロジェクトを置き換える(1 回の Undo で戻せる)。
    func chooseAndImportOtio() {
        guard !isLocked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "otio") ?? .data]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.t("OTIO を読み込む")
        panel.message = L10n.t("OpenTimelineIO(.otio)を読み込み、今のプロジェクトをその内容に置き換えます(取り消しで戻せます)。対応できない要素は、読み込み後に一覧でお知らせします。")

        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            self.importForeignProject(at: url)
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    // MARK: 他社形式の取り込み(パネル・ドロップ・「開く」共通)

    /// パネル・ドロップ共通: 他社形式ファイルを読み込み、今のプロジェクトを置き換える(1 回の Undo で戻せる)。
    func importForeignProject(at url: URL) {
        guard !isLocked else { return }
        do {
            let out = try ForeignProjectImporter.importFile(at: url)
            applyRoot(out.project, name: out.format.importActionName)
            showInterchangeReport(title: out.format.importReportTitle, lines: out.summaryLines, hasLoss: out.hasLoss)
        } catch {
            let alert = NSAlert(error: error)
            if let w = window { alert.beginSheetModal(for: w) } else { alert.runModal() }
        }
    }

    /// 開くパネルで .ymmp を選び、今のプロジェクトを置き換える(1 回の Undo で戻せる)。
    func chooseAndImportYmmp() {
        guard !isLocked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ymmp") ?? .data]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.t("YMM4プロジェクト(.ymmp)を読み込む")
        panel.message = L10n.t("YMM4(ゆっくりMovieMaker4)のプロジェクト(.ymmp)を読み込み、今のプロジェクトをその内容に置き換えます(取り消しで戻せます)。対応できない要素は、読み込み後に一覧でお知らせします。")

        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            self.importForeignProject(at: url)
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    /// 「開く」で他社形式を取り込んだ書類が、画面に出たときに 1 度だけレポートを見せる。
    func presentPendingImportReportIfNeeded() {
        guard let report = pendingImportReport else { return }
        pendingImportReport = nil
        showInterchangeReport(title: report.title, lines: report.lines, hasLoss: report.hasLoss)
    }

    // MARK: EDL 読み込み

    /// 開くパネルで .edl を選び、今のプロジェクトを置き換える(1 回の Undo で戻せる)。
    /// fps は EDL に記録されていないため、読み込み側の自動決定(ドロップフレームの証拠があれば 29.97、無ければ 30)に従う。
    func chooseAndImportEdl() {
        guard !isLocked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "edl") ?? .data]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.t("EDLを読み込む")
        panel.message = L10n.t("EDL(CMX 3600)を読み込み、今のプロジェクトをその内容に置き換えます(取り消しで戻せます)。フレームレートは EDL に記録されていないため、内容から推定します。対応できない要素は、読み込み後に一覧でお知らせします。")

        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            do {
                let out = try EdlImporter.read(from: url)
                self.applyRoot(out.project, name: "EDLを読み込む")
                self.showInterchangeReport(title: "EDLを読み込みました", lines: out.report.summaryLines, hasLoss: out.report.hasLoss)
            } catch {
                let alert = NSAlert(error: error)
                if let w = self.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    // MARK: AviUtl プロジェクト(.exo)読み込み

    /// 開くパネルで .exo を選び、今のプロジェクトを置き換える(1 回の Undo で戻せる)。
    func chooseAndImportExo() {
        guard !isLocked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "exo") ?? .data]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.t("AviUtl プロジェクト(.exo)を読み込む")
        panel.message = L10n.t("AviUtl 拡張編集のプロジェクト(.exo)を読み込み、今のプロジェクトをその内容に置き換えます(取り消しで戻せます)。対応できない要素は、読み込み後に一覧でお知らせします。")

        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            do {
                let out = try ExoImporter.read(from: url)
                self.applyRoot(out.project, name: "AviUtl プロジェクト(.exo)を読み込む")
                self.showInterchangeReport(title: "AviUtl プロジェクトを読み込みました", lines: out.report.summaryLines, hasLoss: out.report.hasLoss)
            } catch {
                let alert = NSAlert(error: error)
                if let w = self.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    // MARK: レポート表示(共通)

    private func showInterchangeReport(title: String, lines: [String], hasLoss: Bool) {
        let alert = NSAlert()
        alert.messageText = L10n.t(title)
        if hasLoss { alert.alertStyle = .warning }
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "OK")
        if let w = window { alert.beginSheetModal(for: w) } else { alert.runModal() }
    }
}

extension ForeignProjectFormat {
    /// 読み込み後のレポートのタイトル(showInterchangeReport が翻訳する)。
    var importReportTitle: String {
        switch self {
        case .fcpXML: return "FCP XMLを読み込みました"
        case .premiere: return "Premiere Pro プロジェクトを読み込みました"
        case .otio: return "OTIO を読み込みました"
        case .ymmp: return "YMM4プロジェクトを読み込みました"
        case .edl: return "EDLを読み込みました"
        case .exo: return "AviUtl プロジェクトを読み込みました"
        }
    }
    /// 取り消しメニューに出る操作名。
    var importActionName: String {
        switch self {
        case .fcpXML: return "FCP XMLを読み込む"
        case .premiere: return "Premiere Pro プロジェクト(.prproj)を読み込む"
        case .otio: return "OTIO を読み込む"
        case .ymmp: return "YMM4プロジェクト(.ymmp)を読み込む"
        case .edl: return "EDLを読み込む"
        case .exo: return "AviUtl プロジェクト(.exo)を読み込む"
        }
    }
}
