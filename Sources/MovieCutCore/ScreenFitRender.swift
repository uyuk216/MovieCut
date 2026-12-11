import Foundation
import CoreGraphics

// 当てはめの描画(仕様12 §4・§8・§9・§10)。素材の絵を領域の形に合わせて変形し、
// キャンバスと同じ大きさの透明な絵にして返す。プレビューも書き出しも同じ
// `Renderer` を通るので、結果は一致する。最終合成は従来どおり CGContext で、
// Core Image の段(エフェクト・ぼかし)だけが Metal 経路に載る既存構成のため、
// 当てはめ有無で GPU 不適格条件は変わらない(黙って消えることはない)。
//
// 方式:
// - 四角 + 奥行きに合わせる(perspective): ホモグラフィで透視変形(既存コーナーピンと同方式)。
// - 四角 + 見え方そのまま(flat): 歪めず外接矩形へ収め、四角の輪郭で切り抜く。
// - 多角形: 三角形分割してテクスチャを張る(頂点の読み位置は外接矩形基準)。
// - メッシュ: 格子セルごとにホモグラフィで変形。
// - 丸 + 形にくり抜く(clip): 歪めず楕円の輪郭で切り抜く。
// - 丸 + 曲がりに合わせて巻く(wrap): 円柱/球面状に読み位置を進め、端が曲面に沿う。
// - 任意輪郭(contour): 輪郭でくり抜くのが基本。方式は既存の quadMode / curveMode を流用し、
//   優先順は 巻く(wrap) > 奥行きに合わせる(perspective、輪郭から推定した四隅へ透視) >
//   見え方そのまま・くり抜く(flat/clip、外接範囲基準)。いずれも輪郭クリップ付きの近似。
// - 顔(anchorKind=face): 素材は顔の範囲の四角形へ通常どおり当てはめる(呼び出し側が
//   範囲の四点へ変換)。モザイク/ぼかしは `renderFaceEffect` で土台のその範囲へ掛ける。
// 余白(fit の余り・余白幅)は透明/背景色/ぼかし(素材を小さくした絵)で埋める。
// 縁のぼかし・明るさ・色味寄せ・反射は画素ごとに掛ける。

