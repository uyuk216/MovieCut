import XCTest
@testable import MovieCutCore

/// 放送・配信用字幕(SCC / EBU-STL)の変換テスト。仕様の根拠は docs/放送・配信用字幕形式.md。
final class BroadcastSubtitleTests: XCTestCase {
    private func cue(_ s: Double, _ e: Double, _ t: String) -> SubtitleCue { SubtitleCue(start: s, end: e, text: t) }

    /// SCC のデータ行を (タイムコード, ワード列) に割る。
    private func sccLines(_ text: String) -> [(String, [String])] {
        text.components(separatedBy: "\n").compactMap { line in
            let parts = line.components(separatedBy: "\t")
            guard parts.count == 2, !parts[0].isEmpty else { return nil }
            return (parts[0], parts[1].components(separatedBy: " "))
        }
    }

    // MARK: SCC 時刻(ドロップフレーム)

    func testSCCDropFrameTimecode() {
        XCTAssertEqual(SCCExporter.timecode(frame: 0, dropFrame: true), "00:00:00;00")
        XCTAssertEqual(SCCExporter.timecode(frame: 1798, dropFrame: true), "00:00:59;28")
        // 1 分の境目では番号 00/01 を飛ばす
        XCTAssertEqual(SCCExporter.timecode(frame: 1800, dropFrame: true), "00:01:00;02")
        // 10 分ごとは飛ばさない
        XCTAssertEqual(SCCExporter.timecode(frame: 17982, dropFrame: true), "00:10:00;00")
        XCTAssertEqual(SCCExporter.timecode(frame: 1800, dropFrame: false), "00:01:00:00")
        XCTAssertEqual(SCCExporter.frameIndex(at: 1.0), 30, "29.97fps で 1 秒 = 30 フレーム目(四捨五入)")
        XCTAssertEqual(SCCExporter.frameIndex(at: 0), 0)
        XCTAssertEqual(SCCExporter.frameIndex(at: -5), 0)
    }

    func testSCCParityIsOddForAllBytes() {
        XCTAssertEqual(SCCExporter.withParity(0x48), 0xC8, "H は 1 が偶数個なのでパリティを立てる")
        XCTAssertEqual(SCCExporter.withParity(0x45), 0x45, "E は奇数個なのでそのまま")
        XCTAssertEqual(SCCExporter.withParity(0x00), 0x80)
        let (text, _) = SCCExporter.export([cue(5, 8, "HELLO WORLD"), cue(10, 13, "Café ♪")])
        for (_, words) in sccLines(text) {
            for w in words {
                let v = UInt16(w, radix: 16)!
                XCTAssertEqual((v >> 8).nonzeroBitCount % 2, 1, "上位バイトのパリティ: \(w)")
                XCTAssertEqual((v & 0xFF).nonzeroBitCount % 2, 1, "下位バイトのパリティ: \(w)")
            }
        }
    }

    func testSCCHeaderAndKnownEncodingOfHello() {
        let (text, warnings) = SCCExporter.export([cue(5, 8, "HELLO")])
        XCTAssertTrue(warnings.isEmpty, "\(warnings)")
        XCTAssertTrue(text.hasPrefix("Scenarist_SCC V1.0\n\n"))
        let lines = sccLines(text)
        XCTAssertEqual(lines.count, 2, "読み込み行 + 消去行")
        // "HELLO" の 608 バイト列は c8 45 4c 4c 4f(+詰め物 80) = ワード c845 4c4c 4f80
        XCTAssertTrue(lines[0].1.contains("c845"), "\(lines[0].1)")
        XCTAssertTrue(lines[0].1.contains("4c4c"), "\(lines[0].1)")
        XCTAssertTrue(lines[0].1.contains("4f80"), "\(lines[0].1)")
        // 先頭は ENM/RCL の二重送信、末尾は EOC の二重送信
        XCTAssertEqual(Array(lines[0].1.prefix(4)), ["94ae", "94ae", "9420", "9420"])
        XCTAssertEqual(Array(lines[0].1.suffix(2)), ["942f", "942f"])
        // 消去行は EDM の二重送信のみで、終了(8 秒 = フレーム 240)のタイムコード
        XCTAssertEqual(lines[1].1, ["942c", "942c"])
        XCTAssertEqual(lines[1].0, SCCExporter.timecode(frame: SCCExporter.frameIndex(at: 8), dropFrame: true))
    }

    func testSCCBasicOverrideAndSpecialCharacters() {
        // á は基本文字 0x2A(パリティ込みでも 2a)、詰め物と対で 2a80
        let (t1, _) = SCCExporter.export([cue(5, 8, "á")])
        XCTAssertTrue(sccLines(t1)[0].1.contains("2a80"), "\(sccLines(t1))")
        // ♪ は特殊文字 9137
        let (t2, _) = SCCExporter.export([cue(5, 8, "♪")])
        XCTAssertTrue(sccLines(t2)[0].1.contains("9137"), "\(sccLines(t2))")
    }

