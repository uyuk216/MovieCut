import XCTest
@testable import MovieCutCore

/// 他社形式の振り分け(拡張子の判定・データ/ファイルからの取り込み・異常系)と、YMM4 の変換レポート要約。
final class ForeignProjectImportTests: XCTestCase {
    private func fixtureData(_ name: String, _ ext: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private let fcpXml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE xmeml>
    <xmeml version="4">
      <sequence>
        <name>S</name>
        <duration>25</duration>
        <rate><timebase>25</timebase><ntsc>FALSE</ntsc></rate>
        <media>
          <video>
            <format><samplecharacteristics><width>640</width><height>360</height></samplecharacteristics></format>
            <track>
              <clipitem>
                <name>a.mp4</name>
                <start>0</start><end>25</end><in>0</in><out>25</out>
                <file id="f1"><name>a.mp4</name><pathurl>file://localhost/m/a.mp4</pathurl><duration>100</duration></file>
              </clipitem>
            </track>
          </video>
        </media>
      </sequence>
    </xmeml>
    """

    private let otioText = """
    {"OTIO_SCHEMA":"Timeline.1","name":"ext","tracks":{"OTIO_SCHEMA":"Stack.1","children":[
     {"OTIO_SCHEMA":"Track.1","kind":"Video","children":[
      {"OTIO_SCHEMA":"Clip.1","name":"c1","source_range":{"OTIO_SCHEMA":"TimeRange.1","start_time":{"OTIO_SCHEMA":"RationalTime.1","rate":24,"value":24},"duration":{"OTIO_SCHEMA":"RationalTime.1","rate":24,"value":48}},
       "media_reference":{"OTIO_SCHEMA":"ExternalReference.1","target_url":"file:///tmp/a%20b.mov"}}]}]}}
    """

    // MARK: detect

    func testDetectByExtension() {
        XCTAssertEqual(ForeignProjectFormat.detect(fileExtension: "xml"), .fcpXML)
        XCTAssertEqual(ForeignProjectFormat.detect(fileExtension: "prproj"), .premiere)
        XCTAssertEqual(ForeignProjectFormat.detect(fileExtension: "otio"), .otio)
        XCTAssertEqual(ForeignProjectFormat.detect(fileExtension: "ymmp"), .ymmp)
        XCTAssertEqual(ForeignProjectFormat.detect(fileExtension: "edl"), .edl)
        XCTAssertEqual(ForeignProjectFormat.detect(fileExtension: "exo"), .exo)
    }

    func testDetectIgnoresCase() {
        XCTAssertEqual(ForeignProjectFormat.detect(fileExtension: "PRPROJ"), .premiere)
        XCTAssertEqual(ForeignProjectFormat.detect(fileExtension: "Xml"), .fcpXML)
        XCTAssertEqual(ForeignProjectFormat.detect(fileExtension: "YMMP"), .ymmp)
    }

    func testDetectRejectsUnknown() {
        XCTAssertNil(ForeignProjectFormat.detect(fileExtension: "mp4"))
        XCTAssertNil(ForeignProjectFormat.detect(fileExtension: "mcpjc"))
        XCTAssertNil(ForeignProjectFormat.detect(fileExtension: ""))
    }

    // MARK: importData

    func testImportDataYmmp() throws {
        let out = try ForeignProjectImporter.importData(fixtureData("ymmp-basic", "ymmp"), format: .ymmp)
        XCTAssertEqual(out.format, .ymmp)
        XCTAssertFalse(out.project.allClips.isEmpty)
        XCTAssertFalse(out.summaryLines.isEmpty)
    }

    func testImportDataPrproj() throws {
        let out = try ForeignProjectImporter.importData(fixtureData("prproj-basic", "prproj"), format: .premiere)
        XCTAssertEqual(out.format, .premiere)
        XCTAssertFalse(out.project.allClips.isEmpty)
        XCTAssertFalse(out.summaryLines.isEmpty)
    }

    func testImportDataFcpXml() throws {
        let out = try ForeignProjectImporter.importData(Data(fcpXml.utf8), format: .fcpXML)
        XCTAssertEqual(out.format, .fcpXML)
        XCTAssertEqual(out.project.allClips.count, 1)
        XCTAssertFalse(out.summaryLines.isEmpty)
    }

    func testImportDataOtio() throws {
        let out = try ForeignProjectImporter.importData(Data(otioText.utf8), format: .otio)
        XCTAssertEqual(out.format, .otio)
        XCTAssertEqual(out.project.allClips.count, 1)
        XCTAssertFalse(out.summaryLines.isEmpty)
    }

    func testImportDataEdl() throws {
        let text = """
        TITLE: 経由テスト
        FCM: NON-DROP FRAME

        001  REEL1    V     C        00:00:01:00 00:00:03:00 00:00:00:00 00:00:02:00
        * SOURCE FILE: /media/first.mp4
        """
        let out = try ForeignProjectImporter.importData(Data(text.utf8), format: .edl)
        XCTAssertEqual(out.format, .edl)
        XCTAssertEqual(out.project.allClips.count, 1)
        XCTAssertFalse(out.summaryLines.isEmpty)
    }

    func testImportDataExo() throws {
        var p = Project.new()
        var img = Clip(); img.type = .image; img.src = "/素材/背景.png"; img.start = 0; img.duration = 2
        p.tracks[0].clips = [img]
        let exported = ExoExporter.export(project: p)
        let out = try ForeignProjectImporter.importData(exported.data, format: .exo)
        XCTAssertEqual(out.format, .exo)
        XCTAssertEqual(out.project.allClips.count, 1)
        XCTAssertFalse(out.summaryLines.isEmpty)
    }

    // MARK: importFile

    private func withTempFile(_ name: String, _ data: Data, _ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fpi-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        try body(url)
    }

    func testImportFileYmmpAndPrproj() throws {
        try withTempFile("a.ymmp", fixtureData("ymmp-basic", "ymmp")) { url in
            let out = try ForeignProjectImporter.importFile(at: url)
            XCTAssertEqual(out.format, .ymmp)
            XCTAssertFalse(out.project.allClips.isEmpty)
        }
        try withTempFile("a.prproj", fixtureData("prproj-basic", "prproj")) { url in
            let out = try ForeignProjectImporter.importFile(at: url)
            XCTAssertEqual(out.format, .premiere)
            XCTAssertFalse(out.project.allClips.isEmpty)
        }
    }

    func testImportFileEdlAndExo() throws {
        let edl = """
        TITLE: 経由テスト
        FCM: NON-DROP FRAME

        001  REEL1    V     C        00:00:01:00 00:00:03:00 00:00:00:00 00:00:02:00
        * SOURCE FILE: /media/first.mp4
        """
        try withTempFile("a.edl", Data(edl.utf8)) { url in
            let out = try ForeignProjectImporter.importFile(at: url)
            XCTAssertEqual(out.format, .edl)
            XCTAssertEqual(out.project.allClips.count, 1)
            XCTAssertFalse(out.summaryLines.isEmpty)
        }
        let exo = """
        [exedit]
        width=640
        height=360
        rate=30
        scale=1
        length=30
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
        """
        let exoData = try XCTUnwrap(exo.data(using: .shiftJIS))
        try withTempFile("a.exo", exoData) { url in
            let out = try ForeignProjectImporter.importFile(at: url)
            XCTAssertEqual(out.format, .exo)
            XCTAssertEqual(out.project.allClips.count, 1)
            XCTAssertFalse(out.summaryLines.isEmpty)
        }
    }

    // MARK: 異常系

    func testNonXmemlXmlThrows() {
        let fcp = Data("<?xml version=\"1.0\"?><fcpxml version=\"1.10\"><resources/></fcpxml>".utf8)
        XCTAssertThrowsError(try ForeignProjectImporter.importData(fcp, format: .fcpXML))
    }

    func testYmm3StyleXmlAsYmmpThrows() {
        XCTAssertThrowsError(try ForeignProjectImporter.importData(Data("<?xml version=\"1.0\"?><Project/>".utf8), format: .ymmp))
    }

    func testUnknownExtensionThrows() throws {
        try withTempFile("a.mp4", Data("x".utf8)) { url in
            XCTAssertThrowsError(try ForeignProjectImporter.importFile(at: url)) { error in
                guard case ForeignProjectImporter.ImportError.unsupportedExtension(let ext) = error else {
                    return XCTFail("想定外のエラー: \(error)")
                }
                XCTAssertEqual(ext, "mp4")
                XCTAssertTrue(error.localizedDescription.contains("mp4"))
            }
        }
    }

    // MARK: YmmpImporter.Report の要約

    func testYmmpReportSummaryStartsWithCount() throws {
        let out = try YmmpImporter.convert(data: fixtureData("ymmp-basic", "ymmp"))
        XCTAssertTrue(out.report.summaryLines.first?.hasPrefix("読み込み:") ?? false)
    }

    func testYmmpReportHasLossWhenSkipped() {
        var r = YmmpImporter.Report()
        XCTAssertFalse(r.hasLoss)
        r.skipped = [.init(typeName: "TachieItem", label: "立ち絵", reason: "未対応")]
        XCTAssertTrue(r.hasLoss)
        XCTAssertTrue(r.summaryLines.contains { $0.contains("TachieItem") && $0.contains("立ち絵") })
        var e = YmmpImporter.Report()
        e.droppedEffectCount = 2
        XCTAssertTrue(e.hasLoss)
        XCTAssertTrue(e.summaryLines.contains { $0.contains("2") && $0.contains("エフェクト") })
        var k = YmmpImporter.Report()
        k.droppedKeyframeItemCount = 1
        XCTAssertTrue(k.hasLoss)
    }
}
