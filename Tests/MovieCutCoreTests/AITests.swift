import XCTest
@testable import MovieCutCore

final class AITests: XCTestCase {
    // MARK: 台本
    let names = ["キャラ1", "キャラ3"]

    func testScriptParseToleratesFencesAndProse() throws {
        let r = """
        もちろんです!台本です。
        ```
        キャラ1: こんにちは
        キャラ3：やあ、元気か?
        - キャラ1: 「元気だよ」
        **キャラ3**: そうか
        ナレーター: 知らない人
        ```
        以上です。
        """
        XCTAssertEqual(try AIScriptPrompt.parse(r, characterNames: names), ["キャラ1: こんにちは", "キャラ3: やあ、元気か?", "キャラ1: 元気だよ", "キャラ3: そうか"])
    }
    func testScriptParseWithoutFences() throws {
        XCTAssertEqual(try AIScriptPrompt.parse("前置き\n1. キャラ1: はい\n説明: これは無視", characterNames: names), ["キャラ1: はい"])
    }
    func testScriptGarbageThrows() {
        XCTAssertThrowsError(try AIScriptPrompt.parse("すみません、できません。", characterNames: names)) {
            guard case AIError.unparsable = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try AIScriptPrompt.parse("", characterNames: names))
    }
    func testScriptParsedLinesAreImportableByExistingParser() throws {
        let p = Project.new()
        for l in try AIScriptPrompt.parse("キャラ1: やあ", characterNames: p.characters.map(\.name)) {
            let (who, text) = try XCTUnwrap(ScriptTimeline.parse(line: l, characters: p.characters, selectedCharId: nil))
            XCTAssertEqual(who.name, "キャラ1"); XCTAssertEqual(text, "やあ")
        }
    }
    func testScriptPromptContainsThemeAndNames() {
        let s = AIScriptPrompt.build(.init(theme: "猫の飼い方", characterNames: names, lineCount: 10))
        XCTAssertTrue(s.contains("猫の飼い方")); XCTAssertTrue(s.contains("キャラ1、キャラ3")); XCTAssertTrue(s.contains("10 行"))
        XCTAssertTrue(AIScriptPrompt.build(.init(theme: "x", characterNames: names, lineCount: 9999)).contains("60 行"))
    }

    // MARK: チャプター
    func testChapterParse() throws {
        let r = "```\n0:00 イントロ\n[1:05] - 本題\n2:30 まとめ\n99:00 長さ超え\n```"
        let c = try AIChapterPrompt.parse(r, duration: 200)
        XCTAssertEqual(c.map(\.time), [0, 65, 150])
        XCTAssertEqual(c.map(\.title), ["イントロ", "本題", "まとめ"])
        let made = Chapters.make(from: AIChapterPrompt.markers(from: c))
        XCTAssertEqual(made.text, "0:00 イントロ\n1:05 本題\n2:30 まとめ")
        XCTAssertTrue(made.warnings.isEmpty)
    }
    func testChapterParseSortsDedupesAndHours() throws {
        let c = try AIChapterPrompt.parse("1:00:05 後\n0:30 A\n0:30 重複\n1. 0:00 先頭", duration: 4000)
        XCTAssertEqual(c.map(\.time), [0, 30, 3605])
        XCTAssertEqual(c[1].title, "A")
    }
    func testChapterGarbageThrows() {
        XCTAssertThrowsError(try AIChapterPrompt.parse("チャプターは作れません", duration: 100))
    }
    func testChapterPromptTruncatesLongInput() {
        let cues = (0..<3000).map { SubtitleCue(start: Double($0), end: Double($0) + 1, text: "あいうえおかきくけこ") }
        let r = AIChapterPrompt.build(cues: cues, duration: 3000)
        XCTAssertTrue(r.truncated)
        XCTAssertLessThan(r.prompt.count, AIChapterPrompt.maxInputCharacters + 1000)
        XCTAssertFalse(AIChapterPrompt.build(cues: Array(cues.prefix(3)), duration: 10).truncated)
    }

