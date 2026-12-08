import Foundation
import MovieCutCore
import ImageIO
import AVFoundation
import UniformTypeIdentifiers
import CoreText

/// fail() が exit する前に走らせる後始末(音声エンジンなど外部プロセスを止める)。defer は exit(1) では走らない。
nonisolated(unsafe) var exitCleanups: [() -> Void] = []

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    let cleanups = exitCleanups
    exitCleanups = []
    for c in cleanups { c() }
    exit(1)
}

let args = Array(CommandLine.arguments.dropFirst())

func optValue(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

/// --size WxH(アプリのシートと同じ検証と日本語のメッセージ)。
func parseSize(_ s: String) -> (Int, Int) {
    switch ResolutionInput.parseAndValidate(s) {
    case .success(let sz): return (sz.width, sz.height)
    case .failure(let e): fail(e.message)
    }
}

/// --fps 29.97 / 12.5 / 30000/1001(アプリのシートと同じ検証と日本語のメッセージ)。
func parseFps(_ s: String) -> Double {
    switch FrameRateInput.parse(s) {
    case .success(let v): return v
    case .failure(let e): fail("--fps: " + e.message)
    }
}

/// 書き出して、進み具合(約10%ごと)を stderr、最後に コマ数・秒・実時間比 を stdout に出す。
func runExport(_ p: Project, to url: URL, preset: ExportPreset? = nil, spec: ExportSpec? = nil, bitrateMbps: Double? = nil, range: ExportRange? = nil, loudness: LoudnessNormalizationSettings = .disabled, subtitleEmbed: SubtitleEmbedSettings = .disabled, containerFollowsOutputExtension: Bool = false) async throws {
    let chosen = spec ?? preset?.spec
    let audioOnly = chosen?.audioOnly ?? false
    let resolved = chosen?.apply(to: p) ?? p
    let frames = audioOnly ? 0 : Exporter(project: resolved, assets: RenderAssets(), range: range).totalFrames
    if !audioOnly {
        let plan = Exporter(project: resolved, assets: RenderAssets()).plan
        if let b = bitrateMbps ?? chosen?.bitrateMbps { print(String(format: "bitrate: %.1f Mbps(指定)", b)) }
        print("plan: \(plan.width)x\(plan.height) \(plan.codec)\(plan.usesFallbackCodec ? " (H.264 では書けないので HEVC に切り替え)" : "") fps=\(FrameRate.label(resolved.fps)) (\(resolved.frameRate.num)/\(resolved.frameRate.den))")
        if let w = OutputPlan.heavyWarning(width: plan.width, height: plan.height, fps: resolved.fps) { print("caution: " + w) }
    }
    var nextMark = 0.1
    let t0 = Date()
    try await ExportJob.run(project: p, preset: preset, spec: spec, bitrateMbps: bitrateMbps, range: range, to: url, loudness: loudness, vst3Provider: VST3EffectProvider.standard(), subtitleEmbed: subtitleEmbed, containerFollowsOutputExtension: containerFollowsOutputExtension) { v in
        if v >= nextMark - 1e-9 {
            FileHandle.standardError.write(Data(String(format: "  %3.0f%%\n", v * 100).utf8))
            nextMark = (v * 10 + 1e-9).rounded(.down) / 10 + 0.1
        }
    }
    let wall = Date().timeIntervalSince(t0)
    let dur = range?.duration ?? p.endTime
    if let r = range { print(String(format: "range: %.3f - %.3f s (%.3f s)", r.start, r.end, r.duration)) }
    print(String(format: "wrote %@ frames=%d wall=%.2fs speed=%.2fx realtime (%.1f fps)", url.path, frames, wall, dur / max(wall, 1e-9), Double(frames) / max(wall, 1e-9)))
}
/// --range a:b(秒。`project` ならプロジェクトに保存してある範囲)。指定が無ければ nil。
func parseRange(_ p: Project) -> ExportRange? {
    guard let s = optValue("--range") else { return nil }
    if s == "project" {
        guard let r = p.exportRange else { fail("--range project: プロジェクトに書き出し範囲が設定されていません") }
        return r
    }
    switch ExportRange.parse(s, endTime: p.endTime) {
    case .success(let r): return r
    case .failure(let e): fail("--range: " + e.message)
    }
}

switch args.first {
case "info" where args.count == 2:
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        print("size: \(p.width)x\(p.height)  fps: \(FrameRate.label(p.fps))  codec: \(p.codec)  bg: \(p.bg)")
        print("characters: \(p.characters.count)  tracks: \(p.tracks.count)")
        let clips = p.allClips
        print("clips: \(clips.count)")
        for t in ClipType.known {
            print("  \(t.rawValue): \(clips.filter { $0.type == t }.count)")
        }
        let other = clips.filter { !$0.type.isKnown }.count
        if other > 0 { print("  (unknown): \(other)") }
        // 配置(ボイスクリップ): レイヤー / 開始 / 長さ / 終了 / 直前との間隔 / キャラ / セリフ
        for (ti, t) in p.tracks.enumerated() {
            var prevEnd: Double?
            for c in t.clips.sorted(by: { $0.start < $1.start }) where c.type == .voice {
                let who = p.characters.first { $0.id == c.charId }?.name ?? "?"
                let gap = prevEnd.map { String(format: "%.3f", c.start - $0) } ?? "-"
                print(String(format: "  [layer %d] start=%.3f dur=%.3f end=%.3f gap=%@ %@: %@", ti + 1, c.start, c.duration, c.start + c.duration, gap, who, c.text ?? ""))
                prevEnd = c.start + c.duration
            }
        }
    } catch { fail("読めませんでした: \(error)") }
case "project-info" where args.count == 2:
    // project-info <file>: プロジェクトの中身(クリップ・長さ・キャラ・セリフ)を JSON で出す。読み取り専用(外部の AI が中身を見る用)
    do { print(try ProjectInfo.json(try Project.load(from: URL(fileURLWithPath: args[1])))) } catch { fail("読めませんでした: \(error)") }
case "ai" where args.count >= 2 && args[1] == "script":
    // ai script --theme T [--chars キャラ1,キャラ3] [--lines 12] --provider-cmd "claude -p" [--timeout 120] [--out file] [--show-prompt]
    // 実行したときだけ 1 回問い合わせる。クラウドの鍵は扱わない。台本の行(「名前: セリフ」)を stdout か --out に出す。
    guard let theme = optValue("--theme"), !theme.trimmingCharacters(in: .whitespaces).isEmpty else { fail("--theme が必要です") }
    let names = optValue("--chars").map { $0.split(whereSeparator: { $0 == "," || $0 == "、" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } } ?? Project.new().characters.map(\.name)
    guard !names.isEmpty else { fail("--chars が空です") }
    let timeout = optValue("--timeout").flatMap(Double.init) ?? 120
    do {
        let provider: AIProvider
        if let cmd = optValue("--provider-cmd") { provider = try CommandAIProvider(commandLine: cmd, timeout: timeout) }
        else { fail("--provider-cmd \"claude -p\" が必要です") }
        let prompt = AIScriptPrompt.build(.init(theme: theme, characterNames: names, lineCount: optValue("--lines").flatMap(Int.init) ?? 12))
        if args.contains("--show-prompt") { FileHandle.standardError.write(Data(("--- 送るプロンプト ---\n" + prompt + "\n--- ここまで ---\n").utf8)) }
        let lines = try AIScriptPrompt.parse(try await provider.complete(prompt), characterNames: names)
        let text = lines.joined(separator: "\n") + "\n"
        if let out = optValue("--out") { try text.write(toFile: out, atomically: true, encoding: .utf8); print("wrote \(out) (\(lines.count) 行)") } else { print(text, terminator: "") }
    } catch { fail("AI: \(error.localizedDescription)") }
case "new" where args.count == 2:
    do { try Project.new().save(to: URL(fileURLWithPath: args[1])); print("wrote \(args[1])") }
    catch { fail("書けませんでした: \(error)") }
case "frame" where args.count >= 2:
    // frame <in.ymproj> --t <sec> --out <png> [--size WxH]
    func opt(_ name: String) -> String? { optValue(name) }
    guard let outPath = opt("--out") else { fail("--out が必要です") }
    let t = opt("--t").flatMap(Double.init) ?? 0
    do {
        var p = try Project.load(from: URL(fileURLWithPath: args[1]))
        if let s = opt("--size") {
            let sz = parseSize(s)
            p = p.scaledForResolution(newWidth: sz.0, newHeight: sz.1)
        }
        let renderer = Renderer(project: p, assets: RenderAssets())
        if let n = opt("--bench").flatMap(Int.init), n > 0 {
            // 描画時間の計測(最初の1回は暖機として除く)
            _ = renderer.renderImage(t: t)
            let t0 = Date()
            for _ in 0..<n { _ = renderer.renderImage(t: t) }
            print(String(format: "%.2f ms/frame (%d frames)", Date().timeIntervalSince(t0) * 1000 / Double(n), n))
        }
        guard let img = renderer.renderImage(t: t) else { fail("描画できませんでした") }
        let outURL = URL(fileURLWithPath: outPath)
        let fmt = StillFormat(pathExtension: outURL.pathExtension) ?? .png
        do { try StillExporter.writeImage(img, format: fmt, to: outURL) } catch { fail("\(fmt.title) を書けませんでした: \(outPath)") }
        print("wrote \(outPath) (\(p.width)x\(p.height))")
    } catch { fail("読めませんでした: \(error)") }
case "migrate" where args.count == 3:
    // migrate <旧プロジェクト> <出力>: 旧形式のキャラクターの立ち絵を、立ち絵素材 + 立ち絵クリップへ移して保存する(アプリが開くときと同じ変換)
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let m = TachieMigration.migrated(p)
        try m.save(to: URL(fileURLWithPath: args[2]))
        print("移行: 立ち絵素材 \(m.tachies.count - p.tachies.count) 件、立ち絵クリップ \(m.allClips.filter { $0.type == .tachie }.count - p.allClips.filter { $0.type == .tachie }.count) 件")
    } catch { fail("移行できませんでした: \(error)") }
case "edit" where args.count == 4:
    // edit <in.mcpjc> <commands.json> <out.mcpjc>: JSON の命令列(split/delete/move/trimLeft/trimRight/addMedia/insert/overwrite)で編集して保存する。失敗したら保存しない
    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        let n = try ScriptEditing.editFile(projectPath: args[1], commandsJSON: data, outputPath: args[3])
        print("編集: \(n) 件の命令を適用しました")
    } catch { fail("編集できませんでした: \(error)") }
