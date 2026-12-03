import Foundation

/// スクリプトからの編集操作(第6波で追加): JSON の命令列をプロジェクトへ適用する。
///
/// CLI(`moviecut-cli edit`)や AppleScript から、開いていないプロジェクトに
/// 対して分割・移動・トリム・削除・素材追加を行えるようにする共通の受け口。
/// 実際の編集は既存の ClipEditing に委譲し、ここは
/// 「命令の解釈と、失敗を理由つきで返す」だけを担う。
///
/// 命令(JSON の配列):
///   {"op":"split","clipId":"…","at":12.5}
///   {"op":"delete","clipId":"…"}
///   {"op":"move","clipId":"…","delta":2.0}            // delta 秒だけ後ろへ(負で前へ)
///   {"op":"trimLeft","clipId":"…","delta":0.5}        // 頭を delta 秒 後ろへ(短くなる)
///   {"op":"trimRight","clipId":"…","delta":-0.5}      // 尻を delta 秒 後ろへ
///   {"op":"addMedia","path":"/…/a.mp4","duration":5,"at":10}  // duration は必須(素材の長さ)
///   {"op":"insert","path":"/…/a.mp4","duration":30,"track":1,"at":10,"sourceIn":2,"length":5}
///   {"op":"overwrite", …insert と同じ…}                      // 第5波の InsertEditing。length 省略は素材の終わりまで
///
/// 素材の長さ(duration)は呼び出し側の申告をそのまま使う(ファイルを開いて測らない。
/// CLI はメディアを読まずに編集できることを優先)。ファイルが無いパスは拒否する。
///
/// 途中の命令が失敗したら、そこで止めて理由を投げる。`applyAll` は新しい値を返す純粋関数なので、
/// 失敗したときは途中まで適用した結果も返らない(全部か無しか)。CLI も成功したときだけ保存する。
/// ただし `apply` を1件ずつ呼ぶ側(AppleScript など)は、成功した分だけ進む。
public enum ScriptEditing {
    public struct Command: Codable, Equatable, Sendable {
        public var op: String
        public var clipId: String?
        public var at: Double?
        public var delta: Double?
        public var track: Int?
        public var path: String?
        public var duration: Double?
        /// insert / overwrite: 素材のどこから使うか(秒)と、使う長さ(秒。nil は素材の終わりまで)。
        public var sourceIn: Double?
        public var length: Double?

        public init(op: String, clipId: String? = nil, at: Double? = nil, delta: Double? = nil,
                    track: Int? = nil, path: String? = nil, duration: Double? = nil,
                    sourceIn: Double? = nil, length: Double? = nil) {
            self.op = op; self.clipId = clipId; self.at = at; self.delta = delta
            self.track = track; self.path = path; self.duration = duration
            self.sourceIn = sourceIn; self.length = length
        }
    }

    public enum Failure: Error, CustomStringConvertible {
        case unknownOp(String)
        case missingField(op: String, field: String)
        case clipNotFound(String)
        case rejected(op: String)
        case fileNotFound(String)

        public var description: String {
            switch self {
            case .unknownOp(let op): return "知らない操作です: \(op)"
            case .missingField(let op, let field): return "\(op) には \(field) が必要です"
            case .clipNotFound(let id): return "クリップが見つかりません: \(id)"
            case .rejected(let op): return "\(op) を適用できませんでした(範囲外・ロック中など)"
            case .fileNotFound(let path): return "素材のファイルがありません: \(path)"
            }
        }
    }

    /// JSON データ(命令の配列)を読む。
    public static func decodeCommands(from data: Data) throws -> [Command] {
        try JSONDecoder().decode([Command].self, from: data)
    }

    /// 命令列を順に適用する。失敗したら、その命令で止めて理由を投げる。
    public static func applyAll(_ commands: [Command], to project: Project) throws -> Project {
        var p = project
        for c in commands { p = try apply(c, to: p) }
        return p
    }

