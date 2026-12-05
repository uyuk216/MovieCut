import Foundation

/// 他社のプロジェクト形式(「開く」・ドロップ・読み込みコマンドで変換して取り込む)。
public enum ForeignProjectFormat: Equatable, Sendable {
    case fcpXML
    case premiere
    case otio
    case ymmp
    case edl
    case exo

    /// 拡張子(大文字小文字は区別しない)から形式を引く。対応しない拡張子は nil(素材など別の扱いに回す)。
    public static func detect(fileExtension ext: String) -> ForeignProjectFormat? {
        switch ext.lowercased() {
        case "xml": return .fcpXML
        case "prproj": return .premiere
        case "otio": return .otio
        case "ymmp": return .ymmp
        case "edl": return .edl
        case "exo": return .exo
        default: return nil
        }
    }
}

/// 他社形式のファイル/データを Movie Cut のプロジェクトへ振り分けて変換する共通部品。
/// 既存の各インポータへ委譲し、変換レポートの要約だけを同じ形にそろえる。
public enum ForeignProjectImporter {
    public struct Output {
        public var project: Project
        public var summaryLines: [String]
        public var hasLoss: Bool
        public var format: ForeignProjectFormat
        public init(project: Project, summaryLines: [String], hasLoss: Bool, format: ForeignProjectFormat) {
            self.project = project
            self.summaryLines = summaryLines
            self.hasLoss = hasLoss
            self.format = format
        }
    }

    public enum ImportError: Error, LocalizedError {
        case unsupportedExtension(String)

        public var errorDescription: String? {
            switch self {
            case .unsupportedExtension(let ext):
                return String(format: L10n.t("この拡張子(.%@)は読み込みに対応していません"), ext)
            }
        }
    }

    /// ファイルから読み込む。形式は拡張子で決める。
    public static func importFile(at url: URL) throws -> Output {
        guard let format = ForeignProjectFormat.detect(fileExtension: url.pathExtension) else {
            throw ImportError.unsupportedExtension(url.pathExtension)
        }
        switch format {
        case .fcpXML:
            let o = try FcpXmlImporter.read(from: url)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        case .premiere:
            let o = try PrprojImporter.read(from: url)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        case .otio:
            let o = try OtioImporter.read(from: url)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        case .ymmp:
            let o = try YmmpImporter.load(fileAt: url)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        case .edl:
            let o = try EdlImporter.read(from: url)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        case .exo:
            let o = try ExoImporter.read(from: url)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        }
    }

    /// 読み込み済みのデータから変換する(「開く」は中身だけが渡されるのでこちらを使う)。
    public static func importData(_ data: Data, format: ForeignProjectFormat, baseDirectory: URL? = nil) throws -> Output {
        switch format {
        case .fcpXML:
            let o = try FcpXmlImporter.parse(data: data)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        case .premiere:
            let o = try PrprojImporter.parse(data: data)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        case .otio:
            let o = try OtioImporter.parse(data: data, baseDirectory: baseDirectory)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        case .ymmp:
            let o = try YmmpImporter.convert(data: data)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        case .edl:
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
            let o = try EdlImporter.parse(text: text)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        case .exo:
            let o = try ExoImporter.parse(data: data)
            return Output(project: o.project, summaryLines: o.report.summaryLines, hasLoss: o.report.hasLoss, format: format)
        }
    }
}