    func testSCCPacTable() {
        // 行 15・桁 0 の PAC は 9470、行 15・桁 20 は 947a、行 1・桁 0 は 9150 相当(生では 11 50)
        func rawHex(_ p: (UInt8, UInt8)) -> String {
            String(format: "%02x%02x", SCCExporter.withParity(p.0), SCCExporter.withParity(p.1))
        }
        XCTAssertEqual(rawHex(SCCExporter.pac(row: 15, indent: 0)), "9470")
        XCTAssertEqual(rawHex(SCCExporter.pac(row: 15, indent: 20)), "947a")
        XCTAssertEqual(rawHex(SCCExporter.pac(row: 14, indent: 0)), "94d0")
        XCTAssertEqual(rawHex(SCCExporter.pac(row: 11, indent: 0)), "10d0")
        XCTAssertEqual(rawHex(SCCExporter.pac(row: 12, indent: 0)), "13d0")
    }

    func testSCCWrapsAt32ColumnsAndUsesTwoRows() {
        let (text, _) = SCCExporter.export([cue(5, 10, "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")]) // 40 字
        let words = sccLines(text)[0].1
        // 32 桁で折れて 2 行になる = PAC が 2 行ぶん(二重送信で 4 ワード中に行 14/15)
        let pacs = words.filter { $0.hasPrefix("94") || $0.hasPrefix("10") || $0.hasPrefix("13") }
        XCTAssertTrue(pacs.count >= 4, "\(words)")
        XCTAssertTrue(words.contains("94d0") || words.contains("9452") || words.contains("9454"), "行 14 の PAC がある: \(words)")
    }

    func testSCCUnrepresentableJapaneseBecomesQuestionMarkWithWarning() {
        let (text, warnings) = SCCExporter.export([cue(5, 8, "こんにちは")])
        XCTAssertFalse(warnings.isEmpty)
        XCTAssertTrue(warnings[0].contains("? に置き換え"), "\(warnings)")
        // '?' は 0x3F → パリティで 0xBF。5 文字 + 詰め物 = ワード bfbf bfbf bf80
        let words = sccLines(text)[0].1
        XCTAssertTrue(words.contains("bfbf"), "\(words)")
        XCTAssertTrue(words.contains("bf80"), "\(words)")
    }

    func testSCCLongCueSplitsIntoMultipleCaptions() {
        let long = (1...6).map { "LINE NUMBER \($0) ABCDEFGHIJ" }.joined(separator: "\n") // 6 行
        let (text, warnings) = SCCExporter.export([cue(5, 20, long)])
        XCTAssertTrue(warnings.contains { $0.contains("分割") }, "\(warnings)")
        // 4 行 + 2 行に分かれて読み込み行が 2 つ出る。消去は最後の字幕の分だけ
        // (途中の字幕は次の表示の入れ替えで消える)なので、行は合計 3 行。
        XCTAssertEqual(sccLines(text).count, 3, "\(sccLines(text).map { $0.0 })")
    }

    func testSCCEmptyAndInvalidCuesAreSkipped() {
        let (text, warnings) = SCCExporter.export([cue(1, 1, "長さ0"), cue(2, 3, "  ")])
        XCTAssertEqual(text, "Scenarist_SCC V1.0\n\n")
        XCTAssertTrue(warnings.isEmpty)
    }

    // MARK: EBU-STL

    private func opt(_ fr: EBUSTLFrameRate = .fps25) -> EBUSTLOptions {
        EBUSTLOptions(frameRate: fr, programmeTitle: "Test", languageCode: "09", creationDateCode: "261119")
    }