    // MARK: 言い換え
    func testRewriteParse() throws {
        XCTAssertEqual(try AIRewritePrompt.parse("「こんにちは」"), "こんにちは")
        XCTAssertEqual(try AIRewritePrompt.parse("直したセリフ: やあ"), "やあ")
        XCTAssertEqual(try AIRewritePrompt.parse("```\nどうも\n```"), "どうも")
        XCTAssertEqual(try AIRewritePrompt.parse("\n\n- はい。\n二行目"), "はい。")
        XCTAssertThrowsError(try AIRewritePrompt.parse("  \n```\n```"))
        XCTAssertEqual(try AIRewritePrompt.parse(String(repeating: "あ", count: 1000)).count, AIRewritePrompt.maxLength)
    }
    func testRewritePromptHasOriginal() {
        let s = AIRewritePrompt.build(text: "元の文", characterName: "キャラ1", mode: .shorten)
        XCTAssertTrue(s.contains("元の文")); XCTAssertTrue(s.contains("短く")); XCTAssertTrue(s.contains("キャラ1"))
    }

    // MARK: 偽プロバイダ
    func testFakeProviderEndToEnd() async throws {
        let f = FakeAIProvider(.reply("キャラ1: はい\nキャラ3: いいえ"))
        let out = try await f.complete("p")
        XCTAssertEqual(try AIScriptPrompt.parse(out, characterNames: names).count, 2)
        XCTAssertEqual(f.prompts, ["p"])
    }
    func testFakeProviderCancel() async {
        let f = FakeAIProvider(.delay(seconds: 5, reply: "x"))
        let t = Task { try await f.complete("p") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        t.cancel()
        do { _ = try await t.value; XCTFail() } catch { XCTAssertEqual(error as? AIError, .cancelled) }
    }
    func testJapaneseErrorMessages() {
        let all: [AIError] = [.notConfigured, .emptyCommand, .commandNotFound("x"), .launchFailed("y"), .timedOut(3), .cancelled, .nonZeroExit(2, "boom"), .outputTooLarge(10), .emptyResponse, .unparsable("台本")]
        for e in all { XCTAssertTrue(e.localizedDescription.unicodeScalars.contains { $0.value > 0x3000 }, "\(e)") }
    }

    // MARK: コマンド版(実プロセス。無害なスクリプトだけ)
    func script(_ body: String) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ai-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("fake ai.sh")   // 空白入りのパスも試す
        try ("#!/bin/sh\n" + body).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return url.path
    }
    func quoted(_ p: String) -> String { "'" + p + "'" }

