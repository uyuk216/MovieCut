import AppKit
import MovieCutCore

/// AI 連携の画面部品(NSAlert ベース)。送信前の確認・結果の確認・設定。薄く保つ(判断は ProjectModel+AI と Core)。
@MainActor
enum AIDialogs {
    /// 結果の確認で押されたボタンと、(編集可なら)直した文字。
    struct Review { var button: Int; var text: String }

    private static func textView(_ text: String, editable: Bool, height: CGFloat = 260) -> NSScrollView {
        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: height))
        sv.hasVerticalScroller = true
        sv.borderType = .bezelBorder
        let tv = PlainRenderingTextView(frame: sv.bounds)
        tv.isEditable = editable
        tv.isRichText = false
        tv.font = .systemFont(ofSize: 12)
        tv.string = text
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = true
        sv.documentView = tv
        return sv
    }

    /// 送る前の確認。送り先と、送る文そのものを見せる。「送信」を押したときだけ true。
    static func confirmSend(destination: String, prompt: String) -> Bool {
        let a = NSAlert()
        a.messageText = L10n.t("AI に次の内容を送ります")
        a.informativeText = String(format: L10n.t("送信先: %@\nこのウインドウで見えている内容だけが送られます。自動では送りません。"), destination)
        a.accessoryView = textView(prompt, editable: false)
        a.addButton(withTitle: L10n.t("送信"))
        a.addButton(withTitle: L10n.t("キャンセル"))
        return a.runModal() == .alertFirstButtonReturn
    }

    /// 結果の確認。`buttons` の先頭が主ボタン、最後がキャンセル。
    static func review(title: String, message: String, text: String, editable: Bool, buttons: [String]) -> Review? {
        let a = NSAlert()
        a.messageText = L10n.t(title)
        a.informativeText = L10n.t(message)
        let tv = textView(text, editable: editable)
        a.accessoryView = tv
        buttons.forEach { a.addButton(withTitle: L10n.t($0)) }
        let r = a.runModal()
        let idx = r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard idx >= 0, idx < buttons.count - 1 else { return nil }
        return Review(button: idx, text: (tv.documentView as? NSTextView)?.string ?? text)
    }

    /// 1 行ずつの入力欄(ラベル, 初期値)。OK のとき値を返す。
    static func form(title: String, message: String, fields: [(String, String)], okTitle: String) -> [String]? {
        let a = NSAlert()
        a.messageText = L10n.t(title)
        a.informativeText = L10n.t(message)
        let rowH: CGFloat = 28
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: rowH * CGFloat(fields.count)))
        var inputs: [NSTextField] = []
        for (i, f) in fields.enumerated() {
            let y = box.frame.height - rowH * CGFloat(i + 1)
            let label = NSTextField(labelWithString: L10n.t(f.0))
            label.frame = NSRect(x: 0, y: y + 4, width: 110, height: 20)
            let field = NSTextField(string: f.1)
            field.frame = NSRect(x: 115, y: y + 2, width: 305, height: 24)
            box.addSubview(label); box.addSubview(field)
            inputs.append(field)
        }
        a.accessoryView = box
        a.addButton(withTitle: L10n.t(okTitle))
        a.addButton(withTitle: L10n.t("キャンセル"))
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        return inputs.map(\.stringValue)
    }

    /// 言い換えの種類を選ぶ。
    /// 翻訳先の言語を選ぶ(字幕の数を見せる)。キャンセルなら nil。
    static func chooseTranslateLanguage(count: Int) -> AITranslatePrompt.Language? {
        let a = NSAlert()
        a.messageText = L10n.t("字幕を翻訳して書き出す")
        a.informativeText = String(format: L10n.t("字幕 %d 件を AI で訳し、SRT にします(時刻はそのまま)。次の画面で、送る内容を確認できます。"), count)
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        pop.addItems(withTitles: AITranslatePrompt.Language.allCases.map { L10n.t($0.label) })
        a.accessoryView = pop
        a.addButton(withTitle: L10n.t("次へ"))
        a.addButton(withTitle: L10n.t("キャンセル"))
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        return AITranslatePrompt.Language.allCases[max(0, pop.indexOfSelectedItem)]
    }

    static func chooseRewriteMode(original: String) -> AIRewritePrompt.Mode? {
        let a = NSAlert()
        a.messageText = L10n.t("セリフを AI で直す")
        a.informativeText = String(format: L10n.t("元のセリフ: %@\n\nどう直しますか。(次の画面で、送る内容を確認できます)"), original)
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        pop.addItems(withTitles: AIRewritePrompt.Mode.allCases.map { L10n.t($0.title) })
        a.accessoryView = pop
        a.addButton(withTitle: L10n.t("次へ"))
        a.addButton(withTitle: L10n.t("キャンセル"))
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        return AIRewritePrompt.Mode.allCases[max(0, pop.indexOfSelectedItem)]
    }

    /// ファイル ▸ AI の設定…。鍵は保存しない(パスとコマンドだけ。仕様08)。
    static func editSettings() {
        let ctl = AISettingsDialogController(settings: AISettings.load())
        let a = NSAlert()
        a.messageText = L10n.t("AI の設定")
        a.informativeText = L10n.t("クラウドの鍵はこのアプリに保存しません。Claude Code / Codex は、インストール済みの CLI をそのまま使います(ログインは CLI 側です)。パスは空なら自動で探します。AI は、メニューから操作したときだけ呼ばれます。")
        a.accessoryView = ctl.view
        a.addButton(withTitle: L10n.t("保存"))
        a.addButton(withTitle: L10n.t("キャンセル"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        ctl.currentSettings().save()
    }

}

/// AI の設定ダイアログの部品と状態(仕様08)。種類ごとに欄の値(コマンド／
/// CLI のパス)を持ち替え、接続テストの結果をその場に出すためにクラスにしている。
@MainActor
private final class AISettingsDialogController: NSObject {
    private let base: AISettings
    private var kind: AIProviderKind
    private var slots: [AIProviderKind: String]
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 168))
    private let kindPop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fieldLabel = NSTextField(labelWithString: "")
    private let field = NSTextField(string: "")
    private let timeoutField = NSTextField(string: "")
    private let testButton = NSButton(title: "", target: nil, action: nil)
    private let testResult = NSTextField(labelWithString: "")

    init(settings: AISettings) {
        base = settings
        kind = settings.kind
        slots = [.none: "", .command: settings.command, .claudeCode: settings.claudeCodePath, .codex: settings.codexPath]
        super.init()
        func label(_ text: String, _ y: CGFloat) -> NSTextField {
            let l = NSTextField(labelWithString: L10n.t(text))
            l.frame = NSRect(x: 0, y: y + 4, width: 120, height: 20)
            view.addSubview(l)
            return l
        }
        _ = label("使い方", 138)
        kindPop.addItems(withTitles: AIProviderKind.allCases.map { L10n.t($0.title) })
        kindPop.selectItem(at: AIProviderKind.allCases.firstIndex(of: kind) ?? 0)
        kindPop.frame = NSRect(x: 125, y: 138, width: 335, height: 26)
        kindPop.target = self
        kindPop.action = #selector(kindChanged)
        view.addSubview(kindPop)
        fieldLabel.frame = NSRect(x: 0, y: 112, width: 120, height: 20)
        view.addSubview(fieldLabel)
        field.stringValue = slots[kind] ?? ""
        field.frame = NSRect(x: 125, y: 108, width: 335, height: 26)
        view.addSubview(field)
        _ = label("待つ秒数", 78)
        timeoutField.stringValue = String(settings.timeoutSeconds)
        timeoutField.frame = NSRect(x: 125, y: 78, width: 335, height: 26)
        view.addSubview(timeoutField)
        testButton.title = L10n.t("接続テスト")
        testButton.bezelStyle = .rounded
        testButton.frame = NSRect(x: 125, y: 44, width: 120, height: 26)
        testButton.target = self
        testButton.action = #selector(testTapped)
        view.addSubview(testButton)
        testResult.frame = NSRect(x: 125, y: 2, width: 335, height: 38)
        testResult.font = .systemFont(ofSize: 11)
        testResult.usesSingleLineMode = false
        testResult.lineBreakMode = .byWordWrapping
        view.addSubview(testResult)
        refreshField()
    }

    @objc private func kindChanged() {
        slots[kind] = field.stringValue
        kind = AIProviderKind.allCases[max(0, kindPop.indexOfSelectedItem)]
        field.stringValue = slots[kind] ?? ""
        testResult.stringValue = ""
        refreshField()
    }

    private func refreshField() {
        switch kind {
        case .none:
            fieldLabel.stringValue = L10n.t("コマンド")
            field.placeholderString = ""
            field.isEnabled = false
        case .command:
            fieldLabel.stringValue = L10n.t("コマンド")
            field.placeholderString = "claude -p"
            field.isEnabled = true
        case .claudeCode, .codex:
            fieldLabel.stringValue = L10n.t("パス")
            field.placeholderString = kind.tool!.resolvedPath(override: "") ?? L10n.t("見つかりません")
            field.isEnabled = true
        }
    }

    @objc private func testTapped() {
        let s = currentSettings()
        testButton.isEnabled = false
        testResult.stringValue = L10n.t("テスト中…")
        Task { @MainActor in
            do {
                let reply = try await s.testConnection()
                testResult.stringValue = String(format: L10n.t("つながりました: %@"), reply)
            } catch {
                testResult.stringValue = (error as? AIError)?.errorDescription ?? error.localizedDescription
            }
            testButton.isEnabled = true
        }
    }

    /// いま画面に出ている値で設定を組み立てる(保存時とテスト時で共通)。
    func currentSettings() -> AISettings {
        slots[kind] = field.stringValue
        var s = base
        s.kind = kind
        s.command = (slots[.command] ?? "").trimmingCharacters(in: .whitespaces)
        s.claudeCodePath = (slots[.claudeCode] ?? "").trimmingCharacters(in: .whitespaces)
        s.codexPath = (slots[.codex] ?? "").trimmingCharacters(in: .whitespaces)
        s.timeoutSeconds = TimeoutFieldValue.resolve(timeoutField.stringValue, current: s.timeoutSeconds, range: AISettings.timeoutRange)
        return s
    }
}


/// 設定ダイアログの「待つ秒数」欄の読み取り。数字でない文字のときは、既存の設定値をそのまま残す(範囲外は範囲内へ丸める)。
enum TimeoutFieldValue {
    static func resolve(_ text: String, current: Int, range: ClosedRange<Int>) -> Int {
        let v = Int(text.trimmingCharacters(in: .whitespaces)) ?? current
        return min(max(v, range.lowerBound), range.upperBound)
    }
}