case "psd-info" where args.count >= 2:
    // psd-info <file.psd>: レイヤーの一覧(グループは字下げ)。読み取り専用
    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: args[1]), options: .mappedIfSafe)
        let t0 = Date()
        let doc = try PSDParser.parse(data)
        print(String(format: "parsed in %.2fs  %dx%d depth=%d channels=%d  layers=%d (content %d)  layerError=%@  composite=%@",
                     Date().timeIntervalSince(t0), doc.width, doc.height, doc.depth, doc.channels, doc.layers.count, doc.contentLayers.count,
                     doc.layerError ?? "なし", doc.composite == nil ? "なし" : "あり"))
        var depth = 0
        for l in doc.layers.reversed() {
            if l.group == .divider { depth -= 1; continue }
            let pad = String(repeating: "  ", count: max(0, depth))
            let mark = l.group == .none ? "-" : "[\(l.group == .closedFolder ? "閉" : "開")]"
            print("\(pad)\(mark) \(l.name)  \(l.width)x\(l.height)@\(l.left),\(l.top) vis=\(l.visible) op=\(l.opacity) blend=\(l.blendKey)")
            if l.group != .none { depth += 1 }
        }
    } catch { fail("読めませんでした: \(error)") }
case "svg-info" where args.count >= 2:
    // svg-info <file.svg>: 寸法と、プロジェクト取り込み時の画像化サイズの目安(読み取り専用)
    let path = args[1]
    guard let info = SVGParser.info(atPath: path) else { fail("SVG として読み取れませんでした: \(path)") }
    let vb = info.viewBox.map { "\($0.width)x\($0.height)@\($0.x),\($0.y)" } ?? "なし"
    let size = SVGImporter.defaultPixelSize(info: info)
    print("svg  width=\(info.width.map { "\($0)" } ?? "なし") height=\(info.height.map { "\($0)" } ?? "なし") viewBox=\(vb)  rasterize-default=\(Int(size.width))x\(Int(size.height))")
case "midi-info" where args.count >= 2:
    // midi-info <file.mid>: フォーマット・テンポ・ノートの一覧(読み取り専用)
    do {
        let f = try MidiParser.parseFile(atPath: args[1])
        let division = f.ticksPerQuarter.map { "\($0) ticks/quarter" } ?? "SMPTE \(f.smpteFramesPerSecond ?? 0)fps x \(f.smpteTicksPerFrame ?? 0)"
        print("midi  format=\(f.format) tracks=\(f.trackCount) division=\(division) duration=\(String(format: "%.3f", f.duration))s notes=\(f.notes.count)")
        for t in f.tempos { print("  tempo tick=\(t.tick) \(t.microsecondsPerQuarter)us/quarter (\(String(format: "%.1f", t.bpm)) BPM)") }
        for (i, name) in f.trackNames.sorted(by: { $0.key < $1.key }) { print("  track \(i): \(name)") }
        for n in f.notes.prefix(200) {
            print("  note t=\(n.track) ch=\(n.channel) \(n.name)(\(n.pitch)) vel=\(n.velocity) start=\(String(format: "%.3f", n.start)) dur=\(String(format: "%.3f", n.duration))")
        }
        if f.notes.count > 200 { print("  … ほか \(f.notes.count - 200) 個") }
    } catch { fail("読めませんでした: \(error)") }
case "sf2-info" where args.count >= 2:
    // sf2-info <file.sf2>: SoundFont の名前・プリセット・サンプル数の一覧(読み取り専用)
    do {
        let sf = try SoundFontParser.parseFile(atPath: args[1])
        print("sf2  name=\(sf.name.isEmpty ? "(無名)" : sf.name) presets=\(sf.presets.count) samples=\(sf.sampleCount)")
        for p in sf.presets { print("  preset bank=\(p.bank) program=\(p.program) \(p.name)") }
    } catch { fail("読めませんでした: \(error)") }
case "midi-render" where args.count >= 2:
    // midi-render <file.mid> --out <file.wav> [--sf2 <file.sf2>]: MIDI を WAV に描く。
    // --sf2 を付けると SoundFont の音色、無ければ従来の簡易シンセ(アプリの取り込みと同じ経路)。
    guard let outPath = optValue("--out") else { fail("midi-render: --out <file.wav> が必要です") }
    do {
        let f = try MidiParser.parseFile(atPath: args[1])
        try MidiImporter.validate(f)
        let wav: Data
        var engine = "簡易シンセ"
        if let sf2Path = optValue("--sf2") {
            let sf = try SoundFontParser.parseFile(atPath: sf2Path)
            wav = SoundFontRenderer.renderWAV(f, soundFont: sf)
            engine = "SoundFont \((sf2Path as NSString).lastPathComponent)"
        } else {
            wav = MidiImporter.renderWAV(f)
        }
        try wav.write(to: URL(fileURLWithPath: outPath), options: .atomic)
        print("midi-render  notes=\(f.notes.count) duration=\(String(format: "%.3f", f.duration))s engine=\(engine) wrote \(outPath)")
    } catch { fail("描けませんでした: \(error)") }
case "seq-info" where args.count >= 2:
    // seq-info <フォルダ>: 連番画像の検出結果(読み取り専用)
    let found = ImageSequenceDetector.detectInFolder(URL(fileURLWithPath: args[1]))
    if found.isEmpty { print("連番画像は見つかりませんでした") }
    for s in found {
        let missing = s.missingNumbers.isEmpty ? "なし" : s.missingNumbers.map(String.init).joined(separator: ",")
        print("sequence  \(s.displayName)  \(s.directory)/\(s.prefix)*.\(s.ext) frames=\(s.frameCount) numbers=\(s.frames.first?.number ?? 0)...\(s.frames.last?.number ?? 0) missing=\(missing)")
    }