    func testCommandSuccessReadsStdin() async throws {
        let path = try script("read -r first\nprintf 'キャラ1: 受け取った(%s)\\n' \"$first\"\n")
        let p = try CommandAIProvider(commandLine: quoted(path) + " --flag", timeout: 10)
        let out = try await p.complete("テーマ\n二行目")
        XCTAssertEqual(out, "キャラ1: 受け取った(テーマ)\n")
    }
    func testCommandGarbageOutputStillReturnsButParserRejects() async throws {
        let path = try script("echo 'すみません、お手伝いできません'\n")
        let out = try await CommandAIProvider(commandLine: quoted(path), timeout: 10).complete("x")
        XCTAssertThrowsError(try AIScriptPrompt.parse(out, characterNames: names))
    }
    func testCommandTimeout() async throws {
        let path = try script("sleep 30\n")
        let p = try CommandAIProvider(commandLine: quoted(path), timeout: 0.5)
        let t0 = Date()
        do { _ = try await p.complete("x"); XCTFail() } catch { XCTAssertEqual(error as? AIError, .timedOut(1)) }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 10)
    }
    func testCommandCancel() async throws {
        let path = try script("sleep 30\n")
        let p = try CommandAIProvider(commandLine: quoted(path), timeout: 60)
        let t = Task { try await p.complete("x") }
        try await Task.sleep(nanoseconds: 300_000_000)
        let t0 = Date()
        t.cancel()
        do { _ = try await t.value; XCTFail() } catch { XCTAssertEqual(error as? AIError, .cancelled) }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 5)
    }
    func testCommandHugeOutputIsCapped() async throws {
        let path = try script("yes 'あいうえおかきくけこ'\n")
        let p = try CommandAIProvider(commandLine: quoted(path), timeout: 20, maxOutputBytes: 10_000)
        let t0 = Date()
        do { _ = try await p.complete("x"); XCTFail() } catch { XCTAssertEqual(error as? AIError, .outputTooLarge(10_000)) }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 10)
    }
    func testCommandNonZeroExitShowsStderr() async throws {
        let path = try script("echo 'ログインが必要です' >&2\nexit 3\n")
        do { _ = try await CommandAIProvider(commandLine: quoted(path), timeout: 10).complete("x"); XCTFail() } catch {
            XCTAssertEqual(error as? AIError, .nonZeroExit(3, "ログインが必要です\n"))
            XCTAssertTrue(error.localizedDescription.contains("ログインが必要です"))
        }
    }
    func testCommandEmptyOutput() async throws {
        let path = try script("exit 0\n")
        do { _ = try await CommandAIProvider(commandLine: quoted(path), timeout: 10).complete("x"); XCTFail() } catch { XCTAssertEqual(error as? AIError, .emptyResponse) }
    }
    func testCommandMissingAndEmpty() {
        XCTAssertThrowsError(try CommandAIProvider(commandLine: "/nonexistent/zzz -p")) { XCTAssertEqual($0 as? AIError, .commandNotFound("/nonexistent/zzz")) }
        XCTAssertThrowsError(try CommandAIProvider(commandLine: "   ")) { XCTAssertEqual($0 as? AIError, .emptyCommand) }
        XCTAssertThrowsError(try CommandAIProvider(commandLine: "definitely-not-a-command-xyz")) { XCTAssertEqual($0 as? AIError, .commandNotFound("definitely-not-a-command-xyz")) }
    }
    func testCommandLineSplit() {
        XCTAssertEqual(AICommandLine.split("claude -p"), ["claude", "-p"])
        XCTAssertEqual(AICommandLine.split(#"a "b c" 'd e' f\ g ''"#), ["a", "b c", "d e", "f g", ""])
        XCTAssertEqual(AICommandLine.split("  "), [])
        // シェルの記号は解釈しない(そのまま引数)
        XCTAssertEqual(AICommandLine.split("echo hi; rm -rf x | cat"), ["echo", "hi;", "rm", "-rf", "x", "|", "cat"])
    }

    // MARK: 設定
    func testSettingsRoundTripAndProvider() throws {
        let d = UserDefaults(suiteName: "ai-test-\(UUID().uuidString)")!
        XCTAssertEqual(AISettings.load(from: d).kind, .none)
        XCTAssertThrowsError(try AISettings.load(from: d).makeProvider()) { XCTAssertEqual($0 as? AIError, .notConfigured) }
        var s = AISettings(); s.kind = .command; s.command = "/bin/cat"; s.timeoutSeconds = 30
        s.save(to: d)
        XCTAssertEqual(AISettings.load(from: d), s)
        XCTAssertTrue(try s.makeProvider() is CommandAIProvider)
        s.timeoutSeconds = 99999; s.save(to: d)
        XCTAssertEqual(AISettings.load(from: d).timeoutSeconds, 900)
        XCTAssertTrue(s.destinationDescription.contains("/bin/cat"))
    }

    // MARK: CLI 種別(仕様08)
    func testToolResolutionAndArguments() {
        XCTAssertEqual(AICommandTool.claudeCode.arguments, ["-p"])
        XCTAssertEqual(AICommandTool.codex.arguments, ["exec", "--skip-git-repo-check", "--sandbox", "read-only", "-"])
        XCTAssertNil(AICommandTool.claudeCode.resolvedPath(override: "/nonexistent/claude"))
        XCTAssertEqual(AICommandTool.claudeCode.resolvedPath(override: "/bin/cat"), "/bin/cat")
        XCTAssertEqual(AIProviderKind.claudeCode.tool, .claudeCode)
        XCTAssertNil(AIProviderKind.command.tool)
    }

    func testCLIProviderEchoAndArgs() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let argsFile = dir.appendingPathComponent("args.txt").path
        let path = try script("printf '%s' \"$*\" > '\(argsFile)'\ncat\n")
        // 標準入力をそのまま返す偽 CLI(cat は EOF で終わる = 標準入力が閉じられる確認も兼ねる)
        let claude = try CLIAIProvider(tool: .claudeCode, pathOverride: path, timeout: 10)
        let out1 = try await claude.complete("こんにちは")
        XCTAssertEqual(out1, "こんにちは")
        XCTAssertEqual(try String(contentsOfFile: argsFile, encoding: .utf8), "-p")
        let codex = try CLIAIProvider(tool: .codex, pathOverride: path, timeout: 10)
        let out2 = try await codex.complete("abc")
        XCTAssertEqual(out2, "abc")
        XCTAssertEqual(try String(contentsOfFile: argsFile, encoding: .utf8), "exec --skip-git-repo-check --sandbox read-only -")
    }

    func testCLINotInstalled() {
        XCTAssertThrowsError(try CLIAIProvider(tool: .codex, pathOverride: "/nonexistent/codex")) {
            XCTAssertEqual($0 as? AIError, .cliNotInstalled(.codex))
        }
        var s = AISettings(); s.kind = .claudeCode; s.claudeCodePath = "/nonexistent/claude"
        XCTAssertThrowsError(try s.makeProvider()) { XCTAssertEqual($0 as? AIError, .cliNotInstalled(.claudeCode)) }
        XCTAssertTrue(AIError.cliNotInstalled(.claudeCode).localizedDescription.contains("見つかりません"))
    }

    func testCLILoginErrorMapping() async throws {
        let path = try script("echo 'Not logged in. Please log in.' >&2\nexit 3\n")
        let p = try CLIAIProvider(tool: .claudeCode, pathOverride: path, timeout: 10)
        do { _ = try await p.complete("x"); XCTFail() } catch {
            guard case AIError.cliNotLoggedIn(.claudeCode, _) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(error.localizedDescription.contains("ログインしていないようです"))
        }
    }

    func testCommandStderrKeepsTail() async throws {
        // 4000 バイト超の前置きの後に来る ERROR 行が、切り捨てで消えないこと(精査 B2)
        let path = try script("i=0; while [ $i -lt 500 ]; do printf 'aaaaaaaaaa'; i=$((i+1)); done >&2\necho >&2\necho 'ERROR: tail-marker' >&2\nexit 1\n")
        let p = try CommandAIProvider(commandLine: quoted(path))
        do { _ = try await p.complete("x"); XCTFail("失敗するはず") } catch let e as AIError {
            guard case .nonZeroExit(_, let err) = e else { return XCTFail("nonZeroExit のはず: \(e)") }
            XCTAssertTrue(err.contains("ERROR: tail-marker"), "末尾の ERROR 行が残るはず")
            XCTAssertTrue(err.contains("中略"), "長い stderr は先頭+末尾になるはず")
        } catch { XCTFail("AIError のはず: \(error)") }
    }

    func testCLILoginCheckIgnoresPromptEcho() async throws {
        // プロンプトの写し(先頭)に「ログイン」があっても、末尾の本物のエラーで判定すること(精査 B2)
        let path = try script("echo 'ログイン画面のセリフを考えて' >&2\ni=0; while [ $i -lt 500 ]; do printf 'aaaaaaaaaa'; i=$((i+1)); done >&2\necho >&2\necho 'ERROR: The model is not supported' >&2\nexit 1\n")
        let p = try CLIAIProvider(tool: .codex, pathOverride: path, timeout: 10)
        do { _ = try await p.complete("x"); XCTFail("失敗するはず") } catch let e as AIError {
            if case .cliNotLoggedIn = e { XCTFail("プロンプトの写しでログイン未済と誤判定した") }
            XCTAssertTrue(e.localizedDescription.contains("ERROR: The model is not supported"), "末尾の ERROR 行が出るはず: \(e.localizedDescription)")
        } catch { XCTFail("AIError のはず: \(error)") }
    }

    func testCLIErrorLineExtraction() {
        let err = "banner\nERROR: The 'x' model is not supported.\nERROR: The 'x' model is not supported.\n"
        XCTAssertEqual(CLIAIProvider.lastErrorLine(err), "ERROR: The 'x' model is not supported.")
        XCTAssertNil(CLIAIProvider.lastErrorLine("just a warning\n"))
        XCTAssertEqual(CLIAIProvider.mapExit(tool: .codex, code: 1, stderr: err),
                       .nonZeroExit(1, "ERROR: The 'x' model is not supported."))
        XCTAssertFalse(CLIAIProvider.looksLikeLoginError("some other failure"))
    }

    func testCLISettingsRoundTrip() throws {
        let d = UserDefaults(suiteName: "ai-cli-test-\(UUID().uuidString)")!
        var s = AISettings(); s.kind = .codex; s.codexPath = "/opt/homebrew/bin/codex"; s.claudeCodePath = "/x/claude"
        s.save(to: d)
        XCTAssertEqual(AISettings.load(from: d), s)
        XCTAssertEqual(AISettings.load(from: d).pathOverride(for: .codex), "/opt/homebrew/bin/codex")
    }

    func testConnectionWithCat() async throws {
        var s = AISettings(); s.kind = .command; s.command = "/bin/cat"; s.timeoutSeconds = 10
        let reply = try await s.testConnection()
        XCTAssertTrue(reply.contains("OK"))
    }

    /// 実物の Claude Code との疎通(環境変数 MOVIECUT_TEST_REAL_CLI があるときだけ)。
    func testRealClaudeCodeCLI() async throws {
        guard ProcessInfo.processInfo.environment["MOVIECUT_TEST_REAL_CLI"] != nil else { return }
        var s = AISettings(); s.kind = .claudeCode; s.timeoutSeconds = 120
        let reply = try await s.makeProvider().complete("接続テストです。「OK」とだけ答えてください。")
        XCTAssertFalse(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    // MARK: project-info
    func testProjectInfoJSON() async throws {
        var p = Project.new()
        let dir = FileManager.default.temporaryDirectory
        try await ScriptTimeline.add(lines: ["キャラ1: こんにちは"], to: &p, voice: ToneVoiceProvider(), directory: dir)
        p.markers = [Marker(time: 1, name: "章")]
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try ProjectInfo.json(p).utf8)) as? [String: Any])
        XCTAssertEqual(obj["size"] as? String, "1920x1080")
        XCTAssertEqual(obj["clipCount"] as? Int, 1)
        XCTAssertEqual(obj["script"] as? [String], ["キャラ1: こんにちは"])
        XCTAssertEqual((obj["characters"] as? [[String: Any]])?.count, 3)
        XCTAssertEqual((obj["markers"] as? [[String: Any]])?.first?["name"] as? String, "章")
        let clip = try XCTUnwrap((obj["clips"] as? [[String: Any]])?.first)
        XCTAssertEqual(clip["character"] as? String, "キャラ1"); XCTAssertEqual(clip["type"] as? String, "voice")
    }
}


// MARK: - バグ確認 第2部 C14: 台本の音声生成はロック・非表示トラックへ置かない

final class ScriptTimelineTrackChoiceTests: XCTestCase {
    func testVoicesAreNotPlacedOnLockedTracks() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("script-track-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var ch = Character(); ch.id = "ch1"; ch.name = "キャラ1"
        var locked = Track(name: "ロック済み"); locked.locked = true
        var normal = Track(name: "通常")
        var p = Project(); p.characters = [ch]; p.tracks = [locked, normal]
        let added = try await ScriptTimeline.add(lines: ["キャラ1: こんにちは"], to: &p, voice: ToneVoiceProvider(), directory: dir)
        XCTAssertEqual(added.count, 1)
        XCTAssertTrue(p.tracks[0].clips.isEmpty, "ロック済みトラックには置かない")
    }
}
