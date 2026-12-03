import Foundation

// AI 連携の土台。クラウドの鍵はアプリに保存しない。
// 使えるのは「接続先として選んだ CLI(Claude Code / Codex、仕様08)」と
// 「ユーザーが指定したローカルのコマンド(claude -p / codex exec など)」だけ。
// 認証は各 CLI 自身が持ち、アプリはパスとタイムアウトしか保存しない。
// どの呼び出しも、ユーザーが操作したときだけ行う(自動送信なし)。

/// 1 回の問い合わせ(プロンプト → 返事の文字)。
public protocol AIProvider: Sendable {
    func complete(_ prompt: String) async throws -> String
}

/// AI 連携のエラー。`errorDescription` は画面に出す日本語。
public enum AIError: Error, LocalizedError, Equatable {
    case notConfigured
    case emptyCommand
    case commandNotFound(String)
    case launchFailed(String)
    case timedOut(Int)
    case cancelled
    case nonZeroExit(Int32, String)
    case outputTooLarge(Int)
    case emptyResponse
    case unparsable(String)
    case cliNotInstalled(AICommandTool)
    case cliNotLoggedIn(AICommandTool, String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "AI が設定されていません。設定で、AI を呼ぶコマンド(例: claude -p)を指定してください。"
        case .emptyCommand: return "AI を呼ぶコマンドが空です。"
        case .commandNotFound(let c): return "コマンドが見つかりません: \(c)"
        case .launchFailed(let m): return "コマンドを起動できませんでした: \(m)"
        case .timedOut(let s): return "AI の返事が \(s) 秒以内に来ませんでした。時間を延ばすか、短い内容でやり直してください。"
        case .cancelled: return "キャンセルしました。"
        case .nonZeroExit(let code, let err):
            let tail = err.trimmingCharacters(in: .whitespacesAndNewlines)
            return "コマンドがエラーで終わりました(終了コード \(code))。" + (tail.isEmpty ? "" : "\n" + tail)
        case .outputTooLarge(let n): return "AI の返事が大きすぎます(\(n) バイトを超えました)。途中で止めました。"
        case .emptyResponse: return "AI の返事が空でした。"
        case .unparsable(let what): return "AI の返事から\(what)を読み取れませんでした。もう一度試すか、プロンプトを見直してください。"
        case .cliNotInstalled(let tool): return "\(tool.displayName) が見つかりません。インストールするか、設定でパスを指定してください。"
        case .cliNotLoggedIn(let tool, let detail):
            let tail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(tool.displayName) にログインしていないようです。\(tool.loginHint)" + (tail.isEmpty ? "" : "\n" + tail)
        }
    }
}

// MARK: - 設定(UserDefaults。鍵は持たない)

/// 接続先として選べる CLI(仕様08)。認証は各 CLI 自身が持ち、アプリは
/// パスとタイムアウトだけを持つ(キー・ログイン情報は保存しない)。
public enum AICommandTool: String, CaseIterable, Sendable {
    case claudeCode, codex

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        }
    }
    /// 探す実行ファイル名。
    public var executableName: String {
        switch self {
        case .claudeCode: return "claude"
        case .codex: return "codex"
        }
    }
    /// 起動の引数。プロンプトは標準入力で渡し、書き終えたら閉じる(共通の実行部品)。
    /// Codex の --skip-git-repo-check は、アプリの作業フォルダが git リポジトリで
    /// ないため必須。--sandbox read-only は、テキスト生成だけが目的なので
    /// CLI にファイルを書き換えさせないため。
    public var arguments: [String] {
        switch self {
        case .claudeCode: return ["-p"]
        case .codex: return ["exec", "--skip-git-repo-check", "--sandbox", "read-only", "-"]
        }
    }
    /// 未ログインのときに画面に出す案内。
    public var loginHint: String {
        switch self {
        case .claudeCode: return "ターミナルで `claude` を一度実行して、ログインしてください。"
        case .codex: return "ターミナルで `codex` を一度実行して、ログインしてください。"
        }
    }
    /// 手動指定のパスがあればそれを、無ければ自動検出。実行できなければ nil。
    public func resolvedPath(override: String) -> String? {
        let o = override.trimmingCharacters(in: .whitespaces)
        if !o.isEmpty {
            let p = (o as NSString).expandingTildeInPath
            return FileManager.default.isExecutableFile(atPath: p) ? p : nil
        }
        return AICommandLine.resolve(executableName)
    }
}