case "rig-frame" where args.count >= 2:
    // rig-frame <フォルダ|.psd> --out x.png [--mouth あ|い|う|え|お|open|closed] [--blink] [--expr 名前] [--pick 眉=2,目=5] [--height 1080] [--bench N] [--list]
    // パーツ式立ち絵を 1 枚に合成して見る(アプリのプレビュー・書き出しと同じ合成)。
    do {
        let input = URL(fileURLWithPath: args[1])
        var rig: CharacterRig
        var note = ""
        if input.pathExtension.lowercased() == "psd" {
            let doc = try PSDParser.parse(Data(contentsOf: input, options: .mappedIfSafe))
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("moviecut-rigcli-\(PSDImporter.cacheKey(path: input.path, modified: nil, size: nil))")
            let res = try RigPSDImporter.build(doc, cacheDir: dir)
            rig = res.rig; note = res.notes.joined(separator: " / ")
        } else {
            guard let rep = RigFolderImporter.scan(folder: input) else { fail("パーツの画像が見つかりませんでした") }
            rig = rep.rig; note = "\(rep.width)x\(rep.height) " + rep.notes.joined(separator: " / ") + " 未分類 \(rep.unclassified)"
        }
        print("rig: " + rig.slots.map { "\($0.name)(\($0.parts.count),active=\($0.active))" }.joined(separator: " "))
        print("blink=\(rig.blink.map(String.init) ?? "-") mouthClosed=\(rig.mouthClosed.map(String.init) ?? "-") mouthOpen=\(rig.mouthOpen.map(String.init) ?? "-")  \(note)")
        if args.contains("--list") { for s in rig.slots { print("[\(s.name)]"); for (i, p) in s.parts.enumerated() { print("  \(i): \((p as NSString).lastPathComponent)") } } }
        if let picks = optValue("--pick") {
            for kv in picks.split(separator: ",") {
                let p = kv.split(separator: "=")
                if p.count == 2, let n = Int(p[1]) { rig = RigEditing.select(rig, slot: String(p[0]), index: n) }
            }
        }
        if let roles = optValue("--roles") {
            // 例: a=16,i=23,u=7,e=17,o=18,closed=1,open=16,blink=41(口・目スロットの添字の割り当て)
            for kv in roles.split(separator: ",") {
                let p = kv.split(separator: "=")
                guard p.count == 2, let n = Int(p[1]) else { continue }
                let key = String(p[0])
                if key == "blink" { rig.blink = n }
                else if key == "closed" { rig.mouthClosed = n }
                else if key == "open" { rig.mouthOpen = n }
                else { var v = rig.vowels ?? [:]; v[key] = n; rig.vowels = v }
            }
        }
        if let e = optValue("--expr") { rig = RigEditing.applyExpression(rig, name: e) }
        var mouth: RigMouth = .unchanged
        if let m = optValue("--mouth") {
            let map: [String: String] = ["あ": "a", "い": "i", "う": "u", "え": "e", "お": "o"]
            if m == "open" { mouth = .open } else if m == "closed" { mouth = .closed } else if let k = map[m] ?? (["a","i","u","e","o"].contains(m) ? m : nil) { mouth = .vowel(k) } else { fail("--mouth は あ い う え お open closed") }
        }
        if let sheetSlot = optValue("--sheet"), let si = rig.slotIndex(sheetSlot) {
            // 開発用: スロットの全パーツを顔の拡大で並べた見本(番号つき)。--crop x,y,w,h(0〜1)
            let cr = (optValue("--crop") ?? "0.40,0.12,0.22,0.16").split(separator: ",").compactMap { Double($0) }
            guard cr.count == 4 else { fail("--crop x,y,w,h") }
            guard cr.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else { fail("--crop は 0〜1 の割合で指定してください(nan・inf・負の値・1 より大きい値は使えません)") }
            let cache = RigFrameCache(); cache.frameLimit = 2
            let cols = 8, cell = 240
            let n = rig.slots[si].parts.count
            guard n > 0 else { fail("--sheet \(sheetSlot): このスロットにはパーツがありません") }
            let rows = (n + cols - 1) / cols
            let ctx = CGContext(data: nil, width: cols * cell, height: rows * cell, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            ctx.setFillColor(CGColor(red: 0.92, green: 0.92, blue: 0.92, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: cols * cell, height: rows * cell))
            for i in 0..<n {
                var r2 = rig; r2.slots[si].active = i
                guard let full = cache.frame(paths: r2.paths(active: r2.resolvedActive()), height: 2400) else { continue }
                let rect = CGRect(x: cr[0] * Double(full.width), y: cr[1] * Double(full.height), width: cr[2] * Double(full.width), height: cr[3] * Double(full.height))
                guard let crop = full.cropping(to: rect) else { continue }
                let x = (i % cols) * cell, y = (rows - 1 - i / cols) * cell
                ctx.draw(crop, in: CGRect(x: x, y: y, width: cell, height: cell * Int(rect.height) / max(1, Int(rect.width))))
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(i)", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 22, nil), NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 0, blue: 0, alpha: 1)]))
                ctx.textPosition = CGPoint(x: x + 6, y: y + 6); CTLineDraw(line, ctx)
            }
            if let o = optValue("--out"), let img = ctx.makeImage() { try StillExporter.writeImage(img, format: .png, to: URL(fileURLWithPath: o)); print("wrote \(o)") }
            exit(0)
        }
        let active = rig.resolvedActive(expression: nil, mouth: mouth, blinking: args.contains("--blink"))
        let paths = rig.paths(active: active)
        let height = optValue("--height").flatMap(Int.init) ?? 1080
        if let n = optValue("--bench").flatMap(Int.init), n > 0 {
            // 冷たい(キャッシュなし)/ パーツだけ温かい(組み合わせが初めて)/ 温かい(合成キャッシュあり)の ms
            let cold = RigFrameCache()
            var t0 = Date(); _ = cold.frame(paths: paths, height: height)
            print(String(format: "cold  : %.1f ms (パーツ読み込み + 合成, %d 枚)", Date().timeIntervalSince(t0) * 1000, paths.count))
            let other = rig.paths(active: rig.resolvedActive(expression: nil, mouth: .vowel("a"), blinking: true))
            t0 = Date(); _ = cold.frame(paths: other, height: height)
            print(String(format: "parts-warm: %.1f ms (別の組み合わせ, 合成のみ)", Date().timeIntervalSince(t0) * 1000))
            t0 = Date(); _ = cold.frame(paths: Array(paths.reversed()), height: height)
            print(String(format: "compose-only: %.1f ms (パーツ読み込み済み・合成キャッシュなしの新しい組み合わせ)", Date().timeIntervalSince(t0) * 1000))
            t0 = Date(); for _ in 0..<n { _ = cold.frame(paths: paths, height: height) }
            print(String(format: "warm  : %.4f ms/frame (合成キャッシュ)", Date().timeIntervalSince(t0) * 1000 / Double(n)))
        }
        if let n = optValue("--bench-render").flatMap(Int.init), n > 0 {
            // 1920x1080 のフレームを Renderer で描く時間(立ち絵 1 人。プレビュー・書き出しと同じ道)。cold = パーツ読み込みから、warm = 合成キャッシュあり
            var p = Project(); p.width = 1920; p.height = 1080; p.bg = "#202020"; p.tracks = []
            var c = Character(); c.id = "bench"; c.name = "B"; c.x = 0.5; c.y = 0.5; c.scale = 1.6; c.rig = rig
            p.characters = [c]
            var t0 = Date()
            _ = Renderer(project: p, assets: RenderAssets()).renderImage(t: 0.1)
            print(String(format: "render cold : %.1f ms/frame (新しい RenderAssets で 1 枚目)", Date().timeIntervalSince(t0) * 1000))
            let assets = RenderAssets()
            let r = Renderer(project: p, assets: assets)
            _ = r.renderImage(t: 0.1)
            t0 = Date(); for _ in 0..<n { _ = r.renderImage(t: 0.1) }
            print(String(format: "render warm : %.2f ms/frame (%d frames, 合成キャッシュあり)", Date().timeIntervalSince(t0) * 1000 / Double(n), n))
            // 立ち絵なしの背景だけ(比較)
            var empty = p; empty.characters = []
            let re = Renderer(project: empty, assets: RenderAssets()); _ = re.renderImage(t: 0.1)
            t0 = Date(); for _ in 0..<n { _ = re.renderImage(t: 0.1) }
            print(String(format: "render bg-only: %.2f ms/frame (立ち絵なし)", Date().timeIntervalSince(t0) * 1000 / Double(n)))
            // 従来の 1 枚画像の立ち絵(合成済みの 1 枚を imgClosed に)
            if let composed = RigFrameCache().frame(paths: paths, height: 1080) {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("moviecut-bench-flat.png")
                try StillExporter.writeImage(composed, format: .png, to: url)
                var legacy = p; legacy.characters[0].rig = nil; legacy.characters[0].imgClosed = url.path
                let rl = Renderer(project: legacy, assets: RenderAssets()); _ = rl.renderImage(t: 0.1)
                t0 = Date(); for _ in 0..<n { _ = rl.renderImage(t: 0.1) }
                print(String(format: "render legacy1枚: %.2f ms/frame (従来の画像 1 枚の立ち絵)", Date().timeIntervalSince(t0) * 1000 / Double(n)))
            }
        }
        if let outPath = optValue("--out") {
            guard let img = RigFrameCache().frame(paths: paths, height: height) else { fail("合成できませんでした") }
            let outURL = URL(fileURLWithPath: outPath)
            try StillExporter.writeImage(img, format: StillFormat(pathExtension: outURL.pathExtension) ?? .png, to: outURL)
            print("wrote \(outPath) (\(img.width)x\(img.height))")
        }
    } catch { fail("rig-frame: \(error)") }
case "export" where args.count >= 3:
    // export <in.mcpjc> <out.mp4|out.m4a> [--loudness [--loudness-target -14]] [--embed-subtitles] [--range a:b|project] [--preset <組み込み名 または保存したプリセット名>] [--bitrate 8(Mbps)] [--size WxH] [--fps 29.97] [--codec h264|hevc|prores422|prores422hq|prores422lt|prores422proxy|prores4444] [--container mp4|mov]
    // --container は H.264 / HEVC の入れ物(既定 mp4)。ProRes は常に .mov。プリセットを当てるとプリセット側(mp4)が優先。
    // --embed-subtitles で字幕を MP4 内の字幕トラック(mov_text)として埋め込む(既定は従来どおり埋め込まない。ProRes の .mov では埋め込まない)
    // --preset はプロジェクトの写しに当てるだけ(入力ファイルは変えない)。--size / --codec は、プリセットの前に当てる。
    do {
        var p = try Project.load(from: URL(fileURLWithPath: args[1]))
        if let s = optValue("--size") { let sz = parseSize(s); p = p.scaledForResolution(newWidth: sz.0, newHeight: sz.1) }
        if let f = optValue("--fps") { p.fps = parseFps(f) }
        if let c = optValue("--codec") { guard ["h264", "hevc"].contains(c) || OutputPlan.isProRes(c) else { fail("--codec は h264 / hevc / prores422 / prores422hq / prores422lt / prores422proxy / prores4444(ProRes は .mov に書く)") }; p.codec = c }
        if let c = optValue("--container") { guard let x = OutputContainer(rawValue: c.lowercased()) else { fail("--container は mp4 か mov(MKV は AVFoundation で書けません)") }; p.container = x }
        // --container を明示したらそちらを優先(出力先の拡張子と食い違うときは注意を出す)。省略時は出力先の拡張子に合わせる。
        let containerExplicit = optValue("--container") != nil
        let outExt = URL(fileURLWithPath: args[2]).pathExtension.lowercased()
        if containerExplicit, !OutputPlan.isProRes(p.codec), ["mp4", "mov"].contains(outExt), outExt != p.container.rawValue {
            FileHandle.standardError.write(Data("注意: --container \(p.container.rawValue) を指定したので、出力先が .\(outExt) でも中身は \(p.container.title) になります\n".utf8))
        }
        if OutputPlan.isProRes(p.codec), !args[2].lowercased().hasSuffix(".mov") { FileHandle.standardError.write(Data("注意: ProRes の出力先は .mov にしてください\n".utf8)) }
        if let b = optValue("--bg") { guard b == Project.transparentBackground || parseHexColor(b) != nil else { fail("--bg は #rrggbb か transparent") }; p.bg = b }
        var preset: ExportPreset?
        var spec: ExportSpec?
        if let name = optValue("--preset") {
            // 組み込みの名前、または保存したプリセットの名前(大文字小文字は問わない)
            if let pr = ExportPreset(cliName: name) {
                preset = pr
            } else if let c = CustomExportPresetStore.load(from: CustomExportPresetStore.defaultURL()).first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                spec = c.spec
            } else {
                fail("--preset は " + ExportPreset.allCases.map(\.rawValue).joined(separator: " / ") + " か、保存したプリセット名のどれか")
            }
            if (spec?.audioOnly ?? preset?.isAudioOnly) == true, !args[2].lowercased().hasSuffix(".m4a") { FileHandle.standardError.write(Data("注意: 音声のみの出力先は .m4a にしてください\n".utf8)) }
        }
        // BZ-Mac M-3: 出力先が .m4a なのに音声のみ指定が無いと、映像入りのまま黙って書かれていた。
        // プリセット未指定なら音声のみプリセットを当て、映像を含むプリセットが明示されていたら矛盾として止める。
        if outExt == "m4a", (spec?.audioOnly ?? preset?.isAudioOnly) != true {
            if preset != nil || spec != nil {
                fail("出力先が .m4a ですが、指定されたプリセットは映像を含みます。音声のみで書き出すなら --preset audio を指定してください")
            }
            preset = .audio
            FileHandle.standardError.write(Data("注意: 出力先が .m4a なので音声のみで書き出します(--preset audio 相当)\n".utf8))
        }
        var bitrate: Double?
        if let b = optValue("--bitrate") {
            guard let v = Double(b), let ok = ExportSpec.validBitrate(v) else { fail("--bitrate は \(Int(ExportSpec.bitrateRangeMbps.lowerBound))〜\(Int(ExportSpec.bitrateRangeMbps.upperBound)) の Mbps(例 8)") }
            bitrate = ok
        }
        // --loudness で完成ミックスを目標ラウドネスへ正規化(--loudness-target <LUFS> は既定 -14、-36〜-5 に丸める)。--loudness 無しの --loudness-target は誤指定として止める。
        var loudness = LoudnessNormalizationSettings.disabled
        if args.contains("--loudness-target") {
            guard args.contains("--loudness") else { fail("--loudness-target は --loudness と一緒に指定してください") }
            // 値が無い(末尾など)ときは既定の -14 として進まず止める。optValue は他のオプションと共用なので、ここで判定する
            guard let t = optValue("--loudness-target") else { fail("--loudness-target の後に LUFS の数値を指定してください(例 --loudness-target -14)") }
            guard let v = Double(t), v.isFinite else { fail("--loudness-target は LUFS の数値(例 -14)") }
            loudness = .enabled(targetLUFS: LoudnessNormalizationSettings.clampedTarget(v))
        } else if args.contains("--loudness") {
            loudness = .youtube
        }
        let subtitleEmbed: SubtitleEmbedSettings = args.contains("--embed-subtitles") ? .japanese : .disabled
        let range = parseRange(p)
        try await runExport(p, to: URL(fileURLWithPath: args[2]), preset: preset, spec: spec, bitrateMbps: bitrate, range: range, loudness: loudness, subtitleEmbed: subtitleEmbed, containerFollowsOutputExtension: !containerExplicit)
    } catch { fail("書き出せませんでした: \(error.localizedDescription)") }
