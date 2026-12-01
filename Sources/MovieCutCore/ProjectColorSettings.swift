import Foundation

// 色管理のプロジェクト全体設定(第7波 項目3bの仮コード。統括作成・Claude 精査待ち)。
// - 棚卸し: 入力色空間はクリップ単位(`Clip.inputColorSpace`)だけで、プロジェクト全体の
//   既定が無かった。作業空間は Rec.709 固定(HDR 出力は別項目で広げる)。
// - 考え方: プロジェクトに「クリップに指定が無いときの既定の入力色空間」を持たせる。
//   描画・書き出しでは `effectiveInputColorSpace` を使う(クリップ指定→プロジェクト既定→Rec.709)。
// - 文字まわりには触らない。

/// 色管理のプロジェクト全体設定。既定(既定の入力なし・作業空間 Rec.709)は書かない。
public struct ProjectColorSettings: Codable, Equatable, Sendable {
    /// クリップに inputColorSpace が無いときの既定の入力色空間。未設定は Rec.709。
    public var defaultInput: InputColorSpace? = nil
    /// 作業空間。今は Rec.709 固定。HDR 出力の項目で広げる。Rec.709 は書かない。
    public var workingSpace: String = "rec709"
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["defaultInput", "workingSpace"]

    public init() {}
    public init(defaultInput: InputColorSpace? = nil, workingSpace: String = "rec709") {
        self.defaultInput = defaultInput
        self.workingSpace = workingSpace
    }

    /// 既定どおりか(書くものが無いか)。
    public var isDefault: Bool { defaultInput == nil && workingSpace == "rec709" && extra.isEmpty }

    /// クリップの実効の入力色空間(クリップ指定→プロジェクト既定→Rec.709)。
    public static func effectiveInputColorSpace(for clip: Clip, settings: ProjectColorSettings) -> InputColorSpace {
        clip.inputColorSpace ?? settings.defaultInput ?? .rec709
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        defaultInput = l.value("defaultInput")
        workingSpace = l.string("workingSpace") ?? workingSpace
        extra = l.extra()
        if defaultInput == nil, let raw: JSONValue = l.value("defaultInput") { extra["defaultInput"] = raw }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra {
            if k == "defaultInput" && defaultInput != nil { continue }
            try c.encode(v, forKey: AnyKey(k))
        }
        try c.encodeIfPresent(defaultInput, forKey: AnyKey("defaultInput"))
        if workingSpace != "rec709" { try c.encode(workingSpace, forKey: AnyKey("workingSpace")) }
    }
}