public enum AIProviderKind: String, CaseIterable, Sendable {
    case none, claudeCode, codex, command
    public var title: String {
        switch self {
        case .none: return "使わない"
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .command: return "ローカルのコマンド"
        }
    }
    /// CLI の種類(CLI でなければ nil)。
    public var tool: AICommandTool? {
        switch self {
        case .claudeCode: return .claudeCode
        case .codex: return .codex
        default: return nil
        }
    }
}

public struct AISettings: Equatable, Sendable {
    public var kind: AIProviderKind = .none
    /// 例: `claude -p` / `codex exec -`。プロンプトは標準入力で渡す。
    public var command: String = ""
    /// Claude Code のパス手動指定(空なら自動検出。仕様08 §3)。
    public var claudeCodePath: String = ""
    /// Codex のパス手動指定(空なら自動検出。仕様08 §3)。
    public var codexPath: String = ""
    public var timeoutSeconds: Int = 120

    public static let timeoutRange = 5...900
    static let kindKey = "ai.kind", commandKey = "ai.command", timeoutKey = "ai.timeout"
    static let claudeCodePathKey = "ai.claudeCodePath", codexPathKey = "ai.codexPath"

    public init() {}

    public static func load(from d: UserDefaults = DataLocations.current.defaults) -> AISettings {
        var s = AISettings()
        s.kind = d.string(forKey: kindKey).flatMap(AIProviderKind.init(rawValue:)) ?? .none
        s.command = d.string(forKey: commandKey) ?? ""
        s.claudeCodePath = d.string(forKey: claudeCodePathKey) ?? ""
        s.codexPath = d.string(forKey: codexPathKey) ?? ""
        let t = d.integer(forKey: timeoutKey)
        s.timeoutSeconds = t == 0 ? 120 : min(max(t, timeoutRange.lowerBound), timeoutRange.upperBound)
        return s
    }

    public func save(to d: UserDefaults = DataLocations.current.defaults) {
        d.set(kind.rawValue, forKey: Self.kindKey)
        d.set(command, forKey: Self.commandKey)
        d.set(claudeCodePath, forKey: Self.claudeCodePathKey)
        d.set(codexPath, forKey: Self.codexPathKey)
        d.set(timeoutSeconds, forKey: Self.timeoutKey)
    }

    /// CLI の種類に対応するパス手動指定。
    public func pathOverride(for tool: AICommandTool) -> String {
        switch tool {
        case .claudeCode: return claudeCodePath
        case .codex: return codexPath
        }
    }

    /// 設定からプロバイダを作る。未設定・不正なら日本語のエラー。
    public func makeProvider() throws -> AIProvider {
        try makeProvider(timeout: nil)
    }

    /// タイムアウトを差し替えて作る(接続テスト用)。
    public func makeProvider(timeout: TimeInterval?) throws -> AIProvider {
        let t = timeout ?? TimeInterval(timeoutSeconds)
        switch kind {
        case .none: throw AIError.notConfigured
        case .command: return try CommandAIProvider(commandLine: command, timeout: t)
        case .claudeCode: return try CLIAIProvider(tool: .claudeCode, pathOverride: claudeCodePath, timeout: t)
        case .codex: return try CLIAIProvider(tool: .codex, pathOverride: codexPath, timeout: t)
        }
    }

