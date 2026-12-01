import XCTest
@testable import MovieCutCore

/// 画面内文字検出(OCR)(第7波 項目6の仮コード。統括作成・Claude 精査待ち)。
/// 棚卸し: 画面内文字の検出は無かった。
final class ScreenTextDetectionTests: XCTestCase {
    private func line(_ text: String, _ conf: Double, _ x: Double, _ y: Double, _ t: Double) -> ScreenTextLine {
        ScreenTextLine(text: text, confidence: conf, rect: TrackRect(x: x, y: y, w: 0.2, h: 0.05), t: t)
    }

    func testFilterByConfidence() {
        let lines = [line("確か", 0.9, 0, 0, 0), line("あやしい", 0.4, 0, 0.1, 1), line("まあまあ", 0.6, 0, 0.2, 2)]
        let kept = ScreenTextDetection.filter(lines, minConfidence: 0.5)
        XCTAssertEqual(kept.map { $0.text }, ["確か", "まあまあ"])
        XCTAssertTrue(ScreenTextDetection.filter(lines, minConfidence: 1.0).isEmpty)
    }

    func testSortedForReading() {
        // 下の行が先・同じ行は右が先、というバラバラな入力
        let lines = [
            line("下", 0.9, 0.1, 0.5, 2),
            line("右", 0.9, 0.6, 0.1, 0),
            line("左", 0.9, 0.1, 0.1, 0),
            line("中", 0.9, 0.1, 0.3, 1),
        ]
        XCTAssertEqual(ScreenTextDetection.sortedForReading(lines).map { $0.text }, ["左", "右", "中", "下"])
        XCTAssertEqual(ScreenTextDetection.joinedText(lines), "左\n右\n中\n下")
    }

    func testFindIsCaseInsensitiveAndTimeOrdered() {
        let lines = [
            line("Hello World", 0.9, 0, 0, 5),
            line("hello again", 0.9, 0, 0.1, 1),
            line("関係なし", 0.9, 0, 0.2, 2),
        ]
        let found = ScreenTextDetection.find("HELLO", in: lines)
        XCTAssertEqual(found.map { $0.t }, [1, 5])
        XCTAssertTrue(ScreenTextDetection.find("ない文字", in: lines).isEmpty)
        XCTAssertTrue(ScreenTextDetection.find("", in: lines).isEmpty)
    }

    func testScreenTextRoundTripOnClip() throws {
        let json = """
        {"id":"c1","type":"video","start":0,"duration":5,"src":"a.mp4",
         "screenText":{"language":"ja","lines":[
           {"text":"こんにちは","confidence":0.95,"rect":{"x":0.1,"y":0.1,"w":0.3,"h":0.05},"t":1},
           {"text":"世界","confidence":0.8,"rect":{"x":0.1,"y":0.2,"w":0.2,"h":0.05},"t":1}]}}
        """
        let clip = try JSONDecoder().decode(Clip.self, from: Data(json.utf8))
        XCTAssertEqual(clip.screenText?.lines.count, 2)
        XCTAssertEqual(clip.screenText?.language, "ja")
        XCTAssertEqual(ScreenTextDetection.joinedText(clip.screenText?.lines ?? []), "こんにちは\n世界")
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let once = try enc.encode(clip)
        let back = try JSONDecoder().decode(Clip.self, from: once)
        XCTAssertEqual(back.screenText, clip.screenText)
        XCTAssertEqual(once, try enc.encode(back))
        // キーが無いクリップは検出結果を持たない
        let plain = try JSONDecoder().decode(Clip.self, from: Data(#"{"id":"c2","type":"video","start":0,"duration":5}"#.utf8))
        XCTAssertNil(plain.screenText)
        XCTAssertFalse(String(decoding: try enc.encode(plain), as: UTF8.self).contains("screenText"))
    }

    func testEmptyScreenTextIsNotKept() throws {
        // 行が空の検出結果は、読んだ時点で未設定と同じ
        let json = #"{"id":"c1","type":"video","start":0,"duration":5,"screenText":{"lines":[]}}"#
        let clip = try JSONDecoder().decode(Clip.self, from: Data(json.utf8))
        XCTAssertNil(clip.screenText)
    }
}

final class ScreenTextDetectionWave7ReviewTests: XCTestCase {
    private func line(_ t: String, x: Double, y: Double, w: Double = 0.05, h: Double = 0.05) -> ScreenTextLine {
        ScreenTextLine(text: t, confidence: 0.9, rect: TrackRect(x: x, y: y, w: w, h: h), t: 0)
    }

    func testVerticalReadingOrderIsRightToLeftTopToBottom() {
        let ls = [line("左2", x: 0.2, y: 0.4), line("右1", x: 0.8, y: 0.1), line("左1", x: 0.2, y: 0.1), line("右2", x: 0.8, y: 0.4)]
        XCTAssertEqual(ScreenTextDetection.sortedForReading(ls, vertical: true).map(\.text), ["右1", "右2", "左1", "左2"])
        XCTAssertEqual(ScreenTextDetection.joinedText(ls, separator: "|", vertical: true), "右1|右2|左1|左2")
    }

    func testDefaultThresholdDropsLowConfidence() {
        var low = line("x", x: 0, y: 0); low.confidence = 0.2
        XCTAssertEqual(ScreenTextDetection.filter([low, line("y", x: 0, y: 0)]).map(\.text), ["y"])
    }

    func testUnreadableLinesAreKeptAsExtraOnClip() throws {
        let json = #"{"id":"c1","type":"video","start":0,"duration":1,"screenText":{"lines":"oops","language":"ja"}}"#
        let c = try JSONDecoder().decode(Clip.self, from: Data(json.utf8))
        XCTAssertNil(c.screenText)
        let out = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
        XCTAssertTrue(out.contains("oops"))
        // 空の結果は書かない
        let empty = #"{"id":"c1","type":"video","start":0,"duration":1,"screenText":{"lines":[]}}"#
        let c2 = try JSONDecoder().decode(Clip.self, from: Data(empty.utf8))
        XCTAssertFalse(String(data: try JSONEncoder().encode(c2), encoding: .utf8)!.contains("screenText"))
    }
}