case "loudness" where args.count >= 2:
    // loudness <project> [--range a:b|project]: 書き出しと同じミックスダウンを BS.1770 で測る(読み取りのみ・自動では音量を変えない)
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        guard let r = try LoudnessAnalysis.measure(project: p, range: parseRange(p), vst3Provider: VST3EffectProvider.standard()) else { fail("音声がありません") }
        func f(_ v: Double) -> String { v.isFinite ? String(format: "%.1f", v) : "−∞" }
        print("duration: \(String(format: "%.2f", r.duration)) s")
        print("integrated: \(f(r.integrated)) LUFS")
        print("short-term max: \(f(r.shortTermMax)) LUFS")
        print("true peak: \(f(r.truePeakDb)) dBTP")
        print("sample peak: \(f(r.samplePeakDb)) dBFS")
        if let d = r.differenceToYouTube() { print("YouTube 目安(-14 LUFS)との差: \(String(format: "%+.1f", d)) dB(目安だけ。自動では音量を変えません)") }
    } catch { fail("測れませんでした: \(error.localizedDescription)") }
case "sequence" where args.count >= 2:
    // sequence <project> --out <dir> [--format png|jpeg|heic|tiff] [--name base] [--range a:b|project] [--fps 30] [--size WxH]
    guard let outPath = optValue("--out") else { fail("--out(出力先のフォルダ)が必要です") }
    let fmt: StillFormat
    if let f = optValue("--format") { guard let x = StillFormat(cliName: f) else { fail("--format は png / jpeg / heic / tiff のどれか") }; fmt = x } else { fmt = .png }
    do {
        var p = try Project.load(from: URL(fileURLWithPath: args[1]))
        if let s = optValue("--size") { let sz = parseSize(s); p = p.scaledForResolution(newWidth: sz.0, newHeight: sz.1) }
        if let f = optValue("--fps") { p.fps = parseFps(f) }
        let range = parseRange(p)
        let base = optValue("--name") ?? URL(fileURLWithPath: args[1]).deletingPathExtension().lastPathComponent
        let plan = ImageSequenceExporter.plan(project: p, range: range, base: base, format: fmt)
        print("plan: \(p.width)x\(p.height) fps=\(FrameRate.label(p.fps)) frames=\(plan.frames) \(plan.first) ... \(plan.last)")
        var nextMark = 0.1
        let t0 = Date()
        let r = try await ImageSequenceExporter.export(project: p, range: range, to: URL(fileURLWithPath: outPath), base: base, format: fmt) { v in
            if v >= nextMark - 1e-9 {
                FileHandle.standardError.write(Data(String(format: "  %3.0f%%\n", v * 100).utf8))
                nextMark = (v * 10 + 1e-9).rounded(.down) / 10 + 0.1
            }
        }
        let wall = Date().timeIntervalSince(t0)
        print(String(format: "wrote %@ files=%d wall=%.2fs (%.1f fps)", outPath, r.frameCount, wall, Double(r.frameCount) / max(wall, 1e-9)))
    } catch { fail("書き出せませんでした: \(error.localizedDescription)") }
case "gif" where args.count >= 2:
    // gif <in.mcpjc> --out <x.gif> [--fps 10] [--width 480] [--range a:b|project]
    guard let outPath = optValue("--out") else { fail("--out(出力先の .gif)が必要です") }
    var options = GIFOptions.standard
    if let f = optValue("--fps") {
        guard let v = Double(f), let fps = GIFOptions.validFPS(v) else { fail("--fps は \(Int(GIFOptions.fpsRange.lowerBound))〜\(Int(GIFOptions.fpsRange.upperBound)) の数字") }
        options.fps = fps
    }
    if let w = optValue("--width") {
        guard let v = Int(w), GIFOptions.widthRange.contains(v) else { fail("--width は \(GIFOptions.widthRange.lowerBound)〜\(GIFOptions.widthRange.upperBound) の整数(px)") }
        options.maxWidth = v
    }
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let range = parseRange(p)
        let plan = GIFExporter.plan(project: p, range: range, options: options)
        print("plan: \(plan.width)x\(plan.height) fps=\(FrameRate.label(options.fps)) frames=\(plan.frames) delay=\(String(format: "%.3f", plan.delay))s")
        if let r = range { print(String(format: "range: %.3f - %.3f s (%.3f s)", r.start, r.end, r.duration)) }
        var nextMark = 0.1
        let t0 = Date()
        let r = try await GIFExporter.export(project: p, range: range, options: options, to: URL(fileURLWithPath: outPath)) { v in
            if v >= nextMark - 1e-9 {
                FileHandle.standardError.write(Data(String(format: "  %3.0f%%\n", v * 100).utf8))
                nextMark = (v * 10 + 1e-9).rounded(.down) / 10 + 0.1
            }
        }
        let wall = Date().timeIntervalSince(t0)
        print(String(format: "wrote %@ frames=%d bytes=%d wall=%.2fs (%.1f fps)", outPath, r.frameCount, r.bytes, wall, Double(r.frameCount) / max(wall, 1e-9)))
    } catch { fail("書き出せませんでした: \(error.localizedDescription)") }
case "apng" where args.count >= 2:
    // apng <in.mcpjc> --out <x.png> [--fps 15] [--width 480] [--loop 0] [--range a:b|project]
    guard let outPath = optValue("--out") else { fail("--out(出力先の .png)が必要です") }
    var options = APNGOptions.standard
    if let f = optValue("--fps") {
        guard let v = Double(f), let fps = APNGOptions.validFPS(v) else { fail("--fps は \(Int(APNGOptions.fpsRange.lowerBound))〜\(Int(APNGOptions.fpsRange.upperBound)) の数字") }
        options.fps = fps
    }
    if let w = optValue("--width") {
        guard let v = Int(w), APNGOptions.widthRange.contains(v) else { fail("--width は \(APNGOptions.widthRange.lowerBound)〜\(APNGOptions.widthRange.upperBound) の整数(px)") }
        options.maxWidth = v
    }
    if let l = optValue("--loop") {
        guard let v = Int(l), APNGOptions.loopRange.contains(v) else { fail("--loop は 0(無限)〜\(APNGOptions.loopRange.upperBound) の整数") }
        options.loopCount = v
    }
    do {
        var p = try Project.load(from: URL(fileURLWithPath: args[1]))
        if let b = optValue("--bg") { guard b == Project.transparentBackground || parseHexColor(b) != nil else { fail("--bg は #rrggbb か transparent") }; p.bg = b }
        let range = parseRange(p)
        let plan = APNGExporter.plan(project: p, range: range, options: options)
        print("plan: \(plan.width)x\(plan.height) fps=\(FrameRate.label(options.fps)) frames=\(plan.frames) loop=\(options.loopCount)")
        let t0 = Date()
        let r = try await APNGExporter.export(project: p, range: range, options: options, to: URL(fileURLWithPath: outPath))
        let wall = Date().timeIntervalSince(t0)
        print(String(format: "wrote %@ frames=%d bytes=%d wall=%.2fs (%.1f fps)", outPath, r.frameCount, r.bytes, wall, Double(r.frameCount) / max(wall, 1e-9)))
    } catch { fail("書き出せませんでした: \(error.localizedDescription)") }
case "subs" where args.count >= 2:
    // subs <project> --out x.srt|x.vtt|x.scc|x.stl: 字幕(ボイスの字幕と「字幕」レイヤーの文字)を書き出す(画面なしの確認用)
    guard let outPath = optValue("--out") else { fail("--out が必要です") }
    let outURL = URL(fileURLWithPath: outPath)
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let cues = SubtitleFile.cues(from: p)
        guard !cues.isEmpty else { fail("字幕にできるクリップがありません") }
        switch outURL.pathExtension.lowercased() {
        case "scc":
            let r = SCCExporter.export(cues)
            try r.text.write(to: outURL, atomically: true, encoding: .utf8)
            for w in r.warnings { print("warning: \(w)") }
        case "stl":
            let r = EBUSTLExporter.export(cues, options: EBUSTLOptions(frameRate: p.fps < 27.5 ? .fps25 : .fps30))
            try r.data.write(to: outURL, options: .atomic)
            for w in r.warnings { print("warning: \(w)") }
        default:
            guard let fmt = SubtitleFormat(pathExtension: outURL.pathExtension) else { fail("--out の拡張子は .srt か .vtt か .scc か .stl") }
            try SubtitleFile.format(cues, as: fmt).write(to: outURL, atomically: true, encoding: .utf8)
        }
        print("wrote \(outPath) cues=\(cues.count)")
    } catch { fail("書けませんでした: \(error)") }
case "subtitle-check" where args.count == 2:
    // subtitle-check <project>: 書き出す字幕の決まりごと(表示時間・重なり・行数・1 行の長さ・読みの速さ)を確認する(読み取りのみ・直さない)
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let cues = SubtitleFile.cues(from: p)
        guard !cues.isEmpty else { fail("字幕にできるクリップがありません") }
        let issues = SubtitleValidator.validate(cues)
        for i in issues {
            let c = cues[i.cueIndex]
            print("\(i.cueIndex + 1)件目 \(SubtitleFile.timestamp(c.start, format: .srt)) --> \(SubtitleFile.timestamp(c.end, format: .srt)): \(i.message)")
        }
        print("cues=\(cues.count) issues=\(issues.count)")
    } catch { fail("確認できませんでした: \(error.localizedDescription)") }