    /// 接続テスト(仕様08 §5)。固定文を送り、返事の先頭を返す。
    /// タイムアウトは設定値と 60 秒の小さい方。
    public func testConnection() async throws -> String {
        let provider = try makeProvider(timeout: TimeInterval(min(timeoutSeconds, 60)))
        let reply = try await provider.complete("接続テストです。「OK」とだけ答えてください。")
        return String(reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
    }

    /// 送信先の説明(送信前のプレビューに出す)。
    public var destinationDescription: String {
        switch kind {
        case .none: return "(未設定)"
        case .command: return "コマンド: \(command)"
        case .claudeCode, .codex:
            let tool = kind.tool!
            if let p = tool.resolvedPath(override: pathOverride(for: tool)) {
                return "\(tool.displayName): \(p)"
            }
            return "\(tool.displayName): 見つかりません"
        }
    }
}

// MARK: - コマンドの分割(シェルは通さない)

public enum AICommandLine {
    /// 空白で分け、'...' と "..." と \ のエスケープを解釈する(シェル展開・パイプ・リダイレクトはしない)。
    public static func split(_ s: String) -> [String] {
        var out: [String] = [], cur = "", has = false
        var quote: Swift.Character? = nil
        var esc = false
        for ch in s {
            if esc { cur.append(ch); esc = false; has = true; continue }
            if ch == "\\" && quote != "'" { esc = true; continue }
            if let q = quote {
                if ch == q { quote = nil } else { cur.append(ch) }
                continue
            }
            if ch == "'" || ch == "\"" { quote = ch; has = true; continue }
            if ch.isWhitespace {
                if has { out.append(cur); cur = ""; has = false }
                continue
            }
            cur.append(ch); has = true
        }
        if has { out.append(cur) }
        return out
    }

    /// 実行ファイルを探す。"/" を含むならそのまま、無ければ PATH と、GUI アプリでは入っていない定番の場所から。
    public static func resolve(_ exe: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let fm = FileManager.default
        if exe.contains("/") {
            let p = (exe as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: p) ? p : nil
        }
        let home = NSHomeDirectory()
        let dirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", home + "/.local/bin", home + "/.claude/local", home + "/.npm-global/bin"]
        for d in dirs {
            let p = d + "/" + exe
            if fm.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }
}

// MARK: - コマンド版

/// ユーザーが指定したコマンドを起動し、プロンプトを標準入力に渡して、標準出力を返す。
/// 時間切れ・キャンセル・出力サイズの上限つき。シェルは通さない。
public struct CommandAIProvider: AIProvider {
    public static let defaultMaxOutputBytes = 1_000_000
    public let executable: String
    public let arguments: [String]
    public let timeout: TimeInterval
    public let maxOutputBytes: Int

    /// 解決済みの実行ファイルと引数から作る(CLI 種別用)。
    public init(executable: String, arguments: [String], timeout: TimeInterval = 120, maxOutputBytes: Int = CommandAIProvider.defaultMaxOutputBytes) {
        self.executable = executable
        self.arguments = arguments
        self.timeout = timeout
        self.maxOutputBytes = maxOutputBytes
    }

    public init(commandLine: String, timeout: TimeInterval = 120, maxOutputBytes: Int = CommandAIProvider.defaultMaxOutputBytes) throws {
        let parts = AICommandLine.split(commandLine)
        guard let first = parts.first else { throw AIError.emptyCommand }
        guard let path = AICommandLine.resolve(first) else { throw AIError.commandNotFound(first) }
        self.executable = path
        self.arguments = Array(parts.dropFirst())
        self.timeout = timeout
        self.maxOutputBytes = maxOutputBytes
    }

    public func complete(_ prompt: String) async throws -> String {
        let run = ProcessRun(executable: executable, arguments: arguments, input: Data(prompt.utf8), timeout: timeout, maxOutputBytes: maxOutputBytes)
        return try await withTaskCancellationHandler {
            try await run.start()
        } onCancel: {
            run.cancel()
        }
    }
}

// MARK: - CLI 種別(Claude Code / Codex)

/// 名前のある CLI を接続先にする(仕様08)。検出と、CLI らしいエラーへの
/// 読み替え(未ログイン・ERROR 行の抽出)だけを担当し、実行は CommandAIProvider。
public struct CLIAIProvider: AIProvider {
    public let tool: AICommandTool
    public let executable: String
    private let inner: CommandAIProvider

