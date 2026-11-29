import XCTest
import AVFoundation
@testable import MovieCutCore

/// X3: H.264 / HEVC のコンテナ選択(MP4 / MOV)。設定の往復・計画・プリセットとの優先関係・実書き出しの中身。
final class OutputContainerTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("container-tests-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func project(codec: String = "h264", container: OutputContainer = .mp4) -> Project {
        var p = Project.new()
        p.width = 320; p.height = 180; p.fps = 30; p.codec = codec; p.container = container
        var t = Clip(); t.type = .text; t.text = "A"; t.start = 0; t.duration = 1; t.fontSize = 60; t.x = 0.5; t.y = 0.5
        p.tracks[4].clips.append(t)
        return p
    }

    func testDefaultIsMP4AndNotWrittenToFile() throws {
        XCTAssertEqual(Project.new().container, .mp4)
        let data = try JSONEncoder().encode(Project.new())
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(obj["container"], "既定のときは従来のファイルと同じ(キーを書かない)")
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertEqual(back.container, .mp4)
    }

    func testMovSurvivesSaveAndLoad() throws {
        let p = project(codec: "hevc", container: .mov)
        let url = tmp.appendingPathComponent("a.mcpjc")
        try p.save(to: url)
        let back = try Project.load(from: url)
        XCTAssertEqual(back.container, .mov)
        XCTAssertEqual(back.codec, "hevc")
        XCTAssertEqual(back, p)
        // 未知の値は既定の MP4 に倒す
        XCTAssertEqual(OutputContainer(stored: "mkv"), .mp4)
        XCTAssertEqual(OutputContainer(stored: nil), .mp4)
        XCTAssertEqual(OutputContainer(stored: "MOV"), .mov)
    }

    func testPlanCarriesContainerAndProResIsAlwaysMov() {
        XCTAssertEqual(OutputPlan.make(width: 1920, height: 1080, codec: "h264").container, .mp4)
        let mov = OutputPlan.make(width: 1920, height: 1080, codec: "hevc", container: .mov)
        XCTAssertEqual(mov.container, .mov); XCTAssertEqual(mov.fileExtension, "mov")
        // H.264 → HEVC の自動切り替えでもコンテナは保たれる
        let big = OutputPlan.make(width: 8192, height: 4320, codec: "h264", container: .mov)
        XCTAssertTrue(big.usesFallbackCodec); XCTAssertEqual(big.container, .mov)
        // ProRes は指定にかかわらず .mov
        XCTAssertEqual(OutputPlan.make(width: 1920, height: 1080, codec: OutputPlan.proRes422, container: .mp4).container, .mov)
        XCTAssertEqual(OutputPlan.fileExtension(forCodec: OutputPlan.proRes4444), "mov")
        XCTAssertEqual(OutputPlan.fileExtension(forCodec: "h264"), "mp4", "従来の呼び方は変わらない")
        XCTAssertEqual(OutputPlan.fileExtension(forCodec: "h264", container: .mov), "mov")
        XCTAssertEqual(Exporter(project: project(container: .mov), assets: RenderAssets()).plan.container, .mov)
    }

    /// プリセット(組み込み・保存したもの)が優先: プロジェクトが MOV でもプリセットを当てると MP4、提案名も .mp4。
    func testPresetWinsOverProjectContainer() {
        let p = project(container: .mov)
        for preset in ExportPreset.allCases where !preset.isAudioOnly {
            let applied = preset.spec.apply(to: p)
            XCTAssertEqual(applied.container, .mp4, "\(preset) は MP4")
            XCTAssertTrue(preset.spec.suggestedFileName(documentName: "d").hasSuffix(".mp4"))
        }
        let custom = ExportSpec(name: "c", stem: "c", width: 1280, height: 720, codec: "h264")
        XCTAssertEqual(custom.apply(to: p).container, .mp4)
        // 音声のみはプロジェクトを変えない
        XCTAssertEqual(ExportPreset.audio.spec.apply(to: p).container, .mov)
        // 自動書き出しの既定の出力先はコンテナに追随
        let url = AutomationExport.defaultOutputURL(projectURL: tmp.appendingPathComponent("p.mcpjc"), preset: nil, spec: nil, codec: "h264", container: .mov)
        XCTAssertEqual(url.pathExtension, "mov")
    }

    /// 実書き出し: MOV を選ぶと QuickTime(ftyp "qt  ")で、MP4 は ISO 系のブランド。どちらも映像は H.264 で読める。
    func testExportWritesChosenContainer() async throws {
        for (container, ext) in [(OutputContainer.mov, "mov"), (.mp4, "mp4")] {
            let out = tmp.appendingPathComponent("out.\(ext)")
            try await Exporter(project: project(container: container), assets: RenderAssets()).export(to: out)
            let head = try Data(contentsOf: out).prefix(12)
            XCTAssertEqual(String(decoding: head.dropFirst(4).prefix(4), as: UTF8.self), "ftyp")
            let brand = String(decoding: head.dropFirst(8).prefix(4), as: UTF8.self)
            if container == .mov { XCTAssertEqual(brand, "qt  ") } else { XCTAssertNotEqual(brand, "qt  ") }
            let asset = AVURLAsset(url: out)
            let vt = try await asset.loadTracks(withMediaType: .video)
            let fd = try await XCTUnwrap(vt.first).load(.formatDescriptions)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(fd[0]), kCMVideoCodecType_H264)
            let d = try await asset.load(.duration).seconds
            XCTAssertEqual(d, 1, accuracy: 0.1)
        }
    }

    private func brand(of url: URL) throws -> String {
        let head = try Data(contentsOf: url).prefix(12)
        return String(decoding: head.dropFirst(8).prefix(4), as: UTF8.self)
    }

    /// 出力先を明示したら、コンテナは拡張子に合わせる(プロジェクトが mov でも `out.mp4` なら MP4、`out.mov` なら QuickTime)。
    /// CLI(`--container` なし)と Automation が通る経路。以前は .mp4 名のまま中身が QuickTime になっていた。
    func testAutomationExplicitOutputFollowsExtension() async throws {
        let proj = tmp.appendingPathComponent("p.mcpjc")
        try project(container: .mov).save(to: proj)
        for (ext, isQT) in [("mp4", false), ("mov", true)] {
            let out = tmp.appendingPathComponent("auto-out.\(ext)")
            try await AutomationExport.run(.init(projectPath: proj.path, outputPath: out.path))
            let b = try brand(of: out)
            if isQT { XCTAssertEqual(b, "qt  ") } else { XCTAssertNotEqual(b, "qt  ", ".mp4 名なのに QuickTime の中身") }
        }
    }

    /// CLI が通る `ExportJob.run`: フラグありなら拡張子に従い、なしなら従来どおりプロジェクトのコンテナ(`--container` 明示時)。
    /// ProRes は拡張子にかかわらず MOV のまま。
    func testExportJobContainerFollowsExtensionOnlyWhenAsked() async throws {
        let mov = project(container: .mov)
        let a = tmp.appendingPathComponent("a.mp4")
        try await ExportJob.run(project: mov, preset: nil, to: a, containerFollowsOutputExtension: true)
        XCTAssertNotEqual(try brand(of: a), "qt  ")
        let b = tmp.appendingPathComponent("b.mp4")
        try await ExportJob.run(project: mov, preset: nil, to: b)
        XCTAssertEqual(try brand(of: b), "qt  ", "--container mov の明示(フラグなし)はプロジェクトの指定どおり")
        let c = tmp.appendingPathComponent("c.mov")
        try await ExportJob.run(project: project(container: .mp4), preset: nil, to: c, containerFollowsOutputExtension: true)
        XCTAssertEqual(try brand(of: c), "qt  ")
        XCTAssertEqual(OutputPlan.container(forOutputURL: URL(fileURLWithPath: "/x/o.MP4"), codec: "hevc", fallback: .mov), .mp4)
        XCTAssertEqual(OutputPlan.container(forOutputURL: URL(fileURLWithPath: "/x/o.mp4"), codec: "prores422", fallback: .mp4), .mov)
        XCTAssertEqual(OutputPlan.container(forOutputURL: URL(fileURLWithPath: "/x/o.bin"), codec: "h264", fallback: .mov), .mov)
    }

    /// 中間ファイル(`intermediate.mp4`)はプロジェクトが mov でも MP4 で書く(FFmpeg 経路)。
    func testFFmpegIntermediateProjectIsMP4() {
        let p = project(codec: "hevc", container: .mov)
        let inter = FFmpegVideoExporter.intermediateProject(from: p, dnxProfile: nil)
        XCTAssertEqual(inter.codec, "h264"); XCTAssertEqual(inter.container, .mp4)
        // DNxHR の中間は ProRes(コンテナ指定にかかわらず MOV)
        let dnx = FFmpegVideoExporter.intermediateProject(from: p, dnxProfile: .finishing444)
        XCTAssertEqual(OutputPlan.make(width: 320, height: 180, codec: dnx.codec, container: dnx.container).container, .mov)
    }
}