case "transcribe" where args.count >= 2:
    // transcribe <media|project> --out x.srt|x.vtt|x.txt [--clip 0] [--locale ja-JP] [--engine apple|whisper]: 音声認識(既定はオンデバイスの Apple、whisper は外部の whisper.cpp)で字幕を作って書く(画面なしの確認用。アプリと同じ経路)。
    guard let outPath = optValue("--out") else { fail("--out が必要です") }
    let outExt = URL(fileURLWithPath: outPath).pathExtension
    let subFmt = SubtitleFormat(pathExtension: outExt)
    let txtFmt = TranscriptExportFormat(pathExtension: outExt)
    guard subFmt != nil || txtFmt == .txt else { fail("--out の拡張子は .srt か .vtt か .txt") }
    let path = args[1]
    guard FileManager.default.fileExists(atPath: path) else { fail("見つかりません: \(path)") }
    let localeArg = optValue("--locale")
    let locale = localeArg ?? "ja-JP"
    let engine = optValue("--engine") ?? "apple"
    guard engine == "apple" || engine == "whisper" else { fail("--engine は apple か whisper") }
    do {
        // プロジェクトなら、指定したクリップ(既定は最初の音のあるクリップ)。素材なら、その音声・動画全体。
        let ext = (path as NSString).pathExtension.lowercased()
        var clip: Clip
        var project = Project.new()
        if ext == "mcpjc" || ext == "ymproj" {
            project = try Project.load(from: URL(fileURLWithPath: path))
            let idx = optValue("--clip").flatMap(Int.init) ?? 0
            let candidates = project.allClips.filter { TranscriptionSupport.supports($0) }
            guard candidates.indices.contains(idx) else { fail("音のあるクリップが \(candidates.count) 件です(--clip は 0 から)") }
            clip = candidates[idx]
        } else {
            let kind = ClipEditing.kindOf(path: path)
            guard kind != .image else { fail("音声か動画のファイルを指定してください") }
            let dur = await ClipEditing.probeDuration(url: URL(fileURLWithPath: path), kind: kind)
            clip = ClipEditing.makeMediaClip(path: path, kind: kind, duration: dur, start: 0)
        }
        print("clip: \(clip.type.rawValue) \(String(format: "%.3f", clip.duration)) s  locale=\(locale) engine=\(engine)")
        let transcriber: Transcriber
        if engine == "whisper" {
            // --locale 未指定は言語の自動判定(auto)。ja-JP → ja(whisper の -l は言語コードだけ)。auto はそのまま。
            let lang = localeArg == nil ? "auto" : (locale.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() } ?? "auto")
            transcriber = WhisperTranscriber(language: lang)
        } else {
            transcriber = SpeechFrameworkTranscriber(localeIdentifier: locale, requestsPermission: false)
        }
        let started = Date()
        // 出力は対象クリップの認識結果だけ(プロジェクト全体の字幕を混ぜない)
        let segs = try await SubtitleTranscription.segments(clip: clip, transcriber: transcriber,
                                                            onProgress: { p in FileHandle.standardError.write(Data(String(format: "  %3.0f%%\n", p * 100).utf8)) })
        let cues = TranscriptSubtitles.cues(from: segs, clip: clip)
        guard !cues.isEmpty else { fail("認識できた文字がありませんでした") }
        let body = subFmt.map { SubtitleFile.format(cues, as: $0) } ?? TranscriptText.plainText(from: cues)
        try body.write(to: URL(fileURLWithPath: outPath), atomically: true, encoding: .utf8)
        for c in cues { print(String(format: "  %@ --> %@  %@", SubtitleFile.timestamp(c.start, format: .srt), SubtitleFile.timestamp(c.end, format: .srt), c.text)) }
        print(String(format: "wrote %@ cues=%d wall=%.2fs", outPath, cues.count, Date().timeIntervalSince(started)))
    } catch let e as TranscriptionError {
        fail(e.errorDescription ?? "音声から字幕を作れませんでした")
    } catch { fail("音声から字幕を作れませんでした: \(error)") }
case "chapters" where args.count == 2 || args.count == 4:
    // chapters <project> [--color red|orange|…]: マーカーから YouTube のチャプター行を出す(注意は stderr)
    do {
        var color: MarkerColor?
        if args.count == 4 {
            guard args[2] == "--color", let c = MarkerColor(rawValue: args[3]) else { fail("--color は \(MarkerColor.allCases.map(\.rawValue).joined(separator: "|")) のどれか") }
            color = c
        }
        let r = Chapters.make(from: try Project.load(from: URL(fileURLWithPath: args[1])).markers, color: color)
        for w in r.warnings { FileHandle.standardError.write(Data(("注意: " + w + "\n").utf8)) }
        if r.count > 0 { print(r.text) }
    } catch { fail("読めませんでした: \(error)") }
case "speak":
    // speak (--voicevox <id> [--speed 1 --pitch 0 --intonation 1] [--pre 0.03 --post 0.03 --pause 0.65] | --voice <preset> [--speed 100]) --text "…" --out x.wav
    guard let text = optValue("--text"), let outPath = optValue("--out") else { fail("--text と --out が必要です") }
    var proj = Project.new()
    if let u = optValue("--url") { proj.voicevoxUrl = u }   // 別ポートで冷間起動を試すとき用
    let t0 = Date()
    do {
        let url: URL
        var used = ""
        if let sp = optValue("--voicevox") {
            guard let id = Int(sp) else { fail("--voicevox は話者IDの数字") }
            let engine = VoicevoxEngine()
            defer { engine.shutdown() }
            exitCleanups.append { engine.shutdown() }
            guard await engine.ensureRunning(baseURL: proj.voicevoxUrl) else { fail("VOICEVOX に接続できません(\(DependencyStatus.voicevoxURL))") }
            let t1 = Date()
            url = try await VoicevoxClient(baseURL: proj.voicevoxUrl).synthesize(text: text, speaker: id, speed: optValue("--speed").flatMap(Double.init), pitch: optValue("--pitch").flatMap(Double.init), intonation: optValue("--intonation").flatMap(Double.init), prePhonemeLength: optValue("--pre").flatMap(Double.init), postPhonemeLength: optValue("--post").flatMap(Double.init), pauseLengthScale: optValue("--pause").flatMap(Double.init))
            used = String(format: "voicevox (engine ready %.2fs, synth %.2fs)", t1.timeIntervalSince(t0), Date().timeIntervalSince(t1))
        } else if let voice = optValue("--voice") {
            let aq = AquesTalkSynthesizer()
            url = try await aq.synthesize(text: text, voice: voice, speed: optValue("--speed").flatMap(Double.init) ?? 100)
            used = aq.usingFallback ? "say (fallback)" : "aquestalk"
        } else { fail("--voicevox <話者ID> か --voice <プリセット> が必要です") }
        let dur = try RealVoiceProvider.duration(of: url)
        // 先に消してから複写すると、複写の失敗で既存の出力まで失われる。置き換えは原子的に行う
        let outURL = URL(fileURLWithPath: outPath)
        if FileManager.default.fileExists(atPath: outPath) {
            _ = try FileManager.default.replaceItemAt(outURL, withItemAt: url)
        } else {
            try FileManager.default.copyItem(at: url, to: outURL)
        }
        print(String(format: "wrote %@ engine=%@ duration=%.3fs total=%.2fs", outPath, used, dur, Date().timeIntervalSince(t0)))
    } catch { fail("合成できませんでした: \(error.localizedDescription)") }
case "speakers":
    let proj = Project.new()
    let engine = VoicevoxEngine()
    defer { engine.shutdown() }
    exitCleanups.append { engine.shutdown() }
    guard await engine.ensureRunning(baseURL: proj.voicevoxUrl) else { fail("VOICEVOX に接続できません(\(DependencyStatus.voicevoxURL))") }
    do {
        for sp in try await VoicevoxClient(baseURL: proj.voicevoxUrl).speakers() {
            print(sp.name + ": " + sp.styles.map { "\($0.name)=\($0.id)" }.joined(separator: ", "))
        }
    } catch { fail("話者を取得できませんでした: \(error.localizedDescription)") }
case "deps":
    let st = await DependencyStatus.check(project: Project.new())
    print("voicevoxInstalled: \(st.voicevoxInstalled)\nvoicevoxRunning: \(st.voicevoxRunning)\naquestalkPlayerInstalled: \(st.aquestalkPlayerInstalled)")
    for n in st.notice { print("notice: " + n) }