    public static func apply(_ command: Command, to project: Project) throws -> Project {
        func needClipId() throws -> String {
            guard let id = command.clipId else { throw Failure.missingField(op: command.op, field: "clipId") }
            guard ClipEditing.locate(id, in: project) != nil else { throw Failure.clipNotFound(id) }
            return id
        }
        switch command.op {
        case "split":
            let id = try needClipId()
            guard let at = command.at else { throw Failure.missingField(op: "split", field: "at") }
            guard let r = ClipEditing.split(in: project, clipId: id, at: at) else { throw Failure.rejected(op: "split") }
            return r.project
        case "delete":
            let id = try needClipId()
            guard let p = ClipEditing.delete(in: project, clipId: id) else { throw Failure.rejected(op: "delete") }
            return p
        case "move":
            let id = try needClipId()
            guard let delta = command.delta else { throw Failure.missingField(op: "move", field: "delta") }
            return ClipEditing.move(in: project, clipId: id, deltaT: delta, targetTrackIndex: command.track,
                                    playhead: 0, pps: 100, snapEnabled: false).project
        case "trimLeft":
            let id = try needClipId()
            guard let delta = command.delta else { throw Failure.missingField(op: "trimLeft", field: "delta") }
            return ClipEditing.trimLeft(in: project, clipId: id, deltaT: delta, playhead: 0, pps: 100, snapEnabled: false).project
        case "trimRight":
            let id = try needClipId()
            guard let delta = command.delta else { throw Failure.missingField(op: "trimRight", field: "delta") }
            return ClipEditing.trimRight(in: project, clipId: id, deltaT: delta, playhead: 0, pps: 100, snapEnabled: false).project
        case "addMedia":
            guard let path = command.path else { throw Failure.missingField(op: "addMedia", field: "path") }
            guard let duration = command.duration, duration > 0 else { throw Failure.missingField(op: "addMedia", field: "duration") }
            guard ClipEditing.isSupportedMedia(path: path) else { throw Failure.rejected(op: "addMedia") }
            guard FileManager.default.fileExists(atPath: path) else { throw Failure.fileNotFound(path) }
            var p = project
            let kind = ClipEditing.kindOf(path: path)
            let ids = ClipEditing.place(media: [(path: path, kind: kind, duration: duration)],
                                        at: command.at ?? 0, preferredTrack: command.track, in: &p)
            guard !ids.isEmpty else { throw Failure.rejected(op: "addMedia") }
            return p
        case "insert", "overwrite":
            let op = command.op
            guard let path = command.path else { throw Failure.missingField(op: op, field: "path") }
            guard let duration = command.duration, duration > 0 else { throw Failure.missingField(op: op, field: "duration") }
            guard let track = command.track else { throw Failure.missingField(op: op, field: "track") }
            guard let at = command.at else { throw Failure.missingField(op: op, field: "at") }
            guard ClipEditing.isSupportedMedia(path: path) else { throw Failure.rejected(op: op) }
            guard FileManager.default.fileExists(atPath: path) else { throw Failure.fileNotFound(path) }
            guard let clip = InsertEditing.makeSourceClip(path: path, kind: ClipEditing.kindOf(path: path), sourceDuration: duration,
                                                          sourceIn: command.sourceIn ?? 0, duration: command.length) else { throw Failure.rejected(op: op) }
            let r = op == "insert" ? InsertEditing.insert(in: project, clip: clip, trackIndex: track, at: at)
                                   : InsertEditing.overwrite(in: project, clip: clip, trackIndex: track, at: at)
            guard let p = r else { throw Failure.rejected(op: op) }
            return p
        default:
            throw Failure.unknownOp(command.op)
        }
    }

    /// ファイルに対する一括編集(CLI の `edit` と AppleScript の「edit project」の共通部分)。
    /// `projectPath` を読み、`commandsJSON`(命令の配列)を全部適用できたときだけ `outputPath`
    /// (省略時は元のファイル)へ保存する。戻り値は適用した命令の数。
    @discardableResult
    public static func editFile(projectPath: String, commandsJSON: Data, outputPath: String? = nil) throws -> Int {
        let p = try Project.load(from: URL(fileURLWithPath: projectPath))
        let commands = try decodeCommands(from: commandsJSON)
        let out = try applyAll(commands, to: p)
        try out.save(to: URL(fileURLWithPath: outputPath ?? projectPath))
        return commands.count
    }
}
