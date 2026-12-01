import Foundation
import Compression

// MARK: - Premiere Pro プロジェクト(.prproj)読み込み
//
// ## 形式の根拠(推測で書いていない。2026-11-19 に公開資料と実構造の調査で確認)
// - .prproj は gzip 圧縮された UTF-8 XML が実体(マジック 1F 8B)。圧縮されていない
//   素の XML のこともある(先頭が `<?xml`)。ルートは `<PremiereData Version="3">`。
//   根拠: 米国国立公文書館の形式登録 NF00818、Adobe コミュニティでの Adobe 側回答、
//   実ファイル調査に基づく prproj-parser の形式ノート(docs/prproj-format)。
// - 中身は「入れ子の木」ではなく、`<PremiereData>` 直下に平らに並んだオブジェクトの
//   グラフ。各オブジェクトは `ObjectID`(整数)か `ObjectUID`(UUID)を持ち、他の要素からは
//   `ObjectRef` / `ObjectURef` 属性で参照される。ObjectID は直下の要素の間でのみ一意で、
//   深く入れ子になった UI 設定内の同名 ID と衝突しうるため、索引は直下の要素だけから作る。
// - 時刻はすべて tick 単位で、254,016,000,000 tick = 1 秒(全レート共通の定数)。
//   シーケンスのフレームレートは VideoTrackGroup の `<FrameRate>`(1 コマあたりの tick 数)。
// - 参照の連鎖(タイムラインの 1 クリップから素材ファイルまで):
//   Sequence →(TrackGroups の Index 0=映像 / 1=音声 / 2=データ)→ VideoTrackGroup /
//   AudioTrackGroup →(Tracks)→ VideoClipTrack / AudioClipTrack →(ClipItems/TrackItems)→
//   VideoClipTrackItem / AudioClipTrackItem(ClipTrackItem/TrackItem の Start・End が配置)→
//   SubClip(表示名と Clip・MasterClip への参照)→ VideoClip / AudioClip(Clip の InPoint・
//   OutPoint・PlaybackSpeed が素材内の使用範囲と速度)→ VideoMediaSource / AudioMediaSource
//   →(MediaSource/Media)→ Media(FilePath が実パス、Start が素材の開始タイムコード tick)。
//   素材内の相対位置は InPoint − Media の Start で求める(カメラ素材は開始タイムコードが
//   1 時間等になり、InPoint がそのままでは巨大な値になるため)。
// - 基本変換はクリップの ComponentOwner → VideoComponentChain の中の
//   VideoFilterComponent(MatchName `AE.ADBE Motion` / `AE.ADBE Opacity`)の静止値から取る。
//   Motion のパラメータは ParameterID 1=Position(シーケンス画面に対する割合の点、
//   `x:y` 形式)/ 2=Scale(パーセント)/ 3=Scale Width / 4=Uniform Scale / 5=Rotation(度)/
//   6=Anchor Point(素材画面に対する割合)。Opacity は ParameterID 1=Opacity(パーセント)。
//   音量は MatchName が `Internal Volume` で始まるコンポーネントの Level
//   (線形値で 1.0 = +15dB。0dB は約 0.17783)。
//   パラメータの静止値は `<StartKeyframe>` の「時刻,値,...」の値部分、キーフレーム列は
//   `<Keyframes>` に文字列で入る(本実装ではキーフレームは運ばず静止値だけを使い、
//   あったことはレポートに残す)。
//
// ## 対応範囲(詳細は docs/Prproj読み込み.md)
// - 読み込む: 最初のシーケンス(クリップのあるもの優先)のカット・配置・素材参照・
//   基本変換(位置/スケール/回転/不透明度)・音量・一定速度と逆再生・シーケンスマーカー・
//   トラックのロック/ミュート/非表示・クリップの無効化・調整レイヤー。
// - 対応できない要素(他のシーケンス、トランジション、Motion/Opacity/Volume 以外の
//   エフェクト、ネストしたシーケンス、キーフレーム、速度ランプ、字幕トラック、
//   生成素材など)は、FcpXmlImporter と同じ作法で理由つきの変換レポートに必ず残す。
// - 実 Premiere Pro のファイルでの検証は未実施(自作フィクスチャと公開資料の実例構造で
//   検証)。バージョン差の注意は docs/Prproj読み込み.md に明記した。

/// Premiere Pro プロジェクト(.prproj)を MovieCut の `Project` へ変換するインポーター。
public enum PrprojImporter {

    /// 1 秒あたりの tick 数(Premiere の全時刻の単位)。
    public static let ticksPerSecond: Double = 254_016_000_000

    /// 読み込みで取りこぼした要素。
    public struct Unsupported: Equatable {
        public var element: String
        public var label: String
        public var reason: String
        public init(element: String, label: String, reason: String) {
            self.element = element; self.label = label; self.reason = reason
        }
    }

    /// 読み込みレポート(FcpXmlImporter.Report と同じ形)。
    public struct Report: Equatable {
        public var convertedCounts: [String: Int] = [:]
        public var unsupported: [Unsupported] = []
        public var notes: [String] = []
        public init() {}
        public var convertedCount: Int { convertedCounts.values.reduce(0, +) }
        public var hasLoss: Bool { !unsupported.isEmpty }
        public var summaryLines: [String] {
            var lines = [String(format: L10n.t("読み込み: %d 件"), convertedCount)]
            for u in unsupported { lines.append(String(format: L10n.t("読み込めませんでした [%@] %@: %@"), u.element, u.label, L10n.t(u.reason))) }
            for n in notes { lines.append(String(format: L10n.t("注記: %@"), L10n.t(n))) }
            return lines
        }
    }

    /// 読み込み結果。
    public struct Output {
        public var project: Project
        public var report: Report
        public init(project: Project, report: Report) { self.project = project; self.report = report }
    }

    public enum ImportError: Error, LocalizedError {
        case emptyFile
        case gzipFailed(String)
        case malformedXML(String)
        case notPrproj
        case noSequence

