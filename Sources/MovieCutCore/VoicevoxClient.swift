import Foundation

public struct VoicevoxStyle: Equatable, Sendable { public var id: Int; public var name: String }
public struct VoicevoxSpeaker: Equatable, Sendable { public var name: String; public var styles: [VoicevoxStyle] }

public enum VoiceError: LocalizedError {
    case http(String, Int)
    case badResponse(String)
    case message(String)
    public var errorDescription: String? {
        switch self {
        case .http(let what, let code): return "VOICEVOX の \(what) が失敗しました(HTTP \(code))。VOICEVOX が起動しているか確認してください。"
        case .badResponse(let what): return "VOICEVOX の応答を読めませんでした(\(what))。"
        case .message(let m): return m
        }
    }
}

/// VOICEVOX エンジンの HTTP クライアント(main.js の voicevox-speakers / voicevox-synth と同じ)。
public struct VoicevoxClient {
    public var baseURL: String
    public var cache: VoiceCache
    public var session: URLSession
    /// 送ってよい先の方針(アプリの設定から。プロジェクトファイルでは変えられない)。
    public var policy: VoiceEndpointPolicy

    public init(baseURL: String = "http://127.0.0.1:50021", cache: VoiceCache = .standard, session: URLSession = .shared, policy: VoiceEndpointPolicy = .current) {
        self.policy = policy
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.cache = cache
        self.session = session
    }