    func testSTLStructureAndGSIFields() {
        let (data, warnings) = EBUSTLExporter.export([cue(1, 2, "Hello"), cue(3, 4, "World")], options: opt())
        XCTAssertTrue(warnings.isEmpty, "\(warnings)")
        XCTAssertEqual(data.count, 1024 + 128 * 2)
        let b = [UInt8](data)
        XCTAssertEqual(String(bytes: b[0..<3], encoding: .ascii), "437") // CPN
        XCTAssertEqual(String(bytes: b[3..<11], encoding: .ascii), "STL25.01") // DFC
        XCTAssertEqual(String(bytes: b[11..<12], encoding: .ascii), "0") // DSC(オープン字幕)
        XCTAssertEqual(String(bytes: b[12..<14], encoding: .ascii), "00") // CCT(ISO 6937)
        XCTAssertEqual(String(bytes: b[14..<16], encoding: .ascii), "09") // LC
        XCTAssertEqual(String(bytes: b[238..<243], encoding: .ascii), "00002") // TNB
        XCTAssertEqual(String(bytes: b[243..<248], encoding: .ascii), "00002") // TNS
        XCTAssertEqual(String(bytes: b[251..<253], encoding: .ascii), "40") // MNC
        // 1 件目の TTI: TCI = 25 フレーム(1 秒) = 00:00:01:00、TCO = 50 フレーム = 00:00:02:00
        XCTAssertEqual(Array(b[1024 + 5..<1024 + 9]), [0, 0, 1, 0])
        XCTAssertEqual(Array(b[1024 + 9..<1024 + 13]), [0, 0, 2, 0])
        XCTAssertEqual(b[1024 + 3], 0xFF, "EBN(最終ブロック)")
        XCTAssertEqual(b[1024 + 14], 0x02, "JC(中央)")
        // テキストの後ろは 0x8F で埋める
        XCTAssertEqual(b[1024 + 16 + 5], 0x8F)
    }

    func testSTLFrameRate30() {
        let (data, _) = EBUSTLExporter.export([cue(1, 2, "Hi")], options: opt(.fps30))
        let b = [UInt8](data)
        XCTAssertEqual(String(bytes: b[3..<11], encoding: .ascii), "STL30.01")
        XCTAssertEqual(Array(b[1024 + 5..<1024 + 9]), [0, 0, 1, 0], "30fps でも 1 秒 = フレーム 30 → 00:00:01:00")
        XCTAssertEqual(EBUSTLExporter.parse(data), [cue(1, 2, "Hi")])
    }

    func testSTLRoundTripWithDiacritics() {
        let cues = [cue(0, 1, "Café"), cue(1.04, 2, "Äpfel und Öl"), cue(2.04, 3.52, "naïve façade\nsecond line")]
        let (data, warnings) = EBUSTLExporter.export(cues, options: opt())
        XCTAssertTrue(warnings.isEmpty, "\(warnings)")
        XCTAssertEqual(EBUSTLExporter.parse(data), cues)
    }

    func testSTLJapaneseBecomesQuestionMarkWithWarning() {
        let (data, warnings) = EBUSTLExporter.export([cue(0, 1, "こんにちは")], options: opt())
        XCTAssertFalse(warnings.isEmpty)
        XCTAssertEqual(EBUSTLExporter.parse(data), [cue(0, 1, "?????")])
    }

    func testSTLLongTextUsesExtensionBlocksAndRoundTrips() {
        let line = "abcdefghijklmnopqrstuvwxyz012345678" // 35 字
        let long = [line, line, line, line].joined(separator: "\n") // 143 バイト → 112 バイト超で拡張ブロック
        let (data, _) = EBUSTLExporter.export([cue(0, 10, long)], options: opt())
        let b = [UInt8](data)
        XCTAssertEqual(String(bytes: b[238..<243], encoding: .ascii), "00002", "TNB は拡張含むブロック数")
        XCTAssertEqual(String(bytes: b[243..<248], encoding: .ascii), "00001", "TNS は字幕数")
        XCTAssertEqual(b[1024 + 3], 0x00, "先頭ブロックの EBN は 0")
        XCTAssertEqual(b[1024 + 128 + 3], 0xFF, "拡張ブロックの EBN は FF(最終)")
        XCTAssertEqual(EBUSTLExporter.parse(data), [cue(0, 10, long)])
    }