case "script" where args.count >= 2:
    // script <script.txt|.csv> --out <out.ymproj> [--template <既存プロジェクト>] [--clean] [--size WxH] [--fps 29.97] [--bg #rrggbb|transparent] [--char <キャラ名>] [--dict <辞書.txt>] [--pre 0.03] [--post 0.03] [--pause 0.65] [--subtitle-y 0.68]
    // 台本ファイルから実際の声でプロジェクトを作る(既定キャラ=先頭、または --char で指定したキャラ。名前のない行がそのキャラになる)
    // --template を付けると、そのプロジェクトのキャラ・画角・設定を引き継ぐ。--clean は引き継いだクリップとマーカーを消してから台本を入れる。
    guard let outPath = optValue("--out") else { fail("--out が必要です") }
    do {
        var p: Project
        if let t = optValue("--template") { p = try Project.load(from: URL(fileURLWithPath: t)) } else { p = Project.new() }
        if args.contains("--clean") { p.tracks = Track.defaultLayers(); p.markers = [] }
        if let s = optValue("--size") { let sz = parseSize(s); p = p.scaledForResolution(newWidth: sz.0, newHeight: sz.1) }
        if let f = optValue("--fps") { p.fps = parseFps(f) }
        if let b = optValue("--bg") { guard b == Project.transparentBackground || parseHexColor(b) != nil else { fail("--bg は #rrggbb か transparent") }; p.bg = b }
        var selectedCharId = p.characters[0].id
        if let name = optValue("--char") {
            guard let c = p.characters.first(where: { $0.name == name }) else { fail("--char: キャラ「\(name)」がプロジェクトにいません") }
            selectedCharId = c.id
        }
        // 読み辞書(「表記,読み」を 1 行 1 件)をプロジェクトに読み込む。テンプレートの辞書より優先する
        if let d = optValue("--dict") { p.readingDictionary = ReadingDictionary.parse(text: try String(contentsOfFile: d, encoding: .utf8)) }
        // 間のパラメータ(VOICEVOX)。全キャラに効かせる(テンプレートのキャラ設定より優先)
        if let v = optValue("--pre").flatMap(Double.init) { for i in p.characters.indices { p.characters[i].prePhonemeLength = v } }
        if let v = optValue("--post").flatMap(Double.init) { for i in p.characters.indices { p.characters[i].postPhonemeLength = v } }
        if let v = optValue("--pause").flatMap(Double.init) { for i in p.characters.indices { p.characters[i].pauseLengthScale = v } }
        // ボイス字幕の表示位置(高さの割合 0〜1)。未指定ならテンプレート/プロジェクトの設定(既定 0.88)
        if let v = optValue("--subtitle-y").flatMap(Double.init) { guard (0...1).contains(v) else { fail("--subtitle-y は 0〜1 で指定してください") }; p.subtitleY = v }
        let rawScript = try String(contentsOfFile: args[1], encoding: .utf8)
        let lines = (args[1] as NSString).pathExtension.lowercased() == "csv"
            ? ScriptCSV.lines(fromCSV: rawScript)
            : rawScript.components(separatedBy: "\n")
        let provider = RealVoiceProvider(project: p)
        defer { provider.engine.shutdown() }
        exitCleanups.append { provider.engine.shutdown() }
        try await ScriptTimeline.add(lines: lines, to: &p, voice: provider, directory: FileManager.default.temporaryDirectory, selectedCharId: selectedCharId)
        try p.save(to: URL(fileURLWithPath: outPath))
        print("engines used: \(provider.enginesUsed.sorted().joined(separator: ", ")); fallback: \(provider.usingFallback)")
        print("wrote \(outPath)")
    } catch { fail("作れませんでした: \(error.localizedDescription)") }
case "addvideo" where args.count == 4:
    // addvideo <in.ymproj> <clip.mp4> <out.ymproj>: 動画を、空いているレイヤー(無ければ新設)の先頭に動画クリップとして置く(再生の検証用)
    do {
        var p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let url = URL(fileURLWithPath: args[2])
        let asset = AVURLAsset(url: url)
        let dur = try await asset.load(.duration).seconds
        guard dur.isFinite, dur > 0 else { fail("動画の長さを読めません: \(args[2])") }
        var c = Clip()
        c.type = .video
        c.start = 0; c.duration = dur; c.offset = 0
        c.src = url.path; c.srcDuration = dur
        c.x = 0.5; c.y = 0.5; c.scale = 1; c.opacity = 1; c.volume = 1
        var ti = p.tracks.firstIndex { $0.clips.isEmpty }
        if ti == nil { p.tracks.append(Track(name: "レイヤー\(p.tracks.count + 1)")); ti = p.tracks.count - 1 }
        p.tracks[ti!].clips.append(c)
        try p.save(to: URL(fileURLWithPath: args[3]))
        print(String(format: "added video %@ (%.2fs) to layer %d; project end=%.2fs; wrote %@", url.lastPathComponent, dur, ti! + 1, p.endTime, args[3]))
    } catch { fail("動画を足せませんでした: \(error.localizedDescription)") }
case "addimage" where args.count >= 4:
    // addimage <in.ymproj> <image.png> <out.ymproj> [--start 0] [--duration 5]: 画像を、空いているレイヤー(無ければ新設)に画像クリップとして置く(画面に収まる大きさ・中央)
    // --duration が無ければ、プロジェクトの終わりまで(プロジェクトが空なら 5 秒)
    do {
        var p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let path = URL(fileURLWithPath: args[2]).path
        guard FileManager.default.fileExists(atPath: path) else { fail("画像が見つかりません: \(path)") }
        var c = Clip()
        c.type = .image
        c.start = optValue("--start").flatMap(Double.init) ?? 0
        let dur = optValue("--duration").flatMap(Double.init) ?? (p.endTime > c.start ? p.endTime - c.start : 5)
        guard dur > 0 else { fail("--duration は 0 より大きい秒数にしてください") }
        c.duration = dur; c.offset = 0
        c.src = path
        c.x = 0.5; c.y = 0.5; c.scale = 1; c.opacity = 1
        var ti = p.tracks.firstIndex { $0.clips.isEmpty }
        if ti == nil { p.tracks.append(Track(name: "レイヤー\(p.tracks.count + 1)")); ti = p.tracks.count - 1 }
        p.tracks[ti!].clips.append(c)
        try p.save(to: URL(fileURLWithPath: args[3]))
        print(String(format: "added image %@ (start=%.2fs dur=%.2fs) to layer %d; project end=%.2fs; wrote %@", (path as NSString).lastPathComponent, c.start, c.duration, ti! + 1, p.endTime, args[3]))
    } catch { fail("画像を足せませんでした: \(error.localizedDescription)") }
case "genclips" where args.count == 3:
    // genclips <N> <out.ymproj>: 音声なしのクリップ(文字・画像・ぼかし・ボイス風)を N 個並べた重いプロジェクト(タイムラインの描画の検証用)
    guard let n = Int(args[1]), n > 0 else { fail("N は正の整数") }
    var p = Project.new()
    for _ in 0..<5 { p.tracks.append(Track(name: "レイヤー\(p.tracks.count + 1)")) }
    let names = ["キャラ1", "キャラ3", "キャラ2"]
    for i in 0..<n {
        var c = Clip()
        let lane = i % p.tracks.count
        c.start = Double(i / p.tracks.count) * 1.7 + Double(lane) * 0.13
        c.duration = 0.4 + Double((i * 7) % 11) * 0.25
        switch i % 4 {
        case 0: c.type = .voice; c.charId = p.characters[i % 3].id; c.text = "\(names[i % 3]) のセリフ \(i)"; c.subtitle = true
        case 1: c.type = .text; c.text = "文字 \(i)"; c.fontSize = 80
        case 2: c.type = .image; c.src = "/tmp/moviecut-genclips-\(i).png"
        default: c.type = .blur; c.w = 0.3; c.h = 0.3
        }
        p.tracks[lane].clips.append(c)
    }
    do { try p.save(to: URL(fileURLWithPath: args[2])); print("wrote \(args[2]) clips=\(p.allClips.count) end=\(String(format: "%.1f", p.endTime))s") }
    catch { fail("書けませんでした: \(error)") }
case "beats" where args.count >= 2:
    // beats <media|project> [--all]: テンポとビートの時刻を表示する(画面なしの確認用。ファイルは変えない)
    func report(_ c: Clip, label: String) {
        guard BeatDetector.supports(c) else { print("\(label): 対象外(音なし、または速度ランプあり)"); return }
        guard let g = BeatDetector.analyze(clip: c) else {
            print("\(label): ビートが取れませんでした"); return
        }
        print(String(format: "%@: bpm=%.2f  confidence=%.2f  beats=%d", label, g.bpm, g.confidence, g.beats.count))
        let shown = args.contains("--all") ? g.beats : Array(g.beats.prefix(32))
        for b in shown { print(String(format: "  beat %.3f  (timeline %.3f)", b, c.start + BeatDetector.clipTime(sourceBeat: b, clip: c))) }
        if shown.count < g.beats.count { print("  … 他 \(g.beats.count - shown.count) 個(--all で全部)") }
    }
    let path = args[1]
    let ext = (path as NSString).pathExtension.lowercased()
    do {
        if ext == "mcpjc" || ext == "ymproj" {
            let p = try Project.load(from: URL(fileURLWithPath: path))
            var n = 0
            for (ti, t) in p.tracks.enumerated() {
                for c in t.clips where BeatDetector.supports(c) {
                    n += 1
                    report(c, label: "[layer \(ti + 1)] \(c.type.rawValue) \(((c.src ?? "") as NSString).lastPathComponent) @\(String(format: "%.3f", c.start))")
                }
            }
            if n == 0 { fail("音のあるクリップがありません") }
        } else {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else { fail("見つかりません: \(path)") }
            let kind = ClipEditing.kindOf(path: path)
            guard kind != .image else { fail("音声か動画のファイルを指定してください") }
            let dur = await ClipEditing.probeDuration(url: url, kind: kind)
            report(ClipEditing.makeMediaClip(path: path, kind: kind, duration: dur, start: 0), label: url.lastPathComponent)
        }
    } catch { fail("読めませんでした: \(error)") }
case "silence" where args.count >= 2:
    // silence <project|media> [--threshold -40] [--min 0.4] [--pad 0.1]: 無音の範囲を表示する(画面なしの確認用。ファイルは変えない)
    var params = SilenceParams()
    if let v = optValue("--threshold") { guard let d = Double(v) else { fail("--threshold は dB の数字(例: -40)") }; params.thresholdDb = d }
    if let v = optValue("--min") { guard let d = Double(v), d > 0 else { fail("--min は秒の数字(例: 0.4)") }; params.minSilence = d }
    if let v = optValue("--pad") { guard let d = Double(v), d >= 0 else { fail("--pad は秒の数字(例: 0.1)") }; params.pad = d }
    params = params.clamped
    print(String(format: "threshold=%.1f dB  min=%.2f s  pad=%.2f s", params.thresholdDb, params.minSilence, params.pad))
    func fmt(_ t: Double) -> String { String(format: "%.3f", t) }
    func report(_ c: Clip, label: String) {
        guard let prof = SilenceDetector.analyze(clip: c) else { print("\(label): 音を読めない、または対象外"); return }
        let cuts = prof.silentRanges(params)
        let keeps = prof.keepRanges(params)
        let removed = cuts.reduce(0) { $0 + $1.length }
        print(String(format: "%@: duration=%.3f s  無音 %d 箇所  合計 %.3f s", label, c.duration, cuts.count, removed))
        for r in cuts { print("  silent  \(fmt(r.start)) - \(fmt(r.end))  (len \(fmt(r.length)))   timeline \(fmt(c.start + r.start)) - \(fmt(c.start + r.end))") }
        for r in keeps { print("  keep    \(fmt(r.start)) - \(fmt(r.end))") }
    }
    let path = args[1]
    let ext = (path as NSString).pathExtension.lowercased()
    do {
        if ext == "mcpjc" || ext == "ymproj" {
            let p = try Project.load(from: URL(fileURLWithPath: path))
            var n = 0
            for (ti, t) in p.tracks.enumerated() {
                for c in t.clips where Clip.supportsAudioFx(c) && c.src?.isEmpty == false {
                    n += 1
                    report(c, label: "[layer \(ti + 1)] \(c.type.rawValue) \(((c.src ?? "") as NSString).lastPathComponent) @\(fmt(c.start))")
                }
            }
            if n == 0 { fail("音のあるクリップがありません") }
        } else {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else { fail("見つかりません: \(path)") }
            let kind = ClipEditing.kindOf(path: path)
            guard kind != .image else { fail("音声か動画のファイルを指定してください") }
            let dur = await ClipEditing.probeDuration(url: url, kind: kind)
            report(ClipEditing.makeMediaClip(path: path, kind: kind, duration: dur, start: 0), label: url.lastPathComponent)
        }
    } catch { fail("読めませんでした: \(error)") }