    /// encodeURIComponent 相当(英数と - . _ ~ 以外は %XX)。
    static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? s
    }

    /// 送信先の検査(ローカル以外は、設定で許可したホストだけ)。
    public func validatedBaseURL() throws -> URL { try policy.validate(baseURL) }

    func url(_ path: String) throws -> URL {
        try policy.validate(baseURL)
        guard let u = URL(string: baseURL + path) else { throw VoiceError.message("VOICEVOX の URL が正しくありません: \(baseURL)") }
        return u
    }

    func send(_ req: URLRequest, _ what: String) async throws -> Data {
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw VoiceError.http(what, code) }
        return data
    }

    /// GET /speakers
    public func speakers() async throws -> [VoicevoxSpeaker] {
        let data = try await send(URLRequest(url: try url("/speakers")), "speakers")
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw VoiceError.badResponse("speakers") }
        return arr.map { s in
            let styles = (s["styles"] as? [[String: Any]] ?? []).compactMap { st -> VoicevoxStyle? in
                guard let id = (st["id"] as? NSNumber)?.intValue else { return nil }
                return VoicevoxStyle(id: id, name: st["name"] as? String ?? "")
            }
            return VoicevoxSpeaker(name: s["name"] as? String ?? "", styles: styles)
        }
    }

    /// 間のパラメータの既定値。エンジン既定(0.1 / 0.1 / 1.0)のままだと文間が空きすぎるため、量産で実績のある値を使う。
    public static let defaultPrePhonemeLength = 0.03
    public static let defaultPostPhonemeLength = 0.03
    public static let defaultPauseLengthScale = 0.65

    /// POST /audio_query → accent_phrases を型にして返す(アクセント編集の初期値用。キャッシュには触れない)。
    public func accentPhrases(text: String, speaker: Int) async throws -> [VoicevoxAccentPhrase] {
        var qreq = URLRequest(url: try url("/audio_query?text=\(Self.encode(text))&speaker=\(speaker)"))
        qreq.httpMethod = "POST"
        let qdata = try await send(qreq, "audio_query")
        guard let query = try JSONSerialization.jsonObject(with: qdata) as? [String: Any],
              let phrases = VoicevoxAccent.phrases(fromQuery: query) else { throw VoiceError.badResponse("audio_query") }
        return phrases
    }

    /// POST /mora_pitch → 核位置どおりに音高を計算し直したアクセント句(第6波)。
    /// /synthesis は渡したモーラの音高をそのまま使うので、核位置(accent)を変えただけでは音が変わらない
    /// (実エンジン 0.25.2 で確認)。核を変えたら、これで音高を作り直す。
    public func moraPitch(accentPhrases: [VoicevoxAccentPhrase], speaker: Int) async throws -> [VoicevoxAccentPhrase] {
        var req = URLRequest(url: try url("/mora_pitch?speaker=\(speaker)"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: VoicevoxAccent.jsonObject(from: accentPhrases))
        let data = try await send(req, "mora_pitch")
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let phrases = VoicevoxAccent.phrases(fromJSONObject: raw) else { throw VoiceError.badResponse("mora_pitch") }
        return phrases
    }

    /// POST /audio_query → パラメータ設定 → POST /synthesis → キャッシュへ書く。
    /// 間(pre / post / pause)は未指定なら上の既定値を使う(エンジン既定には任せない)。
    public func synthesize(text: String, speaker: Int, speed: Double? = nil, pitch: Double? = nil, intonation: Double? = nil, volume: Double? = nil, prePhonemeLength: Double? = nil, postPhonemeLength: Double? = nil, pauseLengthScale: Double? = nil, accentPhrases: [VoicevoxAccentPhrase]? = nil) async throws -> URL {
        let pre = prePhonemeLength ?? Self.defaultPrePhonemeLength
        let post = postPhonemeLength ?? Self.defaultPostPhonemeLength
        let pause = pauseLengthScale ?? Self.defaultPauseLengthScale
        var keyParts: [JSONValue] = [.string("vv"), .string(baseURL), .string(text), .number(Double(speaker)), .opt(speed), .opt(pitch), .opt(intonation), .opt(volume), .number(pre), .number(post), .number(pause)]
        // アクセント句を差し替えるときだけ、その内容(安定 JSON)をキーへ足す。nil なら従来と同一のキー。
        if let accentPhrases { keyParts.append(.string(VoicevoxAccent.stableJSON(accentPhrases))) }
        let key = VoiceCache.key(keyParts)
        if let hit = cache.hit(forKey: key) { return hit }
        let out = try cache.url(forKey: key)

        var qreq = URLRequest(url: try url("/audio_query?text=\(Self.encode(text))&speaker=\(speaker)"))
        qreq.httpMethod = "POST"
        let qdata = try await send(qreq, "audio_query")
        guard var query = try JSONSerialization.jsonObject(with: qdata) as? [String: Any] else { throw VoiceError.badResponse("audio_query") }
        query["speedScale"] = speed ?? 1
        query["pitchScale"] = pitch ?? 0
        query["intonationScale"] = intonation ?? 1
        query["volumeScale"] = volume ?? 1
        query["prePhonemeLength"] = pre
        query["postPhonemeLength"] = post
        query["pauseLengthScale"] = pause
        if let accentPhrases { query["accent_phrases"] = try VoicevoxAccent.jsonObject(from: accentPhrases) }

        var sreq = URLRequest(url: try url("/synthesis?speaker=\(speaker)"))
        sreq.httpMethod = "POST"
        sreq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        sreq.httpBody = try JSONSerialization.data(withJSONObject: query)
        let wav = try await send(sreq, "synthesis")
        let tmp = out.appendingPathExtension("part-\(UUID().uuidString)")
        try wav.write(to: tmp)
        try VoiceCache.replaceItem(at: out, with: tmp)
        return out
    }

    /// 読み取り専用: 同じ設定で /audio_query を 1 回だけ叩き、モーラの発音タイミングを返す(合成・キャッシュには触らない)。
    /// 設定の既定値は `synthesize` と同じ。
    public func moraTimeline(text: String, speaker: Int, speed: Double? = nil, pitch: Double? = nil, intonation: Double? = nil, pre: Double? = nil, post: Double? = nil, pause: Double? = nil, accentPhrases: [VoicevoxAccentPhrase]? = nil) async throws -> [TimedViseme] {
        var qreq = URLRequest(url: try url("/audio_query?text=\(Self.encode(text))&speaker=\(speaker)"))
        qreq.httpMethod = "POST"
        let qdata = try await send(qreq, "audio_query")
        guard var query = try JSONSerialization.jsonObject(with: qdata) as? [String: Any] else { throw VoiceError.badResponse("audio_query") }
        query["speedScale"] = speed ?? 1
        query["pitchScale"] = pitch ?? 0
        query["intonationScale"] = intonation ?? 1
        query["prePhonemeLength"] = pre ?? Self.defaultPrePhonemeLength
        query["postPhonemeLength"] = post ?? Self.defaultPostPhonemeLength
        query["pauseLengthScale"] = pause ?? Self.defaultPauseLengthScale
        // アクセントの手修正があるときは、合成と同じく差し替えてから数える(タイミングが音声とずれないように)
        if let accentPhrases { query["accent_phrases"] = try VoicevoxAccent.jsonObject(from: accentPhrases) }
        return VoicevoxMora.parse(query)
    }
}

