import XCTest
@testable import MovieCutCore

/// exo(AviUtl 拡張編集)読み込みの検証。書き出し(ExoExporter)との往復と、
/// 実 AviUtl 風サンプル(アニメーション値・エフェクト付き)での変換可否の切り分けを確かめる。
final class ExoImportTests: XCTestCase {

    // MARK: 書き出しとの往復

    func testRoundTrip() throws {
        var p = Project.new()
        p.width = 320; p.height = 180; p.fps = 30
        var img = Clip(); img.type = .image; img.src = "/素材/背景.png"; img.start = 0; img.duration = 2
        img.x = 0.25; img.y = 0.5; img.scale = 1.5; img.opacity = 0.8; img.rotation = 10
        var aud = Clip(); aud.type = .audio; aud.src = "/素材/bgm.wav"; aud.start = 0; aud.duration = 2; aud.volume = 0.5; aud.pan = -0.5
        var txt = Clip(); txt.type = .text; txt.text = "こんにちは"; txt.start = 1; txt.duration = 1.5
        txt.fontSize = 48; txt.color = "#FF0000"; txt.x = 0.5; txt.y = 0.8
        var vid = Clip(); vid.type = .video; vid.src = "/素材/movie.mp4"; vid.start = 0; vid.duration = 2
        vid.offset = 1.5; vid.speed = 2; vid.x = 0.5; vid.y = 0.5
        p.tracks[0].clips = [img]
        p.tracks[1].clips = [aud]
        p.tracks[2].clips = [txt]
        p.tracks[3].clips = [vid]

        let exported = ExoExporter.export(project: p)
        let out = try ExoImporter.parse(data: exported.data)
        XCTAssertEqual(out.project.width, 320)
        XCTAssertEqual(out.project.height, 180)
        XCTAssertEqual(out.project.fps, 30)
        XCTAssertEqual(out.project.tracks.count, 4)
        XCTAssertFalse(out.report.hasLoss, "\(out.report.summaryLines)")
        XCTAssertEqual(out.report.convertedCount, 4)

        let i = out.project.tracks[0].clips[0]
        XCTAssertEqual(i.type, .image)
        XCTAssertEqual(i.src, "/素材/背景.png")
        XCTAssertEqual(i.start, 0, accuracy: 1e-9)
        XCTAssertEqual(i.duration, 2, accuracy: 1e-9)
        XCTAssertEqual(i.x ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(i.y ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertEqual(i.scale ?? 0, 1.5, accuracy: 1e-9)
        XCTAssertEqual(i.opacity ?? 0, 0.8, accuracy: 1e-9)
        XCTAssertEqual(i.rotation ?? 0, 10, accuracy: 1e-9)

        let a = out.project.tracks[1].clips[0]
        XCTAssertEqual(a.type, .audio)
        XCTAssertEqual(a.volume ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertEqual(a.pan ?? 0, -0.5, accuracy: 1e-9)

        let t = out.project.tracks[2].clips[0]
        XCTAssertEqual(t.type, .text)
        XCTAssertEqual(t.text, "こんにちは")
        XCTAssertEqual(t.start, 1, accuracy: 1e-9)
        XCTAssertEqual(t.duration, 1.5, accuracy: 1e-9)
        XCTAssertEqual(t.fontSize ?? 0, 48, accuracy: 1e-9)
        XCTAssertEqual(t.color, "#ff0000")
        XCTAssertEqual(t.y ?? 0, 0.8, accuracy: 1e-9)

        let v = out.project.tracks[3].clips[0]
        XCTAssertEqual(v.type, .video)
        XCTAssertEqual(v.offset, 1.5, accuracy: 1e-9)
        XCTAssertEqual(v.speed ?? 0, 2, accuracy: 1e-9)

        XCTAssertEqual(Set(out.project.mediaPool), Set(["/素材/背景.png", "/素材/bgm.wav", "/素材/movie.mp4"]))
    }

    // MARK: 実 AviUtl 風サンプル

    func testAviUtlStyleSample() throws {
        let hex = ExoExporter.hexText("テスト")
        let text = """
        [exedit]
        width=640
        height=360
        rate=30
        scale=1
        length=90
        audio_rate=44100
        audio_ch=2
        [0]
        start=1
        end=30
        layer=1
        overlay=1
        camera=0
        [0.0]
        _name=画像ファイル
        file=C:\\素材\\bg.png
        [0.1]
        _name=標準描画
        X=0
        Y=0
        Z=0
        拡大率=100
        透明度=0
        回転=0
        blend=0
        [0.2]
        _name=ぼかし
        範囲=5
        [1]
        start=31
        end=90
        layer=2
        overlay=1
        camera=1
        [1.0]
        _name=テキスト
        サイズ=40
        表示速度=0
        自動スクロール=0
        B=1
        I=0
        type=0
        align=0
        color=00ff00
        font=MS UI Gothic
        テキスト=\(hex)
        [1.1]
        _name=標準描画
        X=-160,160,1
        Y=0
        Z=0
        拡大率=100
        透明度=0
        回転=0
        blend=0
        [2]
        start=1
        end=30
        layer=3
        overlay=1
        camera=0
        [2.0]
        _name=図形
        タイプ=四角形
        """
        let data = try XCTUnwrap(text.data(using: .shiftJIS))
        let out = try ExoImporter.parse(data: data)
        XCTAssertEqual(out.project.width, 640)
        XCTAssertEqual(out.project.height, 360)
        XCTAssertEqual(out.project.fps, 30)
        // 変換できたのはレイヤー 1・2 まで(図形のレイヤー 3 はトラックを作らない)。
        XCTAssertEqual(out.project.tracks.count, 2)

        let img = out.project.tracks[0].clips[0]
        XCTAssertEqual(img.type, .image)
        XCTAssertEqual(img.src, "C:\\素材\\bg.png")
        XCTAssertEqual(img.start, 0, accuracy: 1e-9)
        XCTAssertEqual(img.duration, 1, accuracy: 1e-9)

        let txt = out.project.tracks[1].clips[0]
        XCTAssertEqual(txt.type, .text)
        XCTAssertEqual(txt.text, "テスト")
        XCTAssertEqual(txt.start, 1, accuracy: 1e-9)
        XCTAssertEqual(txt.duration, 2, accuracy: 1e-9)
        XCTAssertEqual(txt.fontSize ?? 0, 40, accuracy: 1e-9)
        XCTAssertEqual(txt.color, "#00ff00")
        XCTAssertEqual(txt.font, "MS UI Gothic")
        XCTAssertEqual(txt.textStyle?.bold, true)
        XCTAssertEqual(txt.x ?? 0, 0.25, accuracy: 1e-9, "アニメーション値は先頭(-160)だけを使う")

        // 変換できないものはレポートに理由つきで残る。
        XCTAssertTrue(out.report.unsupported.contains { $0.element == "ぼかし" && $0.reason.contains("AviUtl のエフェクトは変換できないため") },
                      "\(out.report.unsupported)")
        XCTAssertTrue(out.report.unsupported.contains { $0.element == "図形" })
        XCTAssertTrue(out.report.droppedFeatures.contains { $0.feature == "アニメーション（値の変化）" })
        XCTAssertTrue(out.report.notes.contains { $0.contains("カメラ対象") }, "\(out.report.notes)")
        XCTAssertTrue(out.report.hasLoss)
        XCTAssertEqual(out.report.convertedCounts["image"], 1)
        XCTAssertEqual(out.report.convertedCounts["text"], 1)
    }

    func testNotExoThrows() {
        XCTAssertThrowsError(try ExoImporter.parse(data: Data("hello".utf8))) { e in
            XCTAssertEqual(e as? ExoImporter.ImportError, .notExo)
        }
    }

    func testObjectWithoutFileIsUnsupported() throws {
        let text = """
        [exedit]
        width=640
        height=360
        rate=30
        scale=1
        [0]
        start=1
        end=30
        layer=1
        [0.0]
        _name=動画ファイル
        file=
        """
        let out = try ExoImporter.parse(text: text)
        XCTAssertEqual(out.report.convertedCount, 0)
        XCTAssertTrue(out.report.unsupported.contains { $0.reason.contains("素材パス(file)が無いため") })
    }

    /// A1-2 回帰: フレーム番号が Int の端に近いと `end - start` / `start - 1` が溢れてトラップする。範囲外は読み飛ばす。
    func testExtremeFrameNumbersAreRejectedWithoutOverflow() throws {
        let text = """
        [exedit]
        width=640
        height=360
        rate=30
        scale=1
        [0]
        start=-9000000000000000000
        end=9000000000000000000
        layer=1
        [0.0]
        _name=動画ファイル
        file=a.mp4
        """
        let out = try ExoImporter.parse(text: text)
        XCTAssertEqual(out.report.convertedCount, 0)
        XCTAssertTrue(out.report.unsupported.contains { $0.reason.contains("フレーム番号が不正なため") })
    }
}