case "scenes" where args.count >= 2:
    // scenes <project|media> [--threshold 0.35] [--interval 0.25] [--min 0.5]: シーンのカット点を表示する(画面なしの確認用。ファイルは変えない)
    var sparams = SceneParams()
    if let v = optValue("--threshold") { guard let d = Double(v) else { fail("--threshold は 0...1 の数字(例: 0.35)") }; sparams.threshold = d }
    if let v = optValue("--interval") { guard let d = Double(v), d > 0 else { fail("--interval は秒の数字(例: 0.25)") }; sparams.sampleInterval = d }
    if let v = optValue("--min") { guard let d = Double(v), d > 0 else { fail("--min は秒の数字(例: 0.5)") }; sparams.minScene = d }
    sparams = sparams.clamped
    print(String(format: "threshold=%.2f  interval=%.2f s  min=%.2f s", sparams.threshold, sparams.sampleInterval, sparams.minScene))
    func sfmt(_ t: Double) -> String { String(format: "%.3f", t) }
    func sreport(_ c: Clip, label: String) {
        guard let prof = SceneDetector.analyze(clip: c, interval: sparams.sampleInterval) else { print("\(label): 映像を読めない、または対象外(速度・逆再生・フリーズあり)"); return }
        let cuts = prof.cutPoints(sparams)
        print(String(format: "%@: duration=%.3f s  シーン境界 %d 箇所", label, c.duration, cuts.count))
        for t in cuts { print("  cut  \(sfmt(t))   timeline \(sfmt(c.start + t))") }
    }
    let spath = args[1]
    let sext = (spath as NSString).pathExtension.lowercased()
    do {
        if sext == "mcpjc" || sext == "ymproj" {
            let p = try Project.load(from: URL(fileURLWithPath: spath))
            var n = 0
            for (ti, t) in p.tracks.enumerated() {
                for c in t.clips where SceneDetector.supports(c) {
                    n += 1
                    sreport(c, label: "[layer \(ti + 1)] \(c.type.rawValue) \(((c.src ?? "") as NSString).lastPathComponent) @\(sfmt(c.start))")
                }
            }
            if n == 0 { fail("動画クリップがありません") }
        } else {
            let url = URL(fileURLWithPath: spath)
            guard FileManager.default.fileExists(atPath: spath) else { fail("見つかりません: \(spath)") }
            let kind = ClipEditing.kindOf(path: spath)
            guard kind == .video else { fail("動画ファイルを指定してください") }
            let dur = await ClipEditing.probeDuration(url: url, kind: kind)
            sreport(ClipEditing.makeMediaClip(path: spath, kind: kind, duration: dur, start: 0), label: url.lastPathComponent)
        }
    } catch { fail("読めませんでした: \(error)") }
case "export-ymmp" where args.count == 3:
    // export-ymmp <in.mcpjc> <out.ymmp>: YMM4 形式へ書き戻す。対応できない要素はレポートを stderr に出す(黙って落とさない)
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let out = YmmpExporter.export(project: p)
        try out.data.write(to: URL(fileURLWithPath: args[2]))
        for line in out.report.summaryLines { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        print("wrote \(args[2]) items=\(out.report.convertedCount) unsupported=\(out.report.unsupported.count) droppedFeatures=\(out.report.droppedFeatures.count)")
    } catch { fail("書き出せませんでした: \(error)") }
case "export-web" where args.count >= 3:
    // export-web <in.mcpjc> <out.webm|out.mp4|out.webp|out.mov> --format webm-vp9|webm-av1|mp4-av1|webp|dnxhr-lb|dnxhr-sq|dnxhr-hq|dnxhr-hqx|dnxhr-444 [--range a:b|project] [--crf 32]
    // ffmpeg が無い・必要なエンコーダが無いときは、理由を表示して失敗する
    let format: WebVideoFormat
    switch optValue("--format") ?? "webm-vp9" {
    case "webm-vp9": format = .webmVP9
    case "webm-av1": format = .webmAV1
    case "mp4-av1": format = .mp4AV1
    case "webp": format = .animatedWebP
    case "dnxhr-lb": format = .dnxhrLB
    case "dnxhr-sq": format = .dnxhrSQ
    case "dnxhr-hq": format = .dnxhrHQ
    case "dnxhr-hqx": format = .dnxhrHQX
    case "dnxhr-444": format = .dnxhr444
    case let other: fail("--format は webm-vp9 / webm-av1 / mp4-av1 / webp / dnxhr-lb / dnxhr-sq / dnxhr-hq / dnxhr-hqx / dnxhr-444 のどれかです: \(other)")
    }
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let range = parseRange(p)
        let crf = optValue("--crf").flatMap(Int.init) ?? 32
        // --loudness で完成ミックスを目標ラウドネスへ正規化(export と同じ指定。F-3)
        var loudness = LoudnessNormalizationSettings.disabled
        if args.contains("--loudness-target") {
            guard args.contains("--loudness") else { fail("--loudness-target は --loudness と一緒に指定してください") }
            guard let t = optValue("--loudness-target"), let v = Double(t), v.isFinite else { fail("--loudness-target は LUFS の数値(例 -14)") }
            loudness = .enabled(targetLUFS: LoudnessNormalizationSettings.clampedTarget(v))
        } else if args.contains("--loudness") {
            loudness = .youtube
        }
        var nextMark = 0.1
        let t0 = Date()
        try await FFmpegVideoExporter.export(project: p, range: range, format: format, crf: crf, to: URL(fileURLWithPath: args[2]), loudness: loudness, vst3Provider: VST3EffectProvider.standard()) { v in
            if v >= nextMark - 1e-9 {
                FileHandle.standardError.write(Data(String(format: "  %3.0f%%\n", v * 100).utf8))
                nextMark = (v * 10 + 1e-9).rounded(.down) / 10 + 0.1
            }
        }
        print(String(format: "wrote %@ format=%@ wall=%.2fs", args[2], format.rawValue, Date().timeIntervalSince(t0)))
    } catch { fail("書き出せませんでした: \(error.localizedDescription)") }
case "export-pngwav" where args.count >= 2:
    // export-pngwav <in.mcpjc> --out <dir> [--name base] [--range a:b|project] [--loudness [--loudness-target -14]]
    guard let outPath = optValue("--out") else { fail("--out(出力先のフォルダ)が必要です") }
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let range = parseRange(p)
        let base = optValue("--name") ?? URL(fileURLWithPath: args[1]).deletingPathExtension().lastPathComponent
        var loudness = LoudnessNormalizationSettings.disabled
        if args.contains("--loudness-target") {
            guard args.contains("--loudness") else { fail("--loudness-target は --loudness と一緒に指定してください") }
            guard let t = optValue("--loudness-target"), let v = Double(t), v.isFinite else { fail("--loudness-target は LUFS の数値(例 -14)") }
            loudness = .enabled(targetLUFS: LoudnessNormalizationSettings.clampedTarget(v))
        } else if args.contains("--loudness") {
            loudness = .youtube
        }
        let options = PngWavOptions(base: base, loudness: loudness)
        let plan = PngWavExporter.plan(project: p, range: range, options: options)
        print("plan: \(p.width)x\(p.height) fps=\(FrameRate.label(p.fps)) frames=\(plan.frameCount) \(plan.firstFileName) ... \(plan.lastFileName) + \(plan.wavFileName)")
        var nextMark = 0.1
        let t0 = Date()
        let r = try await PngWavExporter.export(project: p, range: range, options: options, to: URL(fileURLWithPath: outPath), vst3Provider: VST3EffectProvider.standard()) { v in
            if v >= nextMark - 1e-9 {
                FileHandle.standardError.write(Data(String(format: "  %3.0f%%\n", v * 100).utf8))
                nextMark = (v * 10 + 1e-9).rounded(.down) / 10 + 0.1
            }
        }
        print(String(format: "wrote %@ files=%d wav=%.2fs hasAudio=%@ wall=%.2fs", outPath, r.frameCount, r.wavDuration, r.hasAudio ? "yes" : "no", Date().timeIntervalSince(t0)))
    } catch { fail("書き出せませんでした: \(error.localizedDescription)") }
case "export-exo" where args.count == 3:
    // export-exo <in.mcpjc> <out.exo>: AviUtl 拡張編集用。対応できない要素はレポートを stderr に出す(黙って落とさない)
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let out = ExoExporter.export(project: p)
        try out.data.write(to: URL(fileURLWithPath: args[2]))
        for line in out.report.summaryLines { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        print("wrote \(args[2]) items=\(out.report.convertedCount) unsupported=\(out.report.unsupported.count) droppedFeatures=\(out.report.droppedFeatures.count)")
    } catch { fail("書き出せませんでした: \(error)") }
case "export-fcpxml" where args.count == 3:
    // export-fcpxml <in.mcpjc> <out.xml>: FCP XML(XMEML)へ書き出す。対応できない要素はレポートを stderr に出す(黙って落とさない)
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let report = try FcpXmlExporter.write(project: p, to: URL(fileURLWithPath: args[2]))
        for line in report.summaryLines { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        print("wrote \(args[2]) items=\(report.convertedCount) unsupported=\(report.unsupported.count) droppedFeatures=\(report.droppedFeatures.count)")
    } catch { fail("書き出せませんでした: \(error)") }