/// VOICEVOX.app 同梱のエンジンを画面なしで起動する(startVoicevox 相当)。自分で起動したものだけ shutdown で止める。
public final class VoicevoxEngine {
    public static let defaultBinary = "/Applications/VOICEVOX.app/Contents/Resources/vv-engine/run"
    public let binaryPath: String
    private var process: Process?
    private let lock = NSLock()

    public init(binaryPath: String = VoicevoxEngine.defaultBinary) { self.binaryPath = binaryPath }

    /// 自分で起動したエンジンがあるか。
    public var startedByUs: Bool { lock.withLock { process?.isRunning == true } }

    /// 性能コア数(取れなければ論理コア数の 6 割、最低 2)。
    public static func cpuThreads() -> Int {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/sysctl")
        p.arguments = ["-n", "hw.perflevel0.logicalcpu"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil {
            p.waitUntilExit()
            let s = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let n = Int(s), n > 0 { return n }
        }
        return max(2, Int((Double(ProcessInfo.processInfo.activeProcessorCount) * 0.6).rounded()))
    }

    /// GET /version が通るか(短いタイムアウト)。
    public static func isAlive(baseURL: String, timeout: TimeInterval = 0.8, policy: VoiceEndpointPolicy = .current) async -> Bool {
        guard (try? policy.validate(baseURL)) != nil else { return false }
        guard let u = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/version") else { return false }
        var req = URLRequest(url: u)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            return (resp as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
        } catch { return false }
    }

    /// 動いていなければ(localhost のときだけ)起動して、最大 30 秒待つ。バイナリが無ければ何もせず false。
    public func ensureRunning(baseURL: String) async -> Bool {
        if await Self.isAlive(baseURL: baseURL) { return true }
        guard let comps = URLComponents(string: baseURL), let host = comps.host,
              VoiceEndpointPolicy.isLocalHost(host) else { return false }
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else { return false }
        let port = comps.port ?? 50021
        // 確認→起動→登録をロックの中で一息にやる。並列呼び出しが両方とも「未起動」と判定して
        // 二重に起動し、片方のプロセスが管理外になる(止められなくなる)のを防ぐ。
        let launchFailed: Bool = lock.withLock {
            if process?.isRunning == true { return false }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: binaryPath)
            p.arguments = ["--host", "127.0.0.1", "--port", String(port), "--cpu_num_threads", String(Self.cpuThreads())]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            do { try p.run() } catch { return true }
            process = p
            return false
        }
        if launchFailed { return false }
        for _ in 0..<60 {
            if await Self.isAlive(baseURL: baseURL) { return true }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }

    /// 自分で起動したエンジンだけ止める。
    public func shutdown() {
        let p: Process? = lock.withLock { let x = process; process = nil; return x }
        guard let p, p.isRunning else { return }
        p.terminate()
        // SIGTERM を無視されても終了処理が止まらないよう、2 秒だけ待って、まだ動いていれば SIGKILL
        let deadline = Date().addingTimeInterval(2)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        p.waitUntilExit()
    }
}