public enum ScreenFitRender {
    /// 素材を領域へ当てはめた絵。形が使えないときは nil。
    /// - baseAverage: 土台映像の平均色(0〜1)。色味寄せに使う。無ければ nil。
    public static func render(source: CGImage, region: ScreenFitRegion, points: [PlanePoint],
                              canvasWidth: Int, canvasHeight: Int,
                              baseAverage: (r: Double, g: Double, b: Double)? = nil) -> CGImage? {
        guard canvasWidth > 0, canvasHeight > 0, source.width > 0, source.height > 0,
              region.pointsAreValid(points) else { return nil }
        let sampler = PixelSampler(image: source)
        guard let sampler else { return nil }
        // 余白のぼかし用に、素材を小さくした絵(ぼかしの代わり)を用意する
        let blurred = region.marginMode == "blur" ? PixelSampler(image: downscaled(source, maxSide: 24) ?? source) : nil
        let marginColor = parseHexColor(region.marginColorOrDefault)
        let marginRGB = marginColor.flatMap { c -> (Double, Double, Double)? in
            guard let comp = c.components, comp.count >= 3 else { return nil }
            return (Double(comp[0]), Double(comp[1]), Double(comp[2]))
        } ?? (0, 0, 0)

        let sourceAspect = Double(source.width) / Double(source.height)
        // 領域の縦横比(キャンバスの画素での幅/高さ)。収め方の判定に使う
        let bbox = shapeBounds(region: region, points: points)
        let regionAspect = max((bbox.maxX - bbox.minX) * Double(canvasWidth), 1)
            / max((bbox.maxY - bbox.minY) * Double(canvasHeight), 1)

        // 画素ごとの「領域の中の位置(0〜1)と縁までの近さ」を返す写像を作る
        guard let locate = makeLocator(region: region, points: points) else { return nil }

        let w = canvasWidth, h = canvasHeight
        var dst = [UInt8](repeating: 0, count: w * h * 4)
        let x0 = max(0, Int((bbox.minX * Double(w)).rounded(.down)))
        let x1 = min(w - 1, Int((bbox.maxX * Double(w)).rounded(.up)))
        let y0 = max(0, Int((bbox.minY * Double(h)).rounded(.down)))
        let y1 = min(h - 1, Int((bbox.maxY * Double(h)).rounded(.up)))
        guard x1 >= x0, y1 >= y0 else { return nil }
        let feather = region.featherOrDefault
        for py in y0...y1 {
            for px in x0...x1 {
                let p = PlanePoint(x: (Double(px) + 0.5) / Double(w), y: (Double(py) + 0.5) / Double(h))
                guard let loc = locate(p) else { continue }
                // 縁のぼかし: 縁に近いほど薄くする
                var alpha = 1.0
                if feather > 0 {
                    alpha = min(max(loc.edgeDistance / feather, 0), 1)
                    if alpha <= 0 { continue }
                }
                let di = (py * w + px) * 4
                if let uv = ScreenFitMath.sourceUV(regionU: loc.u, regionV: loc.v,
                                                   sourceAspect: sourceAspect,
                                                   regionAspect: regionAspect, region: region) {
                    var rgba = sampler.sample(u: uv.u, v: uv.v)
                    rgba = adjust(rgba, region: region, u: loc.u, v: loc.v, baseAverage: baseAverage)
                    write(&dst, at: di, rgba: rgba, alpha: alpha)
                } else {
                    // 余白
                    switch region.marginMode {
                    case "color":
                        write(&dst, at: di, rgba: (marginRGB.0, marginRGB.1, marginRGB.2, 1), alpha: alpha)
                    case "blur":
                        if let blurred {
                            let rgba = blurred.sample(u: min(max(loc.u, 0), 1), v: min(max(loc.v, 0), 1))
                            write(&dst, at: di, rgba: rgba, alpha: alpha)
                        }
                    default:
                        break   // 透明のまま
                    }
                }
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &dst, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        return ctx.makeImage()
    }

    /// 顔のモザイク/ぼかし。土台の絵の、顔の範囲(faceRange)の四角形の中だけを
    /// モザイクまたはぼかしにした、キャンバス大の透明な絵を返す(土台の上に重ねる)。
    /// 当てる素材は不要。範囲の外は透明なので、土台の絵がそのまま見える。
    public static func renderFaceEffect(base: CGImage, region: ScreenFitRegion,
                                        points: [PlanePoint],
                                        canvasWidth: Int, canvasHeight: Int) -> CGImage? {
        guard canvasWidth > 0, canvasHeight > 0, region.isFaceEffectOnly,
              let quad = ScreenFitMath.faceRangeQuad(points: points, range: region.faceRange),
              PlanarQuad(corners: quad).isValid,
              let sampler = PixelSampler(image: base) else { return nil }
        let bbox = ScreenFitMath.bounds(of: quad) ?? (0, 0, 1, 1)
        let w = canvasWidth, h = canvasHeight
        // モザイクのブロックとぼかしの半径は、既存顔ぼかしの大きさ感(1080p基準)と
        // 顔の大きさの両方で決める(小さいキャンバス・小さい顔でも効果が見えるように)
        let faceBounds = ScreenFitMath.bounds(of: points) ?? bbox
        let faceWidthPx = (faceBounds.maxX - faceBounds.minX) * Double(w)
        let faceHeightPx = (faceBounds.maxY - faceBounds.minY) * Double(h)
        let blockPx = max(4.0, FaceBlur.blockSize(strength: 0.7, scale: Double(h) / 1080),
                          faceWidthPx / 8)
        let blurRadiusPx = max(2.0, FaceBlur.sigma(strength: 0.7, scale: Double(h) / 1080),
                               faceHeightPx * 0.10)
        var dst = [UInt8](repeating: 0, count: w * h * 4)
        let x0 = max(0, Int((bbox.minX * Double(w)).rounded(.down)))
        let x1 = min(w - 1, Int((bbox.maxX * Double(w)).rounded(.up)))
        let y0 = max(0, Int((bbox.minY * Double(h)).rounded(.down)))
        let y1 = min(h - 1, Int((bbox.maxY * Double(h)).rounded(.up)))
        guard x1 >= x0, y1 >= y0 else { return nil }
        // 縁が硬く見えないよう、最低限の縁ぼかしを掛ける
        let feather = max(region.featherOrDefault, 0.02)
        for py in y0...y1 {
            for px in x0...x1 {
                let p = PlanePoint(x: (Double(px) + 0.5) / Double(w), y: (Double(py) + 0.5) / Double(h))
                guard ScreenFitMath.pointInPolygon(p, quad) else { continue }
                var alpha = region.opacityOrDefault
                if feather > 0 {
                    alpha *= min(max(edgeDistance(p, polygon: quad) / feather, 0), 1)
                    if alpha <= 0 { continue }
                }
                let rgba: (Double, Double, Double, Double)
                if region.faceEffect == "blur" {
                    // 周囲を重み付きで平均する(ガウスぼかしの近似)
                    var acc = (0.0, 0.0, 0.0, 0.0), weightSum = 0.0
                    for oy in [-1.0, -0.5, 0.0, 0.5, 1.0] {
                        for ox in [-1.0, -0.5, 0.0, 0.5, 1.0] {
                            let weight = exp(-(ox * ox + oy * oy) * 1.5)
                            let c = sampler.sample(
                                u: min(max(p.x + ox * blurRadiusPx / Double(w), 0), 1),
                                v: min(max(p.y + oy * blurRadiusPx / Double(h), 0), 1))
                            acc.0 += c.0 * weight; acc.1 += c.1 * weight
                            acc.2 += c.2 * weight; acc.3 += c.3 * weight
                            weightSum += weight
                        }
                    }
                    rgba = (acc.0 / weightSum, acc.1 / weightSum,
                            acc.2 / weightSum, acc.3 / weightSum)
                } else {
                    // ブロック内の平均色で塗る(中心1点だと目などがそのまま残る)
                    let bx = (Double(px) / blockPx).rounded(.down) * blockPx
                    let by = (Double(py) / blockPx).rounded(.down) * blockPx
                    var acc = (0.0, 0.0, 0.0, 0.0)
                    for oy in [0.25, 0.5, 0.75] {
                        for ox in [0.25, 0.5, 0.75] {
                            let c = sampler.sample(
                                u: min(max((bx + blockPx * ox) / Double(w), 0), 1),
                                v: min(max((by + blockPx * oy) / Double(h), 0), 1))
                            acc.0 += c.0; acc.1 += c.1; acc.2 += c.2; acc.3 += c.3
                        }
                    }
                    rgba = (acc.0 / 9, acc.1 / 9, acc.2 / 9, acc.3 / 9)
                }
                write(&dst, at: (py * w + px) * 4, rgba: (rgba.0, rgba.1, rgba.2, 1), alpha: alpha)
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &dst, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        return ctx.makeImage()
    }

    /// 点から多角形の縁までの距離(正規化座標)。縁ぼかし用。
    static func edgeDistance(_ p: PlanePoint, polygon: [PlanePoint]) -> Double {
        var best = Double.greatestFiniteMagnitude
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let f = len2 > 1e-18 ? min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / len2, 0), 1) : 0
            best = min(best, hypot(p.x - (a.x + dx * f), p.y - (a.y + dy * f)))
        }
        return best
    }

    /// 土台の絵の、領域の外接矩形の中の平均色(色味寄せ用)。粗く間引いて測る。
    public static func averageColor(of image: CGImage, region: ScreenFitRegion,
                                    points: [PlanePoint]) -> (r: Double, g: Double, b: Double)? {
        guard let sampler = PixelSampler(image: image) else { return nil }
        let b = shapeBounds(region: region, points: points)
        var sr = 0.0, sg = 0.0, sb = 0.0, n = 0.0
        let steps = 16
        for i in 0..<steps {
            for j in 0..<steps {
                let u = b.minX + (b.maxX - b.minX) * (Double(i) + 0.5) / Double(steps)
                let v = b.minY + (b.maxY - b.minY) * (Double(j) + 0.5) / Double(steps)
                guard u >= 0, u <= 1, v >= 0, v <= 1 else { continue }
                let c = sampler.sample(u: u, v: v)
                sr += c.0; sg += c.1; sb += c.2; n += 1
            }
        }
        guard n > 0 else { return nil }
        return (sr / n, sg / n, sb / n)
    }

    // MARK: - 形ごとの写像

    /// 形の外接矩形(正規化座標)。楕円は中心±半径。
    static func shapeBounds(region: ScreenFitRegion, points: [PlanePoint])
        -> (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        if region.shapeKind == .ellipse, points.count == 2 {
            let rx = abs(points[1].x - points[0].x), ry = abs(points[1].y - points[0].y)
            return (points[0].x - rx, points[0].y - ry, points[0].x + rx, points[0].y + ry)
        }
        return ScreenFitMath.bounds(of: points) ?? (0, 0, 1, 1)
    }

    /// キャンバスの点 → 領域の中の位置(u, v は 0〜1)と、縁までの距離(領域に対する割合)。
    /// 領域の外は nil。
    static func makeLocator(region: ScreenFitRegion, points: [PlanePoint])
        -> ((PlanePoint) -> (u: Double, v: Double, edgeDistance: Double)?)? {
        let bbox = shapeBounds(region: region, points: points)
        let bw = max(bbox.maxX - bbox.minX, 1e-9), bh = max(bbox.maxY - bbox.minY, 1e-9)
        func bboxUV(_ p: PlanePoint) -> (u: Double, v: Double) {
            ((p.x - bbox.minX) / bw, (p.y - bbox.minY) / bh)
        }
        func edgeDist(u: Double, v: Double) -> Double { min(u, 1 - u, v, 1 - v) }

        switch region.shapeKind {
        case .quad where region.quadMode == "perspective":
            let quad = PlanarQuad(corners: points)
            let unit = PlanarQuad(topLeft: PlanePoint(x: 0, y: 0), topRight: PlanePoint(x: 1, y: 0),
                                  bottomRight: PlanePoint(x: 1, y: 1), bottomLeft: PlanePoint(x: 0, y: 1))
            guard let inv = PlanarMath.homography(from: quad, to: unit) else { return nil }
            return { p in
                guard let q = PlanarMath.apply(inv, to: p), q.x >= 0, q.x <= 1, q.y >= 0, q.y <= 1 else { return nil }
                return (q.x, q.y, edgeDist(u: q.x, v: q.y))
            }
        case .quad, .polygon:
            // flat の四角と多角形: 歪めず外接矩形へ収め、輪郭で切り抜く。
            // 多角形は三角形分割して張る(頂点の読み位置は外接矩形基準なので、
            // 凹んだ形でも輪郭の内側だけに絵が入る)。
            let tris = ScreenFitMath.triangulate(points)
            let vertexUV = points.map { bboxUV($0) }
            return { p in
                for (ia, ib, ic) in tris {
                    guard let w = ScreenFitMath.barycentric(p, points[ia], points[ib], points[ic]) else { continue }
                    let u = w.wa * vertexUV[ia].u + w.wb * vertexUV[ib].u + w.wc * vertexUV[ic].u
                    let v = w.wa * vertexUV[ia].v + w.wb * vertexUV[ib].v + w.wc * vertexUV[ic].v
                    return (u, v, edgeDist(u: u, v: v))
                }
                return nil
            }
        case .contour:
            // 任意輪郭: 輪郭でくり抜くのが基本。巻く > 奥行き > 見え方そのまま の優先順
            // (quadMode / curveMode の流用。いずれも近似で、輪郭クリップは常に掛ける)。
            let outline = ScreenFitMath.smoothContour(points, amount: region.contourSmoothOrDefault)
            guard outline.count >= 3 else { return nil }
            let ob = ScreenFitMath.bounds(of: outline) ?? bbox
            let obw = max(ob.maxX - ob.minX, 1e-9), obh = max(ob.maxY - ob.minY, 1e-9)
            let wrap = region.curveMode == "wrap"
            let strength = region.curveStrengthOrDefault
            var inv: [[Double]]?
            if !wrap, region.quadMode == "perspective",
               let corners = ScreenFitMath.estimatedQuad(of: outline) {
                let unit = PlanarQuad(topLeft: PlanePoint(x: 0, y: 0), topRight: PlanePoint(x: 1, y: 0),
                                      bottomRight: PlanePoint(x: 1, y: 1), bottomLeft: PlanePoint(x: 0, y: 1))
                inv = PlanarMath.homography(from: PlanarQuad(corners: corners), to: unit)
            }
            return { p in
                guard ScreenFitMath.pointInPolygon(p, outline) else { return nil }
                let edge = edgeDistance(p, polygon: outline) / max(obw, obh)
                if wrap {
                    // 外接範囲の中心基準で曲面に巻く(楕円の巻きと同じ読み位置の進め方)
                    let dx = (p.x - (ob.minX + obw / 2)) / (obw / 2)
                    let dy = (p.y - (ob.minY + obh / 2)) / (obh / 2)
                    let uv = ScreenFitMath.wrapUV(dx: dx, dy: dy, strength: strength)
                    return (uv.u, uv.v, edge)
                }
                if let inv, let q = PlanarMath.apply(inv, to: p) {
                    return (min(max(q.x, 0), 1), min(max(q.y, 0), 1), edge)
                }
                // 見え方そのまま収める / 形にくり抜く: 外接範囲基準で歪めない
                return ((p.x - ob.minX) / obw, (p.y - ob.minY) / obh, edge)
            }
        case .mesh:
            let cols = region.meshColsOrDefault, rows = region.meshRowsOrDefault
            guard points.count == cols * rows, cols >= 2, rows >= 2 else { return nil }
            // セルごとに、セルの四角→単位四角のホモグラフィを先に作る
            var cells: [(inv: [[Double]], u0: Double, v0: Double, du: Double, dv: Double)] = []
            let unit = PlanarQuad(topLeft: PlanePoint(x: 0, y: 0), topRight: PlanePoint(x: 1, y: 0),
                                  bottomRight: PlanePoint(x: 1, y: 1), bottomLeft: PlanePoint(x: 0, y: 1))
            for r in 0..<(rows - 1) {
                for c in 0..<(cols - 1) {
                    let cell = PlanarQuad(corners: [
                        points[r * cols + c], points[r * cols + c + 1],
                        points[(r + 1) * cols + c + 1], points[(r + 1) * cols + c],
                    ])
                    guard cell.isValid, let inv = PlanarMath.homography(from: cell, to: unit) else { continue }
                    cells.append((inv, Double(c) / Double(cols - 1), Double(r) / Double(rows - 1),
                                  1 / Double(cols - 1), 1 / Double(rows - 1)))
                }
            }
            guard !cells.isEmpty else { return nil }
            return { p in
                for cell in cells {
                    guard let q = PlanarMath.apply(cell.inv, to: p),
                          q.x >= -0.001, q.x <= 1.001, q.y >= -0.001, q.y <= 1.001 else { continue }
                    let u = cell.u0 + min(max(q.x, 0), 1) * cell.du
                    let v = cell.v0 + min(max(q.y, 0), 1) * cell.dv
                    return (u, v, edgeDist(u: u, v: v))
                }
                return nil
            }
        case .ellipse:
            guard points.count == 2 else { return nil }
            let center = points[0]
            let rx = max(abs(points[1].x - center.x), 1e-9)
            let ry = max(abs(points[1].y - center.y), 1e-9)
            let wrap = region.curveMode == "wrap"
            let strength = region.curveStrengthOrDefault
            return { p in
                let dx = (p.x - center.x) / rx, dy = (p.y - center.y) / ry
                let r2 = dx * dx + dy * dy
                guard r2 <= 1 else { return nil }
                let edge = 1 - r2.squareRoot()
                if wrap {
                    let uv = ScreenFitMath.wrapUV(dx: dx, dy: dy, strength: strength)
                    return (uv.u, uv.v, edge / 2)
                }
                return (0.5 + dx / 2, 0.5 + dy / 2, edge / 2)
            }
        }
    }

    // MARK: - 色の調整

    /// 明るさ・色味寄せ・反射を掛ける。rgba は premultiplied でない素の値(0〜1)。
    static func adjust(_ rgba: (Double, Double, Double, Double), region: ScreenFitRegion,
                       u: Double, v: Double,
                       baseAverage: (r: Double, g: Double, b: Double)?) -> (Double, Double, Double, Double) {
        var (r, g, b, a) = rgba
        let brightness = region.brightnessOrDefault
        if brightness != 0 {
            let f = 1 + brightness
            r *= f; g *= f; b *= f
        }
        let tint = region.tintStrengthOrDefault
        if tint > 0, let base = baseAverage {
            // 土台の平均色へ寄せる(強さ1でも半分まで。絵が潰れないように)
            let k = tint * 0.5
            r += (base.r - r) * k; g += (base.g - g) * k; b += (base.b - b) * k
        }
        let reflection = region.reflectionOrDefault
        if reflection > 0 {
            // 斜めの映り込みの帯(画面らしさ)
            let band = max(0, 1 - abs((u + v) / 2 - 0.35) * 3)
            let add = reflection * 0.35 * band
            r += add; g += add; b += add
        }
        return (min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1), a)
    }