    public init(tool: AICommandTool, pathOverride: String = "", timeout: TimeInterval = 120, maxOutputBytes: Int = CommandAIProvider.defaultMaxOutputBytes) throws {
        guard let path = tool.resolvedPath(override: pathOverride) else { throw AIError.cliNotInstalled(tool) }
        self.tool = tool
        self.executable = path
        self.inner = CommandAIProvider(executable: path, arguments: tool.arguments, timeout: timeout, maxOutputBytes: maxOutputBytes)
    }

    public func complete(_ prompt: String) async throws -> String {
        do { return try await inner.complete(prompt) }
        catch let e as AIError {
            if case .nonZeroExit(let code, let err) = e { throw Self.mapExit(tool: tool, code: code, stderr: err) }
            throw e
        }
    }

    /// CLI の標準エラーを画面向けに読み替える(純粋関数・テスト対象)。
    public static func mapExit(tool: AICommandTool, code: Int32, stderr: String) -> AIError {
        // ログイン判定は末尾だけを見る(先頭にはプロンプトの写し等が入り、誤判定の元になる)
        if looksLikeLoginError(String(stderr.suffix(1500))) { return .cliNotLoggedIn(tool, String(stderr.suffix(500))) }
        if let line = lastErrorLine(stderr) { return .nonZeroExit(code, line) }
        return .nonZeroExit(code, stderr)
    }

    /// 未ログインらしい文面か(大文字小文字は見ない)。
    public static func looksLikeLoginError(_ stderr: String) -> Bool {
        let s = stderr.lowercased()
        return ["not logged in", "login required", "please log in", "please login", "/login", "unauthorized", "authentication", "authenticate", "invalid api key", "oauth token", "ログイン", "認証"]
            .contains { s.contains($0) }
    }

    /// `ERROR: ...` の最後の行(あれば)。CLI の長い前置きから要点だけ拾う。
    public static func lastErrorLine(_ stderr: String) -> String? {
        var found: String? = nil
        for raw in stderr.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("ERROR") || line.contains(" ERROR: ") || line.contains(" ERROR ") { found = line }
        }
        return found
    }
}

/// 1 回のプロセス実行。terminate は何度呼んでもよい。
final class ProcessRun: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var out = Data(), err = Data()   // err は先頭 2000 バイトまで
    private var errTail = Data()             // 末尾 2000 バイト(常時更新。エラー行は末尾に出る)
    private var errTotal = 0
    private var outcome: AIError?          // 先に決まった理由(時間切れ・キャンセル・大きすぎ)
    private var finished = false
    private let input: Data, timeout: TimeInterval, cap: Int
    private var restTail = Data()

