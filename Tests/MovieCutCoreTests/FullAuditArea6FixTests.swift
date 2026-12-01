import XCTest
@testable import MovieCutCore

/// 全体精査 領域6の確定バグ（A6-B1〜B3）の回帰テスト（統括の仮コード）。
final class FullAuditArea6FixTests: XCTestCase {

    /// B1：Prproj の tick 差があふれても落ちない。
    func testPrprojTickDiffOverflow() {
        XCTAssertEqual(PrprojImporter.tickDiff(10, 3), 7)
        XCTAssertEqual(PrprojImporter.tickDiff(Int64.max, -1), Int64.max)
        XCTAssertEqual(PrprojImporter.tickDiff(Int64.min, 1), Int64.min)
    }

    /// B2・B3：細工した FCP XML（巨大な start＋duration、巨大な画面、fps=1000000）でも落ちず、範囲内に収まる。
    func testFcpXmlCraftedInputIsSanitized() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <xmeml version="4">
          <project>
            <name>evil</name>
            <children>
              <sequence>
                <name>seq</name>
                <duration>100</duration>
                <rate><timebase>1000000</timebase><ntsc>FALSE</ntsc></rate>
                <media>
                  <video>
                    <format>
                      <samplecharacteristics>
                        <width>100000</width><height>100000</height>
                        <rate><timebase>1000000</timebase><ntsc>FALSE</ntsc></rate>
                      </samplecharacteristics>
                    </format>
                    <track>
                      <clipitem id="c1">
                        <name>a.mp4</name>
                        <duration>10000</duration>
                        <rate><timebase>1000000</timebase><ntsc>FALSE</ntsc></rate>
                        <start>9223372036854775000</start>
                        <in>0</in><out>10000</out>
                        <file id="f1"><name>a.mp4</name><pathurl>file://localhost/media/a.mp4</pathurl><duration>20000</duration></file>
                      </clipitem>
                    </track>
                  </video>
                </media>
              </sequence>
            </children>
          </project>
        </xmeml>
        """
        let out = try FcpXmlImporter.parse(xml: xml)
        let q = out.project
        XCTAssertLessThanOrEqual(q.fps, 240, "fps は範囲内に収まる")
        XCTAssertLessThanOrEqual(q.width, 16384, "画面幅は範囲内に収まる")
        XCTAssertLessThanOrEqual(q.height, 16384, "画面高さは範囲内に収まる")
        for t in q.tracks {
            for c in t.clips {
                XCTAssertTrue(c.start.isFinite && c.duration.isFinite && c.offset.isFinite, "時刻は有限")
                XCTAssertLessThanOrEqual(abs(c.start), 360000 + 1, "開始は上限内に収まる")
                XCTAssertLessThanOrEqual(c.duration, 360000 + 1, "長さは上限内に収まる")
            }
        }
    }
}

extension FullAuditArea6FixTests {
    /// B1：FrameRect が Int の端でも落ちない（Prproj の画面サイズ）。
    func testPrprojTickDiffExtremesDontCrash() {
        XCTAssertEqual(PrprojImporter.tickDiff(Int64.max, Int64.min), Int64.max)
        XCTAssertEqual(PrprojImporter.tickDiff(Int64.min, Int64.max), Int64.min)
    }

    /// B3：NaN の scale / 巨大値は sanitizeLoaded で収まる。
    func testSanitizeLoadedClampsNonFinite() throws {
        var c = Clip(); c.scale = .nan; c.start = 1e12; c.duration = 1e12
        var p = Project(); p.width = Int.max; p.height = 0
        var tr = Track(); tr.clips = [c]; p.tracks = [tr]
        try p.sanitizeLoaded()
        XCTAssertLessThanOrEqual(p.width, 16384); XCTAssertGreaterThanOrEqual(p.height, 1)
        let q = p.tracks[0].clips[0]
        XCTAssertTrue(q.scale == nil || q.scale!.isFinite)
        XCTAssertLessThanOrEqual(q.start, 360000)
    }
}