    static func write(_ dst: inout [UInt8], at di: Int,
                      rgba: (Double, Double, Double, Double), alpha: Double) {
        let a = min(max(rgba.3 * alpha, 0), 1)
        dst[di] = UInt8(min(max((rgba.0 * a * 255).rounded(), 0), 255))
        dst[di + 1] = UInt8(min(max((rgba.1 * a * 255).rounded(), 0), 255))
        dst[di + 2] = UInt8(min(max((rgba.2 * a * 255).rounded(), 0), 255))
        dst[di + 3] = UInt8(min(max((a * 255).rounded(), 0), 255))
    }

    static func downscaled(_ image: CGImage, maxSide: Int) -> CGImage? {
        let scale = min(1, Double(maxSide) / Double(max(image.width, image.height)))
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

/// 画像の画素を双線形で読む。premultiplied のまま混ぜ、素の rgba(0〜1)で返す。
struct PixelSampler {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init?(image: CGImage) {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        width = w; height = h; pixels = buf
    }

    func sample(u: Double, v: Double) -> (Double, Double, Double, Double) {
        let cx = min(max(u * Double(width) - 0.5, 0), Double(width - 1))
        let cy = min(max(v * Double(height) - 0.5, 0), Double(height - 1))
        let x0 = Int(cx.rounded(.down)), y0 = Int(cy.rounded(.down))
        let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let fx = cx - Double(x0), fy = cy - Double(y0)
        var out = (0.0, 0.0, 0.0, 0.0)
        let corners: [(Int, Int, Double)] = [
            (x0, y0, (1 - fx) * (1 - fy)), (x1, y0, fx * (1 - fy)),
            (x0, y1, (1 - fx) * fy), (x1, y1, fx * fy),
        ]
        for (x, y, weight) in corners {
            let i = (y * width + x) * 4
            out.0 += Double(pixels[i]) / 255 * weight
            out.1 += Double(pixels[i + 1]) / 255 * weight
            out.2 += Double(pixels[i + 2]) / 255 * weight
            out.3 += Double(pixels[i + 3]) / 255 * weight
        }
        // premultiplied を素の値に戻す(透明な所は色を 0 に)
        if out.3 > 1e-6 {
            out.0 = min(out.0 / out.3, 1); out.1 = min(out.1 / out.3, 1); out.2 = min(out.2 / out.3, 1)
        } else {
            out = (0, 0, 0, 0)
        }
        return out
    }
}