    init(executable: String, arguments: [String], input: Data, timeout: TimeInterval, maxOutputBytes: Int, environment: [String: String] = [:]) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        for (k, v) in environment { env[k] = v }
        let extra = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin"
        env["PATH"] = (env["PATH"].map { $0 + ":" } ?? "") + extra
        process.environment = env
        self.input = input; self.timeout = timeout; self.cap = maxOutputBytes
    }

    private func setOutcome(_ e: AIError) {
        lock.lock()
        let first = outcome == nil && !finished
        if first { outcome = e }
        lock.unlock()
        if first { terminateForcefully() }
    }

    /// SIGTERM で止まらないコマンドのために、2秒後に SIGKILL へ格上げする。
    private func terminateForcefully() {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.process.isRunning, self.process.processIdentifier == pid else { return }
            kill(pid, SIGKILL)
        }
    }

    /// 終了後の残り読み。子孫プロセスが出力を握っていると EOF が来ないため、待ちに上限を付ける。
    private func readRestCapped(_ handle: FileHandle) -> Data {
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { [weak self] in
            let d = (try? handle.readToEnd()) ?? Data()
            if let self { self.lock.lock(); self.restTail = d; self.lock.unlock() }
            sem.signal()
        }
        guard sem.wait(timeout: .now() + 0.5) == .success else { return Data() }
        return lock.withLock { restTail }
    }

    func cancel() { setOutcome(.cancelled) }

    func start() async throws -> String {
        signal(SIGPIPE, SIG_IGN)
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin; process.standardOutput = stdout; process.standardError = stderr
        stdout.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self else { return }
            if d.isEmpty { h.readabilityHandler = nil; return }
            self.lock.lock(); self.out.append(d); let n = self.out.count; self.lock.unlock()
            if n > self.cap { self.setOutcome(.outputTooLarge(self.cap)) }
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self else { return }
            if d.isEmpty { h.readabilityHandler = nil; return }
            self.lock.lock()
            self.errTotal += d.count
            if self.err.count < 2000 { self.err.append(d.prefix(2000 - self.err.count)) }
            self.errTail.append(d)
            if self.errTail.count > 2000 { self.errTail.removeFirst(self.errTail.count - 2000) }
            self.lock.unlock()
        }
        let status: Int32 = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int32, Error>) in
            process.terminationHandler = { p in cont.resume(returning: p.terminationStatus) }
            lock.lock()
            let pre = outcome            // 起動前にキャンセル済み
            lock.unlock()
            if let pre { cont.resume(throwing: pre); return }
            do { try process.run() } catch {
                process.terminationHandler = nil
                cont.resume(throwing: AIError.launchFailed(error.localizedDescription))
                return
            }
            // 起動の前後でキャンセル・時間切れが入っていたら、起動したプロセスを止める
            lock.lock(); let postOutcome = outcome; lock.unlock()
            if postOutcome != nil { terminateForcefully() }
            let data = input
            DispatchQueue.global().async {
                try? stdin.fileHandleForWriting.write(contentsOf: data)
                try? stdin.fileHandleForWriting.close()
            }
            let t = timeout
            DispatchQueue.global().asyncAfter(deadline: .now() + t) { [weak self] in
                self?.setOutcome(.timedOut(Int(t.rounded())))
            }
        }
        stdout.fileHandleForReading.readabilityHandler = nil
        stderr.fileHandleForReading.readabilityHandler = nil
        // 残りを読む(上限まで)
        let rest = readRestCapped(stdout.fileHandleForReading)
        let (why, o, e) = lock.withLock { () -> (AIError?, Data, Data) in
            finished = true
            if out.count <= cap { out.append(rest.prefix(max(0, cap + 1 - out.count))) }
            // stderr は先頭+末尾(合計 4000 バイトまで)。全体が収まる場合は重なりを除いてつなぐ
            let combined: Data = errTotal <= 4000
                ? err + errTail.dropFirst(max(0, err.count + errTail.count - errTotal))
                : err + Data("\n…(中略)…\n".utf8) + errTail
            return (outcome, out, combined)
        }
        if let why { throw why }
        if o.count > cap { throw AIError.outputTooLarge(cap) }
        guard status == 0 else { throw AIError.nonZeroExit(status, String(decoding: e, as: UTF8.self)) }
        let text = String(decoding: o, as: UTF8.self)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw AIError.emptyResponse }
        return text
    }
}

// MARK: - テスト用

/// 決まった返事を返す(または遅らせる・失敗させる)偽のプロバイダ。
public final class FakeAIProvider: AIProvider, @unchecked Sendable {
    public enum Behavior: Sendable { case reply(String), fail(AIError), delay(seconds: Double, reply: String) }
    private let lock = NSLock()
    private var _prompts: [String] = []
    public let behavior: Behavior
    public init(_ b: Behavior) { behavior = b }
    public var prompts: [String] { lock.lock(); defer { lock.unlock() }; return _prompts }

    public func complete(_ prompt: String) async throws -> String {
        lock.withLock { _prompts.append(prompt) }
        switch behavior {
        case .reply(let s): return s
        case .fail(let e): throw e
        case .delay(let s, let r):
            do { try await Task.sleep(nanoseconds: UInt64((s.isFinite ? max(0, min(s, 3600)) : 0) * 1_000_000_000)) } catch { throw AIError.cancelled }
            return r
        }
    }
}
