import Foundation

/// 書き出し結果を目的の場所へ置く。出力先に既存のファイルがあるときも、置けなかった場合に既存を失わない。
/// (以前は「先に消してから移動」だったので、移動に失敗すると既存の書き出し結果だけが消えていた)
public enum AtomicReplace {
    /// `part`(完成した一時ファイル)を `url` へ置く。`url` が無ければ移動、あれば `replaceItemAt` で
    /// 入れ替える(失敗時は既存の `url` がそのまま残る)。成功すると `part` は無くなる。失敗時は `part` を消さない。
    public static func place(_ part: URL, at url: URL, fileManager fm: FileManager = .default) throws {
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: part)
        } else {
            try fm.moveItem(at: part, to: url)
        }
    }
}