        public var errorDescription: String? {
            switch self {
            case .emptyFile: return "ファイルが空です"
            case .gzipFailed(let detail): return "gzip の展開に失敗しました: \(detail)"
            case .malformedXML(let detail): return "XML として読めませんでした: \(detail)"
            case .notPrproj: return "Premiere Pro プロジェクト(.prproj)ではありません(PremiereData 要素がありません)"
            case .noSequence: return "シーケンスが見つかりませんでした"
            }
        }
    }

    // MARK: 入口

    /// tick の差(あふれる細工入力でも落ちない。はみ出しは端に寄せ、範囲は出口の sanitizeLoaded が収める)
    static func tickDiff(_ a: Int64, _ b: Int64) -> Int64 {
        let r = a.subtractingReportingOverflow(b)
        return r.overflow ? (a >= 0 ? Int64.max : Int64.min) : r.partialValue
    }

    /// .prproj のデータ(gzip 圧縮または素の XML)をプロジェクトへ変換する。
    public static func parse(data: Data) throws -> Output {
        guard !data.isEmpty else { throw ImportError.emptyFile }
        let xmlData: Data
        if data.count >= 2, data[0] == 0x1f, data[1] == 0x8b {
            xmlData = try gunzip(data)
        } else {
            xmlData = data
        }
        let builder = FcpXmlImporter.XmlTreeBuilder()
        let parser = XMLParser(data: xmlData)
        parser.delegate = builder
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), let root = builder.root else {
            throw ImportError.malformedXML(parser.parserError?.localizedDescription ?? "解析に失敗しました")
        }
        guard root.name == "PremiereData" else { throw ImportError.notPrproj }
        var converter = Converter(root: root)
        return try converter.convert()
    }

    /// ファイルから読み込む。
    public static func read(from url: URL) throws -> Output {
        let data = try InputLimits.readFile(url, limit: InputLimits.maxPrprojBytes, what: "Premiere プロジェクト")
        return try parse(data: data)
    }

    // MARK: gzip 展開

    /// 展開後の上限(256MiB)。gzip 爆弾でメモリを使い切らないための上限。
    static let maxXMLBytes = 256 << 20

    /// gzip(RFC 1952)を展開する。ヘッダを解析して生の DEFLATE 部分を取り出し、
    /// Compression の COMPRESSION_ZLIB(生 DEFLATE、RFC 1951)で展開する。
    /// 末尾の CRC32 と ISIZE を自前で照合し、壊れたデータを黙って通さない。
    static func gunzip(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b else {
            throw ImportError.gzipFailed("gzip のマジックがありません")
        }
        guard bytes[2] == 0x08 else { throw ImportError.gzipFailed("deflate 以外の圧縮方式です") }
        var idx = 10
        let flg = bytes[3]
        if flg & 0x04 != 0 { // FEXTRA
            guard idx + 2 <= bytes.count else { throw ImportError.gzipFailed("ヘッダが途中で切れています") }
            let xlen = Int(bytes[idx]) | (Int(bytes[idx + 1]) << 8)
            idx += 2 + xlen
        }
        if flg & 0x08 != 0 { // FNAME
            while idx < bytes.count, bytes[idx] != 0 { idx += 1 }
            idx += 1
        }
        if flg & 0x10 != 0 { // FCOMMENT
            while idx < bytes.count, bytes[idx] != 0 { idx += 1 }
            idx += 1
        }
        if flg & 0x02 != 0 { idx += 2 } // FHCRC
        guard idx < bytes.count - 8 else { throw ImportError.gzipFailed("本体がありません") }

        let n = bytes.count
        let storedCRC = UInt32(bytes[n - 8]) | (UInt32(bytes[n - 7]) << 8) | (UInt32(bytes[n - 6]) << 16) | (UInt32(bytes[n - 5]) << 24)
        let isize = Int(bytes[n - 4]) | (Int(bytes[n - 3]) << 8) | (Int(bytes[n - 2]) << 16) | (Int(bytes[n - 1]) << 24)
        guard isize > 0, isize <= maxXMLBytes else {
            throw ImportError.gzipFailed("展開後のサイズ(\(isize) バイト)が想定外です")
        }
        let payload = Data(bytes[idx..<(n - 8)])
        var dst = Data(count: isize)
        let written = dst.withUnsafeMutableBytes { dp in
            payload.withUnsafeBytes { sp in
                compression_decode_buffer(dp.baseAddress!.assumingMemoryBound(to: UInt8.self), isize,
                                          sp.baseAddress!.assumingMemoryBound(to: UInt8.self), payload.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == isize else {
            throw ImportError.gzipFailed("deflate の展開に失敗しました(壊れている可能性があります)")
        }
        guard crc32(dst) == storedCRC else {
            throw ImportError.gzipFailed("CRC32 が一致しません(壊れている可能性があります)")
        }
        return dst
    }

    /// CRC32(IEEE、gzip の末尾の照合用)。
    static func crc32(_ data: Data) -> UInt32 {
        var table: [UInt32] = []
        table.reserveCapacity(256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
            table.append(c)
        }
        var crc: UInt32 = 0xFFFF_FFFF
        for b in data { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }

    // MARK: 変換の本体

    private struct Converter {
        typealias Node = FcpXmlImporter.XmlNode

        var root: Node
        var report = Report()
        /// PremiereData 直下の要素だけの索引(ObjectID / ObjectUID)。
        var byID: [String: Node] = [:]
        var byUID: [String: Node] = [:]
        var notedWindowsPath = false
        /// クリップマーカーをタイムライン時刻へ直したもの(convertSequence で project.markers へ合流)。
        var clipMarkers: [Marker] = []
        /// 入れ子変換中のシーケンス UID(循環検出用)。
        var sequenceStack: [String] = []
        /// 入れ子(複合クリップ)として取り込んだシーケンスの UID。
        var nestedSequenceUIDs: Set<String> = []

        init(root: Node) {
            self.root = root
            for child in root.children {
                if let id = child.attributes["ObjectID"], byID[id] == nil { byID[id] = child }
                if let uid = child.attributes["ObjectUID"], byUID[uid] == nil { byUID[uid] = child }
            }
        }

        // MARK: 小さな道具

        /// 参照要素(ObjectRef / ObjectURef を持つ空要素)を実体へ解決する。参照でなければ自分自身。
        func deref(_ node: Node?) -> Node? {
            guard let node else { return nil }
            if let ref = node.attributes["ObjectRef"] { return byID[ref] }
            if let ref = node.attributes["ObjectURef"] { return byUID[ref] }
            return node
        }

        /// 子要素を参照解決して返す。
        func ref(_ node: Node?, _ name: String) -> Node? { deref(node?.first(name)) }

        /// 子要素のテキスト。
        func text(_ node: Node?, _ name: String) -> String? { node?.str(name) }

        /// 子要素の tick 値(整数)。
        func ticks(_ node: Node?, _ name: String) -> Int64? {
            guard let s = node?.str(name) else { return nil }
            if let v = Int64(s) { return v }
            return Double(s).flatMap { d in
                (d.isFinite && abs(d) < 9.223372036854776e18) ? Int64(d) : nil
            }
        }

        /// Index 属性順に並べたリスト要素の子(参照解決済み)。
        func listEntries(_ container: Node?) -> [Node] {
            guard let container else { return [] }
            let sorted = container.children.sorted {
                (Int($0.attributes["Index"] ?? "") ?? Int.max) < (Int($1.attributes["Index"] ?? "") ?? Int.max)
            }
            return sorted.compactMap { deref($0) }
        }

        func seconds(_ ticks: Int64) -> Double { Double(ticks) / PrprojImporter.ticksPerSecond }

        // MARK: 全体

        mutating func convert() throws -> Output {
            if let v = root.attributes["Version"], v != "3" {
                report.notes.append("PremiereData のバージョンが \(v) でした(想定は 3)。読める範囲で読み込みます")
            }
            // プロジェクト要素(形式バージョンの手がかり)。
            if let proj = root.children.first(where: { $0.name == "Project" && $0.attributes["ObjectID"] != nil }),
               let v = proj.attributes["Version"] {
                report.notes.append("Premiere のプロジェクト形式バージョン \(v) のファイルです")
            }
            let sequences = root.children.filter { $0.name == "Sequence" }
            guard !sequences.isEmpty else { throw ImportError.noSequence }

            // 主シーケンス: クリップのある最初のもの。無ければ最初のもの。
            var primaryIndex = 0
            for (i, seq) in sequences.enumerated() where sequenceClipCount(seq) > 0 {
                primaryIndex = i
                break
            }
            let project = convertSequence(sequences[primaryIndex])
            // 入れ子として複合クリップに取り込んだシーケンスは「読み込んでいない」に数えない。
            for (i, seq) in sequences.enumerated() where i != primaryIndex {
                if let uid = seq.attributes["ObjectUID"], nestedSequenceUIDs.contains(uid) { continue }
                report.unsupported.append(Unsupported(
                    element: "Sequence", label: seq.str("Name") ?? "シーケンス \(i + 1)",
                    reason: "MovieCut のプロジェクトは 1 本のタイムラインのため、主シーケンス以外は読み込んでいません"))
            }
            var p = project
            try p.sanitizeLoaded()
            p.fps = FrameRate.clamp(p.fps)
            return Output(project: p, report: report)
        }

        /// シーケンスのクリップ総数(主シーケンス選び用。大まかに数える)。
        func sequenceClipCount(_ seq: Node) -> Int {
            var count = 0
            for group in trackGroups(seq) {
                for track in trackNodes(of: group.node) {
                    count += listEntries(track.first("ClipTrack")?.first("ClipItems")?.first("TrackItems")).count
                }
            }
            return count
        }

        /// Sequence の TrackGroups を (種別, グループ要素) で返す。種別はグループ要素の名前で判定する。
        func trackGroups(_ seq: Node) -> [(kind: String, node: Node)] {
            guard let groups = seq.first("TrackGroups") else { return [] }
            var out: [(String, Node)] = []
            for entry in groups.all("TrackGroup") {
                guard let group = deref(entry.first("Second")) else { continue }
                out.append((group.name, group))
            }
            return out
        }

        /// トラックグループ内のトラック要素列(Index 順)。
        func trackNodes(of group: Node) -> [Node] {
            listEntries(group.first("TrackGroup")?.first("Tracks"))
        }

        // MARK: シーケンス

        mutating func convertSequence(_ seq: Node) -> Project {
            let groups = trackGroups(seq)
            let videoGroup = groups.first { $0.kind == "VideoTrackGroup" }?.node
            let audioGroup = groups.first { $0.kind == "AudioTrackGroup" }?.node
            let dataGroup = groups.first { $0.kind == "DataTrackGroup" }?.node

            var project = Project()
            // フレームレート(VideoTrackGroup の FrameRate = 1 コマの tick 数)。
            if let tpf = ticks(videoGroup?.first("TrackGroup"), "FrameRate"), tpf > 0 {
                project.fps = FrameRate.canonical(PrprojImporter.ticksPerSecond / Double(tpf))
            } else {
                project.fps = 30
                report.notes.append("シーケンスのフレームレートが分からないため 30fps として読み込みました")
            }
            // 画面サイズ(VideoTrackGroup の FrameRect = 左,上,右,下)。
            if let rectText = text(videoGroup, "FrameRect") {
                let parts = rectText.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                if parts.count == 4, parts[2] > parts[0], parts[3] > parts[1] {
                    // 差が Int の範囲を超える細工入力でも落ちないように(上限は出口の sanitizeLoaded が収める)
                    let w = parts[2].subtractingReportingOverflow(parts[0])
                    let h = parts[3].subtractingReportingOverflow(parts[1])
                    project.width = w.overflow ? Int.max : w.partialValue
                    project.height = h.overflow ? Int.max : h.partialValue
                } else {
                    report.notes.append("シーケンスの画面サイズが読めないため 1920×1080 として読み込みました")
                    project.width = 1920; project.height = 1080
                }
            } else {
                report.notes.append("シーケンスの画面サイズが分からないため 1920×1080 として読み込みました")
                project.width = 1920; project.height = 1080
            }
            // シーケンスの開始タイムコード(ゼロ点)は MovieCut のタイムラインに無い概念。
            if let zero = ticks(seq.first("Node")?.first("Properties"), "MZ.ZeroPoint"), zero > 0 {
                report.notes.append("シーケンスの開始タイムコードは取り込めないため、タイムラインは 0 秒から始まります")
            }

            sequenceStack.append(seq.attributes["ObjectUID"] ?? "")
            var pool: [String] = []
            let (builtTracks, captionCount) = convertTracks(of: seq, pool: &pool, depth: 0)
            sequenceStack.removeLast()
            if captionCount > 0 {
                report.unsupported.append(Unsupported(
                    element: "CaptionDataClipTrack", label: "字幕トラック",
                    reason: "字幕(キャプション)トラックは読み込んでいません(\(captionCount) 件)"))
            }
            var tracks = builtTracks
            if tracks.isEmpty {
                report.notes.append("トラックがありませんでした")
                tracks = Track.defaultLayers()
            }
            project.tracks = tracks
            project.mediaPool = pool
            project.markers = (convertMarkers(seq) + clipMarkers).sorted { $0.time < $1.time }
            if let name = seq.str("Name") {
                report.notes.append("シーケンス「\(name)」を読み込みました")
            }
            return project
        }

        /// シーケンスのトラック群を変換する(主シーケンスと入れ子で共用)。
        /// 字幕トラックは変換せず、件数だけ数えて返す。
        mutating func convertTracks(of seq: Node, pool: inout [String], depth: Int) -> (tracks: [Track], captionCount: Int) {
            let groups = trackGroups(seq)
            var tracks: [Track] = []
            if let videoGroup = groups.first(where: { $0.kind == "VideoTrackGroup" })?.node {
                for (i, trackNode) in trackNodes(of: videoGroup).enumerated() {
                    tracks.append(convertTrack(trackNode, isAudio: false, index: i, pool: &pool, depth: depth))
                }
            }
            if let audioGroup = groups.first(where: { $0.kind == "AudioTrackGroup" })?.node {
                for (i, trackNode) in trackNodes(of: audioGroup).enumerated() {
                    tracks.append(convertTrack(trackNode, isAudio: true, index: i, pool: &pool, depth: depth))
                }
            }
            var captionCount = 0
            if let dataGroup = groups.first(where: { $0.kind == "DataTrackGroup" })?.node {
                for trackNode in trackNodes(of: dataGroup) {
                    captionCount += listEntries(trackNode.first("ClipTrack")?.first("ClipItems")?.first("TrackItems")).count
                }
            }
            return (tracks, captionCount)
        }

        /// 入れ子シーケンスを複合クリップの中身(トラック列)へ変換する。
        /// 循環・深さ(8段)・空のシーケンスは理由を残して nil。
        mutating func convertNestedTracks(seq: Node, label: String, pool: inout [String], depth: Int) -> [Track]? {
            let uid = seq.attributes["ObjectUID"] ?? ""
            if depth >= 8 || sequenceStack.contains(uid) {
                report.unsupported.append(Unsupported(
                    element: "SequenceSource", label: label,
                    reason: "入れ子が循環しているか深すぎるため読み込んでいません"))
                return nil
            }
            sequenceStack.append(uid)
            nestedSequenceUIDs.insert(uid)
            let (tracks, captionCount) = convertTracks(of: seq, pool: &pool, depth: depth + 1)
            sequenceStack.removeLast()
            if captionCount > 0 {
                report.unsupported.append(Unsupported(
                    element: "CaptionDataClipTrack", label: "字幕トラック",
                    reason: "字幕(キャプション)トラックは読み込んでいません(\(captionCount) 件)"))
            }
            if tracks.allSatisfy({ $0.clips.isEmpty }) {
                report.unsupported.append(Unsupported(
                    element: "SequenceSource", label: label,
                    reason: "入れ子先のシーケンスにクリップが無いため読み込んでいません"))
                return nil
            }
            return tracks
        }

        // MARK: マーカー

        /// MarkerOwner/Markers の各 Marker の DVAMarker JSON を (開始 tick, 名前) に読む共通処理。
        mutating func parseMarkerEntries(_ owner: Node?) -> [(ticks: Int64, name: String)] {
            guard let markersNode = owner?.first("Markers") else { return [] }
            var out: [(ticks: Int64, name: String)] = []
            for entry in markersNode.children {
                let markerNode = deref(entry.first("Second")) ?? deref(entry)
                guard let jsonText = markerNode?.str("DVAMarker"),
                      let data = jsonText.data(using: .utf8),
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let d = obj["DVAMarker"] as? [String: Any] else {
                    report.unsupported.append(Unsupported(
                        element: "Marker", label: "マーカー",
                        reason: "DVAMarker の JSON が読めなかったため読み込んでいません"))
                    continue
                }
                func jsonTicks(_ key: String) -> Int64? {
                    guard let v = d[key] else { return nil }
                    if let dict = v as? [String: Any], let t = dict["ticks"] as? NSNumber { return t.int64Value }
                    if let n = v as? NSNumber { return n.int64Value }
                    return nil
                }
                guard let startTicks = jsonTicks("mStartTime") else {
                    report.unsupported.append(Unsupported(
                        element: "Marker", label: "マーカー",
                        reason: "時刻が入っていなかったため読み込んでいません"))
                    continue
                }
                let name = (d["mName"] as? String) ?? (d["mComment"] as? String) ?? ""
                if let type = d["mType"] as? String, type != "Comment" {
                    report.notes.append("マーカーの種類「\(type)」は MovieCut では通常のマーカーとして読み込みました")
                }
                out.append((ticks: startTicks, name: name))
            }
            return out
        }

        /// シーケンスのマーカー(MarkerOwner/Markers の各 Marker の DVAMarker JSON)。
        mutating func convertMarkers(_ seq: Node) -> [Marker] {
            parseMarkerEntries(seq.first("MarkerOwner"))
                .map { Marker(time: seconds($0.ticks), name: $0.name) }
                .sorted { $0.time < $1.time }
        }

        /// クリップのマーカー。DVAMarker の時刻は素材の時間軸(InPoint と同じ tick 系)なので、
        /// 使用範囲の内側にあるものだけを、速度と向きを反映してタイムライン時刻へ直す。
        mutating func convertClipMarkers(owner: Node?, clip: Clip, inTicks: Int64, speed: Double) {
            let entries = parseMarkerEntries(owner).map { (time: seconds($0.ticks), name: $0.name) }
            placeClipMarkers(entries, clip: clip, inSeconds: seconds(inTicks), speed: speed)
        }

        /// 素材(または入れ子)の時間軸の時刻 `time` を、クリップの使用範囲 [in, out) の内側だけタイムラインへ写す。
        /// out は含めない(OutPoint はクリップの終わりの次のコマ。隣のクリップの頭と二重にならないように)。
        /// `speed` は負なら逆再生。同じ時刻・名前のマーカーは 1 つにまとめる(映像と音声の両方から同じ素材を指す場合など)。
        mutating func placeClipMarkers(_ entries: [(time: Double, name: String)], clip: Clip, inSeconds: Double, speed: Double) {
            let eff = speed == 0 ? 1 : speed
            let scale = abs(eff)
            for entry in entries {
                let rel = entry.time - inSeconds
                guard rel >= 0, rel < clip.duration * scale - 1e-9 else { continue }
                let offset = rel / scale
                let time = eff < 0 ? clip.start + (clip.duration - offset) : clip.start + offset
                if clipMarkers.contains(where: { abs($0.time - time) < 1e-6 && $0.name == entry.name }) { continue }
                clipMarkers.append(Marker(time: time, name: entry.name))
            }
        }

        // MARK: トラック

        mutating func convertTrack(_ trackNode: Node, isAudio: Bool, index: Int, pool: inout [String], depth: Int) -> Track {
            var track = Track(name: isAudio ? "A\(index + 1)" : "V\(index + 1)")
            let clipTrack = trackNode.first("ClipTrack")
            let meta = clipTrack?.first("Track")
            if text(meta, "IsLocked") == "true" { track.locked = true }
            if text(meta, "IsMuted") == "true" {
                if isAudio { track.muted = true } else { track.hidden = true }
            }
            // トランジション(トラックの TransitionItems に並ぶ)。
            for item in listEntries(clipTrack?.first("TransitionItems")?.first("TrackItems")) {
                let tt = item.first("TransitionTrackItem")
                let name = text(tt, "DisplayName") ?? text(item, "MatchName") ?? text(tt, "MatchName") ?? "トランジション"
                report.unsupported.append(Unsupported(
                    element: "TransitionTrackItem", label: name,
                    reason: "トランジションは読み込まず、カットとして扱いました"))
            }
            var clips: [Clip] = []
            for item in listEntries(clipTrack?.first("ClipItems")?.first("TrackItems")) {
                if let clip = convertClipItem(item, isAudio: isAudio, pool: &pool, depth: depth) {
                    clips.append(clip)
                }
            }
            track.clips = clips.sorted { $0.start < $1.start }
            return track
        }

        // MARK: クリップ

        mutating func convertClipItem(_ item: Node, isAudio: Bool, pool: inout [String], depth: Int) -> Clip? {
            let cti = item.first("ClipTrackItem") ?? item
            let sub = ref(cti, "SubClip")
            let label = sub?.str("Name") ?? "クリップ"
            guard let ti = cti.first("TrackItem"), let endTicks = ticks(ti, "End") else {
                report.unsupported.append(Unsupported(
                    element: item.name, label: label,
                    reason: "配置(End)が読めなかったため読み込んでいません"))
                return nil
            }
            let startTicks = ticks(ti, "Start") ?? 0 // 2026 形式では Start=0 のとき要素ごと省略される
            guard endTicks > startTicks else {
                report.unsupported.append(Unsupported(
                    element: item.name, label: label,
                    reason: "長さが 0 のため読み込んでいません"))
                return nil
            }

            // SubClip → Clip(VideoClip/AudioClip)。無ければ MasterClip の Clips から補う。
            var vc = ref(sub, "Clip")
            let master = ref(sub, "MasterClip")
            if vc == nil, let master {
                let candidates = listEntries(master.first("Clips"))
                vc = candidates.first { $0.name == (isAudio ? "AudioClip" : "VideoClip") } ?? candidates.first
            }
            let clipBody = vc?.first("Clip")

            var clip = Clip()
            clip.start = seconds(startTicks)
            clip.duration = seconds(tickDiff(endTicks, startTicks))
            if text(cti, "IsMuted") == "true" { clip.disabled = true }

            // 調整レイヤー(素材を持たない特殊な MasterClip)。
            if text(master, "IsAdjustmentLayer") == "true" {
                clip.type = .adjustment
                report.convertedCounts[clip.type.rawValue, default: 0] += 1
                return clip
            }

            // 素材の解決: Clip → Source → MediaSource → Media。
            guard let source = ref(clipBody, "Source") else {
                report.notes.append("クリップ「\(label)」には素材の参照がないため、参照なしのクリップとして読み込みました")
                clip.type = isAudio ? .audio : .video
                report.convertedCounts[clip.type.rawValue, default: 0] += 1
                return clip
            }
            if source.name.hasSuffix("SequenceSource") {
                // 入れ子シーケンスは複合クリップとして取り込む。
                // 中身のクリップのマーカーは入れ子の時間軸で集まるので、いったん分けておいて後で写す。
                let outerMarkers = clipMarkers
                clipMarkers = []
                let nestedSeq = ref(source.first("SequenceSource"), "Sequence")
                let converted = nestedSeq.flatMap { convertNestedTracks(seq: $0, label: label, pool: &pool, depth: depth) }
                let innerMarkers = clipMarkers
                clipMarkers = outerMarkers
                guard let nestedSeq, let nested = converted else {
                    if !report.unsupported.contains(where: { $0.element == "SequenceSource" && $0.label == label }) {
                        report.unsupported.append(Unsupported(
                            element: "SequenceSource", label: label,
                            reason: "入れ子先のシーケンスが見つからなかったため読み込んでいません"))
                    }
                    return nil
                }
                clip.type = .compound
                clip.tracks = nested
                // InPoint は入れ子の時間軸での使用開始。複合クリップの offset(中身の窓の頭)がそのまま対応する。
                let inTicks = ticks(clipBody, "InPoint") ?? 0
                clip.offset = seconds(max(0, inTicks))
                // 複合クリップは速度・逆再生を持たない(描画・音声とも等速の窓)。
                let speed = clipBody?.first("PlaybackSpeed").flatMap { Double($0.text.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
                if speed != 1, speed != 0 {
                    report.unsupported.append(Unsupported(
                        element: "PlaybackSpeed", label: label,
                        reason: "入れ子クリップの速度(\(speed) 倍)は MovieCut の複合クリップで扱えないため、等速として読み込みました"))
                }
                let nestedMarkerTimes = parseMarkerEntries(nestedSeq.first("MarkerOwner")).map { (time: seconds($0.ticks), name: $0.name) }
                    + innerMarkers.map { (time: $0.time, name: $0.name) }
                placeClipMarkers(nestedMarkerTimes, clip: clip, inSeconds: clip.offset, speed: 1)
                applyComponents(cti, to: &clip, label: label)
                report.convertedCounts[clip.type.rawValue, default: 0] += 1
                return clip
            }
            guard source.name.hasSuffix("MediaSource") else {
                report.unsupported.append(Unsupported(
                    element: source.name, label: label,
                    reason: "対応していない素材の種類のため読み込んでいません"))
                return nil
            }
            guard let media = ref(source.first("MediaSource"), "Media") else {
                report.unsupported.append(Unsupported(
                    element: "Media", label: label,
                    reason: "素材(Media)が見つからなかったため読み込んでいません"))
                return nil
            }

            // 実パスの解決。生成素材(カラーマット等)は FilePath が内部 ID の数字だけになる。
            let title = media.str("Title") ?? label
            var src = media.str("FilePath") ?? media.str("ActualMediaFilePath")
            if let s = src, !s.contains("/"), !s.contains("\\"), Int64(s) != nil {
                // 生成素材は実ファイルを持たない。タイムラインから落とさず、全画面の
                // 図形クリップとして取り込む。色は Media の Color(64bit
                // 0xAA00RR00GG00BB00)があれば使い、特定できなければ黒で理由を残す。
                clip.type = .shape
                clip.x = 0.5; clip.y = 0.5; clip.w = 1; clip.h = 1
                if let hex = Self.matteColorHex(media: media, stream: ref(media, "VideoStream")) {
                    clip.figure = Figure(kind: "rect", fill: hex, stroke: Figure.noneColor, strokeWidth: 0).normalized
                    report.notes.append("生成素材「\(title)」は単色(\(hex))の図形として読み込みました")
                } else {
                    clip.figure = Figure(kind: "rect", fill: "#000000", stroke: Figure.noneColor, strokeWidth: 0).normalized
                    report.notes.append("生成素材「\(title)」は色を特定できなかったため、黒の図形として読み込みました")
                }
                report.convertedCounts[clip.type.rawValue, default: 0] += 1
                return clip
            }
            if src == nil, let rel = media.str("RelativePath") {
                src = rel
                report.notes.append("素材「\(title)」は絶対パスが無いため、相対パス「\(rel)」で読み込みました")
            }
            if let s = src {
                var resolved = s
                if resolved.hasPrefix("file://") { resolved = XmemlText.path(fromPathURL: resolved) }
                if resolved.contains("\\") {
                    resolved = resolved.replacingOccurrences(of: "\\", with: "/")
                    if !notedWindowsPath {
                        notedWindowsPath = true
                        report.notes.append("Windows 形式の素材パスはスラッシュに変換して読み込みました(ドライブ文字など、場所の対応付けは素材の再リンクで直してください)")
                    }
                }
                clip.src = resolved
                if !pool.contains(resolved) { pool.append(resolved) }
            } else {
                report.notes.append("クリップ「\(label)」の素材パスが空のため、参照なしのクリップとして読み込みました")
            }

            // 素材の長さと開始位置(開始タイムコード)。
            let stream = ref(media, isAudio ? "AudioStream" : "VideoStream")
            let isStill = text(stream, "IsStill") == "true"
            if let d = ticks(stream, "Duration"), d > 0 {
                clip.srcDuration = seconds(d)
            } else if let d = ticks(source, "OriginalDuration"), d > 0 {
                clip.srcDuration = seconds(d)
            }
            let mediaStart = ticks(media, "Start") ?? 0

            // 使用範囲(in/out)と速度。
            let inTicks = ticks(clipBody, "InPoint") ?? 0
            if isStill {
                clip.offset = 0
            } else {
                if inTicks < mediaStart {
                    report.notes.append("クリップ「\(label)」の開始点が素材の開始タイムコードより前のため、使用開始を 0 秒として読み込みました")
                }
                clip.offset = seconds(max(0, tickDiff(inTicks, mediaStart)))
            }
            let speed = clipBody?.first("PlaybackSpeed").flatMap { Double($0.text.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
            if clipBody?.first("TimeRemapping") != nil {
                report.unsupported.append(Unsupported(
                    element: "TimeRemapping", label: label,
                    reason: "速度ランプ(可変速度)は読み込まず、一定速度として扱いました"))
            }
            if speed != 1, speed != 0 {
                var s = abs(speed)
                if s < 0.25 || s > 4 {
                    report.notes.append("クリップ「\(label)」の速度 \(speed) は MovieCut の範囲(0.25〜4)外のため、範囲内に収めて読み込みました")
                    s = min(max(s, 0.25), 4)
                }
                clip.speed = s == 1 ? nil : s
                if speed < 0 { clip.reverse = true }
            }
            // クリップのマーカー(MasterClip / Clip 本体 / その内側の MarkerOwner)。
            // 静止画は素材の時間軸を持たないため対象外。
            if !isStill, let owner = master?.first("MarkerOwner") ?? vc?.first("MarkerOwner") ?? clipBody?.first("MarkerOwner") {
                // 速度は範囲に収めた後の値(タイムライン上の実際の長さと揃える)。
                let placed = (clip.speed ?? 1) * (clip.reverse == true ? -1 : 1)
                convertClipMarkers(owner: owner, clip: clip, inTicks: inTicks, speed: placed)
            }

            // 種別。
            if isAudio {
                clip.type = .audio
            } else if isStill || (clip.src.map { XmemlText.isStillImagePath($0) } ?? false) {
                clip.type = .image
            } else {
                clip.type = .video
            }

            applyComponents(cti, to: &clip, label: label)
            report.convertedCounts[clip.type.rawValue, default: 0] += 1
            return clip
        }

        // MARK: エフェクト(Motion / Opacity / Volume だけを取り込む)

        /// パラメータの静止値(StartKeyframe の「時刻,値,...」の値部分)とキーフレームの有無。
        func paramStaticFields(_ param: Node) -> (fields: [String], animated: Bool) {
            let animated = !(param.str("Keyframes") ?? "").isEmpty
            if let sk = param.str("StartKeyframe") {
                let parts = sk.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                return (Array(parts.dropFirst()), animated)
            }
            if let cv = param.str("CurrentValue") {
                return (cv.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }, animated)
            }
            return ([], animated)
        }

        /// Premiere のブレンドモードのメニュー位置(ParameterID 3)をスクリプト値(ParameterID 2)へ直す。
        /// 2・8・14・22・27 はメニューの区切りで値が無い。値表は fileformats.org の prproj 形式ノートによる。
        static func blendScriptingValue(menuPosition: Int) -> Int? {
            switch menuPosition {
            case 0: return 18; case 1: return 6; case 3: return 3; case 4: return 17
            case 5: return 1; case 6: return 13; case 7: return 4; case 9: return 11
            case 10: return 22; case 11: return 2; case 12: return 14; case 13: return 12
            case 15: return 19; case 16: return 23; case 17: return 8; case 18: return 24
            case 19: return 15; case 20: return 20; case 21: return 9; case 23: return 5
            case 24: return 7; case 25: return 25; case 26: return 26; case 28: return 10
            case 29: return 21; case 30: return 0; case 31: return 16
            default: return nil
            }
        }

        /// Premiere のブレンドモード(スクリプト値)に対応する MovieCut のモード。
        /// Normal(18)と、対応モードが無いものは nil。
        static func clipBlendMode(scriptingValue: Int) -> ClipBlendMode? {
            switch scriptingValue {
            case 0: return .color
            case 1: return .colorBurn
            case 2: return .colorDodge
            case 3: return .darken
            case 5: return .difference
            case 7: return .exclusion
            case 8: return .hardLight
            case 10: return .hue
            case 11: return .lighten
            case 14: return .plusLighter
            case 16: return .luminosity
            case 17: return .multiply
            case 19: return .overlay
            case 21: return .saturation
            case 22: return .screen
            case 23: return .softLight
            case 25: return .subtract
            default: return nil
            }
        }

        /// Premiere のブレンドモード(スクリプト値)の英語名(レポート用)。
        static func blendModeName(scriptingValue: Int) -> String {
            switch scriptingValue {
            case 0: return "Color"; case 1: return "Color Burn"; case 2: return "Color Dodge"
            case 3: return "Darken"; case 4: return "Darker Color"; case 5: return "Difference"
            case 6: return "Dissolve"; case 7: return "Exclusion"; case 8: return "Hard Light"
            case 9: return "Hard Mix"; case 10: return "Hue"; case 11: return "Lighten"
            case 12: return "Lighter Color"; case 13: return "Linear Burn"; case 14: return "Linear Dodge (Add)"
            case 15: return "Linear Light"; case 16: return "Luminosity"; case 17: return "Multiply"
            case 18: return "Normal"; case 19: return "Overlay"; case 20: return "Pin Light"
            case 21: return "Saturation"; case 22: return "Screen"; case 23: return "Soft Light"
            case 24: return "Vivid Light"; case 25: return "Subtract"; case 26: return "Divide"
            default: return "値 \(scriptingValue)"
            }
        }

        /// 生成素材の色。Media か映像ストリームの Color(64bit 整数 0xAA00RR00GG00BB00、
        /// 各チャンネルは16bit ワードの上位バイト)を読んで #rrggbb にする。無ければ nil。
        static func matteColorHex(media: Node, stream: Node?) -> String? {
            for text in [media.str("Color"), stream?.str("Color")] {
                // 不透明(アルファ 0xFF)だと符号付き 64bit では負の数になるので、両方の書き方を受ける。
                guard let t = text?.trimmingCharacters(in: .whitespaces),
                      let v = UInt64(t) ?? Int64(t).map({ UInt64(bitPattern: $0) }) else { continue }
                let r = (v >> 40) & 0xff, g = (v >> 24) & 0xff, b = (v >> 8) & 0xff
                return String(format: "#%02x%02x%02x", r, g, b)
            }
            return nil
        }

        func paramFloat(_ param: Node) -> (value: Double, animated: Bool)? {
            let (fields, animated) = paramStaticFields(param)
            guard let first = fields.first, let v = Double(first) else { return nil }
            return (v, animated)
        }

        /// 点の値: `x:y` が 1 フィールドに入る形と、x と y が別フィールドの形の両方に対応。
        func paramPoint(_ param: Node) -> (x: Double, y: Double, animated: Bool)? {
            let (fields, animated) = paramStaticFields(param)
            guard let first = fields.first else { return nil }
            if let sep = first.firstIndex(of: ":") {
                let xs = String(first[first.startIndex..<sep])
                let ys = String(first[first.index(after: sep)...])
                guard let x = Double(xs), let y = Double(ys) else { return nil }
                return (x, y, animated)
            }
            guard fields.count >= 2, let x = Double(fields[0]), let y = Double(fields[1]) else { return nil }
            return (x, y, animated)
        }

        mutating func applyComponents(_ cti: Node, to clip: inout Clip, label: String) {
            guard let chain = ref(cti.first("ComponentOwner"), "Components") else { return }
            let components = listEntries(chain.first("ComponentChain")?.first("Components"))
            var animatedParams: [String] = []
            for component in components {
                let matchName = component.str("MatchName") ?? component.str("FilterMatchName") ?? ""
                let comp = component.first("Component") ?? component.first("AudioComponent")?.first("Component")
                let display = comp?.str("DisplayName") ?? matchName
                let bypass = text(comp, "Bypass") == "true"
                let params = listEntries(comp?.first("Params"))
                func findParam(id: Int, name: String) -> Node? {
                    params.first { ticks($0, "ParameterID") == Int64(id) }
                        ?? params.first { ($0.str("Name") ?? "").lowercased() == name.lowercased() }
                }
                func noteAnimated(_ paramName: String, _ animated: Bool) {
                    if animated { animatedParams.append(paramName) }
                }

                switch matchName {
                case "AE.ADBE Motion":
                    if bypass {
                        report.notes.append("クリップ「\(label)」の Motion は無効化されていたため、基本変換を読み込んでいません")
                        continue
                    }
                    if let p = findParam(id: 1, name: "Position"), let v = paramPoint(p) {
                        clip.x = v.x; clip.y = v.y; noteAnimated("位置", v.animated)
                    }
                    if let p = findParam(id: 2, name: "Scale"), let v = paramFloat(p) {
                        let s = v.value / 100
                        if s != 1 { clip.scale = s }
                        noteAnimated("スケール", v.animated)
                    }
                    if let p = findParam(id: 3, name: "Scale Width"), let v = paramFloat(p) {
                        let uniform = findParam(id: 4, name: "Uniform Scale").map { (paramStaticFields($0).fields.first ?? "") == "true" } ?? true
                        if !uniform, v.value != (clip.scale ?? 1) * 100 {
                            report.unsupported.append(Unsupported(
                                element: "VideoComponentParam", label: label,
                                reason: "横だけのスケール(Scale Width)は MovieCut に無いため読み込んでいません"))
                        }
                    }
                    if let p = findParam(id: 5, name: "Rotation"), let v = paramFloat(p) {
                        if v.value != 0 { clip.rotation = v.value }
                        noteAnimated("回転", v.animated)
                    }
                    if let p = findParam(id: 6, name: "Anchor Point"), let v = paramPoint(p), v.x != 0.5 || v.y != 0.5 {
                        report.unsupported.append(Unsupported(
                            element: "VideoComponentParam", label: label,
                            reason: "アンカーポイントは MovieCut に無いため読み込んでいません"))
                    }
                case "AE.ADBE Opacity":
                    if bypass {
                        report.notes.append("クリップ「\(label)」の Opacity は無効化されていたため、不透明度を読み込んでいません")
                        continue
                    }
                    if let p = findParam(id: 1, name: "Opacity"), let v = paramFloat(p) {
                        let o = min(max(v.value / 100, 0), 1)
                        if o != 1 { clip.opacity = o }
                        noteAnimated("不透明度", v.animated)
                    }
                    // ブレンドモード: 同名パラメータが2つあり、ParameterID 2 がスクリプト値(0〜27)、
                    // ParameterID 3 がメニュー位置(0〜31)。スクリプト値を優先する。
                    // 値表は公開された形式資料(fileformats.org の prproj 形式ノート)による。
                    let blendParams = params.filter { ($0.str("Name") ?? "").lowercased() == "blend mode" }
                    let blendParam = blendParams.first { ticks($0, "ParameterID") == 2 }
                        ?? blendParams.first { ticks($0, "ParameterID") == 3 }
                        ?? blendParams.first
                    if let p = blendParam, let first = paramStaticFields(p).fields.first, let raw = Int(first) {
                        let scripting = ticks(p, "ParameterID") == 3 ? Self.blendScriptingValue(menuPosition: raw) : raw
                        if let scripting {
                            if let mode = Self.clipBlendMode(scriptingValue: scripting) {
                                clip.blendMode = mode
                            } else if scripting != 18 {
                                report.unsupported.append(Unsupported(
                                    element: "VideoComponentParam", label: label,
                                    reason: "ブレンドモード「\(Self.blendModeName(scriptingValue: scripting))」は MovieCut に対応するモードが無いため、通常として読み込みました"))
                            }
                        } else {
                            report.unsupported.append(Unsupported(
                                element: "VideoComponentParam", label: label,
                                reason: "ブレンドモード(値 \(raw))は読み込んでいません"))
                        }
                    }
                case _ where matchName.hasPrefix("Internal Volume"):
                    if bypass { continue }
                    if let p = findParam(id: 0, name: "Level") ?? findParam(id: 0, name: "Volume"), let v = paramFloat(p) {
                        // Premiere の Level は線形値で 1.0 = +15dB。
                        let gain: Double
                        if v.value <= 0 { gain = 0 } else { gain = pow(10, (20 * log10(v.value) + 15) / 20) }
                        if abs(gain - 1) > 0.0001 { clip.volume = gain }
                        noteAnimated("音量", v.animated)
                    }
                default:
                    if !matchName.isEmpty || !display.isEmpty {
                        report.unsupported.append(Unsupported(
                            element: component.name, label: label,
                            reason: "エフェクト「\(display)」は対応していないため読み込んでいません"))
                    }
                }
            }
            if !animatedParams.isEmpty {
                report.notes.append("クリップ「\(label)」の \(animatedParams.joined(separator: "・")) にはキーフレームがありました。静止値だけを読み込んでいます")
            }
        }
    }
}