    /// BC3-01 回帰: 途中にコメントブロック(CF=1)がある EBU-STL で、前後の字幕が結合しない。
    /// コメントの EBN=0xFF は読み飛ばされるため、字幕番号(SN)の変化でも区切る。
    func testSTLCommentBlockDoesNotMergeSubtitles() throws {
        func tti(sn: Int, ebn: UInt8, cf: UInt8, start: (UInt8, UInt8, UInt8, UInt8), end: (UInt8, UInt8, UInt8, UInt8), text: String) -> [UInt8] {
            var b = [UInt8](repeating: 0x8F, count: 128)
            b[1] = UInt8(sn & 0xFF); b[2] = UInt8((sn >> 8) & 0xFF)
            b[3] = ebn
            b[5] = start.0; b[6] = start.1; b[7] = start.2; b[8] = start.3
            b[9] = end.0; b[10] = end.1; b[11] = end.2; b[12] = end.3
            b[15] = cf
            for (i, ch) in text.utf8.enumerated() { b[16 + i] = ch }
            return b
        }
        var gsi = [UInt8](repeating: 0, count: 1024)
        for (i, ch) in "STL25.01".utf8.enumerated() { gsi[3 + i] = ch }
        let a = tti(sn: 0, ebn: 0, cf: 0, start: (0, 0, 1, 0), end: (0, 0, 2, 0), text: "AAAA")
        let comment = tti(sn: 0, ebn: 0xFF, cf: 1, start: (0, 0, 2, 0), end: (0, 0, 2, 0), text: "COMMENT")
        let b = tti(sn: 1, ebn: 0xFF, cf: 0, start: (0, 0, 3, 0), end: (0, 0, 4, 0), text: "BBBB")
        let cues = try XCTUnwrap(EBUSTLExporter.parse(Data(gsi + a + comment + b)))
        XCTAssertEqual(cues.map(\.text), ["AAAA", "BBBB"], "コメント前後の字幕が結合しない")
        XCTAssertEqual(cues.first?.start, 1)
        XCTAssertEqual(cues.last?.start, 3)
        // 同じ SN の継続ブロック(EBN の並び)は従来どおり結合する
        let a1 = tti(sn: 5, ebn: 0, cf: 0, start: (0, 0, 1, 0), end: (0, 0, 2, 0), text: "AA")
        let a2 = tti(sn: 5, ebn: 0xFF, cf: 0, start: (0, 0, 1, 0), end: (0, 0, 2, 0), text: "AA")
        let merged = try XCTUnwrap(EBUSTLExporter.parse(Data(gsi + a1 + a2)))
        XCTAssertEqual(merged.map(\.text), ["AAAA"], "同じ字幕の継続は結合する")
        // SN の上位バイトも見る: SN=0 の次に SN=256(下位バイトは同じ 0)が来たら別字幕
        let hi1 = tti(sn: 0, ebn: 0, cf: 0, start: (0, 0, 1, 0), end: (0, 0, 2, 0), text: "AAAA")
        let hi2 = tti(sn: 256, ebn: 0xFF, cf: 0, start: (0, 0, 3, 0), end: (0, 0, 4, 0), text: "BBBB")
        let hiCues = try XCTUnwrap(EBUSTLExporter.parse(Data(gsi + hi1 + hi2)))
        XCTAssertEqual(hiCues.map(\.text), ["AAAA", "BBBB"], "SN の上位バイトの変化でも区切る")
    }

    func testSTLParseRejectsNonSTL() {
        XCTAssertNil(EBUSTLExporter.parse(Data()))
        XCTAssertNil(EBUSTLExporter.parse(Data(repeating: 0, count: 1024)))
        XCTAssertNil(EBUSTLExporter.parse(Data(repeating: 0, count: 500)))
    }

    func testSTLEmptyCuesProduceHeaderOnly() {
        let (data, _) = EBUSTLExporter.export([], options: opt())
        XCTAssertEqual(data.count, 1024)
        XCTAssertEqual(EBUSTLExporter.parse(data), [])
    }
}


// MARK: - バグ確認 第2部 C14: SCC の制御対の整列と、STL の上限

final class BroadcastSubtitleBoundaryTests: XCTestCase {
    /// SCC 出力のワード列を、パリティを落とした (上位, 下位) の組で返す。
    func sccWords(_ text: String) -> [(UInt8, UInt8)] {
        var out: [(UInt8, UInt8)] = []
        for line in text.components(separatedBy: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            for tok in line[line.index(after: tab)...].split(separator: " ") {
                if let v = UInt16(tok, radix: 16) { out.append((UInt8(v >> 8) & 0x7F, UInt8(v & 0xFF) & 0x7F)) }
            }
        }
        return out
    }
    func testSCCSpecialCharPairStaysInOneWord() {
        // "A®B": 基本文字 1 個の後ろに特殊文字(0x11, 0x30)。対がワードをまたぐとデコーダが認識できない
        let (text, _) = SCCExporter.export([SubtitleCue(start: 0, end: 2, text: "A®B")])
        XCTAssertTrue(sccWords(text).contains(where: { $0 == (0x11, 0x30) }), "特殊文字の対が 1 ワードに収まる")
    }
    func testSTLLongSubtitleIsCappedNotCrashing() {
        let cue = SubtitleCue(start: 0, end: 60, text: String(repeating: "A", count: 30000))
        let (data, warnings) = EBUSTLExporter.export([cue])
        XCTAssertEqual((data.count - 1024) % 128, 0)
        XCTAssertLessThanOrEqual((data.count - 1024) / 128, 255)
        XCTAssertFalse(warnings.isEmpty)
    }
    func testSTLHugeTimeDoesNotTrap() {
        let cue = SubtitleCue(start: 256 * 3600, end: 256 * 3600 + 1, text: "x")
        let (data, _) = EBUSTLExporter.export([cue])
        XCTAssertGreaterThan(data.count, 1024)
    }
}