case "export-edl" where args.count == 3:
    // export-edl <in.mcpjc> <out.edl>: CMX 3600 形式の EDL へ書き出す。書けない要素はレポートを stderr に出す
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let report = try EdlExporter.write(project: p, to: URL(fileURLWithPath: args[2]))
        for line in report.summaryLines { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        print("wrote \(args[2]) events=\(report.eventCount) skipped=\(report.skipped.count)")
    } catch { fail("書き出せませんでした: \(error)") }
case "export-otio" where args.count == 3:
    // export-otio <in.mcpjc> <out.otio>: OTIO(OpenTimelineIO, JSON)へ書き出す。落ちた要素はレポートを stderr に出す
    do {
        let p = try Project.load(from: URL(fileURLWithPath: args[1]))
        let report = try OtioExporter.write(project: p, to: URL(fileURLWithPath: args[2]))
        for line in report.summaryLines { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        print("wrote \(args[2]) clips=\(report.clipCount) dropped=\(report.dropped.count) droppedFeatures=\(report.droppedFeatures.values.reduce(0, +))")
    } catch { fail("書き出せませんでした: \(error)") }
case "import-otio" where args.count == 3:
    // import-otio <in.otio> <out.mcpjc>: OTIO を MovieCut プロジェクトへ変換する。取りこぼしはレポートを stderr に出す
    do {
        let out = try OtioImporter.read(from: URL(fileURLWithPath: args[1]))
        try out.project.save(to: URL(fileURLWithPath: args[2]))
        for line in out.report.summaryLines { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        print("wrote \(args[2]) items=\(out.report.convertedCount) unsupported=\(out.report.unsupported.count)")
    } catch { fail("読み込めませんでした: \(error)") }
case "import-fcpxml" where args.count == 3:
    // import-fcpxml <in.xml> <out.mcpjc>: FCP XML(XMEML)を MovieCut プロジェクトへ変換する。取りこぼしはレポートを stderr に出す
    do {
        let out = try FcpXmlImporter.read(from: URL(fileURLWithPath: args[1]))
        try out.project.save(to: URL(fileURLWithPath: args[2]))
        for line in out.report.summaryLines { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        print("wrote \(args[2]) items=\(out.report.convertedCount) unsupported=\(out.report.unsupported.count)")
    } catch { fail("読み込めませんでした: \(error)") }
case "import-prproj" where args.count == 3:
    // import-prproj <in.prproj> <out.mcpjc>: Premiere Pro プロジェクトを MovieCut プロジェクトへ変換する。取りこぼしはレポートを stderr に出す
    do {
        let out = try PrprojImporter.read(from: URL(fileURLWithPath: args[1]))
        try out.project.save(to: URL(fileURLWithPath: args[2]))
        for line in out.report.summaryLines { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        print("wrote \(args[2]) items=\(out.report.convertedCount) unsupported=\(out.report.unsupported.count)")
    } catch { fail("読み込めませんでした: \(error)") }
case "smoke":
    // smoke --out <mp4> [--size WxH] [--codec h264|hevc] [--blur]
    guard let outPath = optValue("--out") else { fail("--out が必要です") }
    do {
        // --save-project のときは、音声をプロジェクトの隣に残す(消すとリンク切れになる)
        let keepAudio = optValue("--save-project")
        let dir = keepAudio.map { URL(fileURLWithPath: $0).deletingPathExtension().appendingPathExtension("voices") }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("moviecut-smoke-\(UUID().uuidString)")
        defer { if keepAudio == nil { try? FileManager.default.removeItem(at: dir) } }
        let size = optValue("--size").map(parseSize)
        let codec = optValue("--codec")
        if let c = codec, !["h264", "hevc"].contains(c) { fail("--codec は h264 か hevc") }
        let real = RealVoiceProvider(project: Project.new())
        defer { real.engine.shutdown() }
        exitCleanups.append { real.engine.shutdown() }
        let useTone = args.contains("--tone")
        let voice: VoiceProvider = useTone ? ToneVoiceProvider() : real
        var p = try await ScriptTimeline.smokeProject(size: size.map { (width: $0.0, height: $0.1) }, codec: codec, blur: args.contains("--blur"), voice: voice, directory: dir)
        print(useTone ? "voices: tone (--tone)" : "voices: engines used = \(real.enginesUsed.sorted().joined(separator: ", ")); fallback = \(real.usingFallback)")
        // 計測用: 文字とぼかしの長さを伸ばす(--text-duration 10)
        if let d = optValue("--text-duration").flatMap(Double.init) {
            for ti in p.tracks.indices { for ci in p.tracks[ti].clips.indices where p.tracks[ti].clips[ci].type == .text || p.tracks[ti].clips[ci].type == .blur { p.tracks[ti].clips[ci].duration = d } }
        }
        if let f = optValue("--fps") { p.fps = parseFps(f) }
        if let sp = optValue("--save-project") { try p.save(to: URL(fileURLWithPath: sp)) }  // frame コマンドとの比較用
        print("clips: " + p.allClips.map { "\($0.type.rawValue)(\(String(format: "%.2f", $0.duration)))" }.joined(separator: " "))
        try await runExport(p, to: URL(fileURLWithPath: outPath))
    } catch { fail("書き出せませんでした: \(error.localizedDescription)") }
default:
    fail("usage:\n  moviecut-cli info <file.ymproj>\n  moviecut-cli new <out.ymproj>\n  moviecut-cli export <in.mcpjc> <out.mp4|out.m4a> [--range a:b|project] [--preset youtube1080|youtube1080p60|youtube4k|short|shorts|tiktok|reels|x720|x1080|light|audio|<保存したプリセット名>] [--bitrate 8(Mbps)] [--size WxH] [--fps 29.97] [--codec h264|hevc|prores422|prores422hq|prores422lt|prores422proxy|prores4444] [--container mp4|mov] [--bg #rrggbb|transparent] [--loudness [--loudness-target -14(LUFS)]]\n  moviecut-cli smoke --out <mp4> [--size WxH] [--fps 23.976] [--codec h264|hevc] [--blur] [--tone] [--save-project p.ymproj]\n  moviecut-cli speak (--voicevox <id> [--speed --pitch --intonation --pre --post --pause] | --voice <preset> [--speed]) --text <t> --out <wav>\n  moviecut-cli speakers | deps | script <script.txt> --out <p.ymproj> [--template <既存プロジェクト>] [--clean] [--size WxH] [--fps 29.97] [--bg #rrggbb|transparent] [--char <キャラ名>] [--dict <辞書.txt>] [--pre 0.03] [--post 0.03] [--pause 0.65] [--subtitle-y 0.68]\n  moviecut-cli rig-frame <フォルダ|.psd> --out <png> [--mouth あ|い|う|え|お|open|closed] [--blink] [--pick 眉=2,目=5] [--expr 名前] [--height 1080] [--bench N] [--list]\n  moviecut-cli migrate <旧形式.mcpjc> <出力.mcpjc>   (キャラの立ち絵を立ち絵素材+クリップへ移す)\n  moviecut-cli psd-info <file.psd>\n  moviecut-cli svg-info <file.svg>\n  moviecut-cli midi-info <file.mid>\n  moviecut-cli seq-info <フォルダ>\n  moviecut-cli frame <in.ymproj> --t <sec> --out <png|jpg> [--size WxH] [--bench N]\n  moviecut-cli gif <in.mcpjc> --out <x.gif> [--fps 10] [--width 480] [--range a:b|project]\n  moviecut-cli apng <in.mcpjc> --out <x.png> [--fps 15] [--width 480] [--loop 0] [--bg transparent] [--range a:b|project]\n  moviecut-cli export-ymmp <in.mcpjc> <out.ymmp>\n  moviecut-cli export-web <in.mcpjc> <out.webm|out.mp4|out.webp|out.mov> [--format webm-vp9|webm-av1|mp4-av1|webp|dnxhr-lb|dnxhr-sq|dnxhr-hq|dnxhr-hqx|dnxhr-444] [--range a:b|project] [--crf 32] [--loudness [--loudness-target -14(LUFS)]]\n  moviecut-cli export-pngwav <in.mcpjc> --out <dir> [--name base] [--range a:b|project] [--loudness [--loudness-target -14]]\n  moviecut-cli export-exo <in.mcpjc> <out.exo>\n  moviecut-cli export-fcpxml <in.mcpjc> <out.xml>\n  moviecut-cli export-edl <in.mcpjc> <out.edl>\n  moviecut-cli export-otio <in.mcpjc> <out.otio>\n  moviecut-cli import-fcpxml <in.xml> <out.mcpjc>\n  moviecut-cli import-otio <in.otio> <out.mcpjc>\n  moviecut-cli import-prproj <in.prproj> <out.mcpjc>\n  moviecut-cli sequence <in.mcpjc> --out <dir> [--format png|jpeg|heic|tiff] [--name base] [--range a:b|project] [--fps 30] [--size WxH]\n  moviecut-cli addvideo <in.ymproj> <clip.mp4> <out.ymproj>\n  moviecut-cli addimage <in.ymproj> <image.png> <out.ymproj> [--start 0] [--duration 5]\n  moviecut-cli genclips <N> <out.ymproj>\n  moviecut-cli silence <project|media> [--threshold -40] [--min 0.4] [--pad 0.1]\n  moviecut-cli scenes <project|media> [--threshold 0.35] [--interval 0.25] [--min 0.5]\n  moviecut-cli beats <project|media> [--all]\n  moviecut-cli subs <project> --out <x.srt|x.vtt>\n  moviecut-cli subtitle-check <project>\n  moviecut-cli transcribe <media|project> --out <x.srt|x.vtt|x.txt> [--clip 0] [--locale ja-JP] [--engine apple|whisper]\n  moviecut-cli chapters <project> [--color red|orange|yellow|green|blue|purple|gray|teal]\n  moviecut-cli loudness <project> [--range a:b|project]\n  moviecut-cli edit <in.mcpjc> <commands.json> <out.mcpjc>   (JSON の命令列で編集: split/delete/move/trimLeft/trimRight/addMedia/insert/overwrite)\n  moviecut-cli project-info <project>   (JSON。読み取り専用)\n  moviecut-cli ai script --theme <t> [--chars キャラ1,キャラ3] [--lines 12] --provider-cmd \"claude -p\" [--timeout 120] [--out x.txt] [--show-prompt]")
}
