import Foundation
import CoreImage

// MARK: - RGBずらし(赤と青を反対方向へ画素単位でずらす)

/// RGBずらし(音MAD向け): 赤を +方向、青を −方向へ `amount` 画素ずらし、緑は動かさない(色収差・色ずれ)。
/// - 方向(引数 `direction`): 0 = 水平(赤が右・青が左)、1 = 垂直(赤が上・青が下)。
/// ずらし量は整数画素に丸めて平行移動だけで作るので、補間のにじみは出ない。端は `clampedToExtent` で延ばし、透明な穴は出さない。
/// 透明度は「ずらさない元の透明度、ずらした赤、ずらした青」の最大値。各チャンネルをずらして最大値合成するので、
/// 透明部分のあるクリップ(文字・PNG)でも、ずれた赤・青の縁が図形の外へ残り、半透明の縁が二重に暗くならない。不透明な絵では従来と同じ。
public enum RGBShift {
    public enum Direction: Int, CaseIterable, Sendable {
        case horizontal = 0, vertical = 1
        public var label: String { self == .horizontal ? "水平" : "垂直" }
    }

    public static func direction(value: Double) -> Direction {
        guard value.isFinite else { return .horizontal }
        return Direction(rawValue: min(max(Int(value.rounded()), 0), 1)) ?? .horizontal
    }

    public static func apply(_ image: CIImage, amount: Double, direction: Direction) -> CIImage {
        let rect = image.extent
        guard !rect.isInfinite, !rect.isEmpty, amount.isFinite else { return image }
        let d = CGFloat(amount.rounded())
        guard d != 0 else { return image }
        // 出力の透明度 = max(緑層=ずらさない元の透明度, ずらした赤 R', ずらした青 B')。
        // 赤・青の層は「そのチャンネルの値」だけを透明度に持つので、値が 0 のチャンネルは何も描かず、ずれた先に黒い縁が出ない
        // (赤い文字なら青の層は空)。白い図形や不透明な絵では、チャンネル値 = 透明度なので従来と同じ結果になる。
        // CIColorMatrix は straight alpha で計算して premultiply し直すため、premultiplied の値(R·a)を取り出せるよう
        // 不透明な黒の上に重ねてから(premultiplied = straight になる)、色は定数・透明度だけをチャンネル値にする。
        let flat = image.clampedToExtent()
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
        let opaque = flat.composited(over: black)
        func moved(_ img: CIImage, _ shift: CGFloat) -> CIImage {
            img.transformed(by: direction == .horizontal ? CGAffineTransform(translationX: shift, y: 0) : CGAffineTransform(translationX: 0, y: shift))
        }
        func fringe(red: Bool, shift: CGFloat) -> CIImage {
            let a = red ? CIVector(x: 1, y: 0, z: 0, w: 0) : CIVector(x: 0, y: 0, z: 1, w: 0)
            let bias = red ? CIVector(x: 1, y: 0, z: 0, w: 0) : CIVector(x: 0, y: 0, z: 1, w: 0)
            return moved(opaque, shift).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": a, "inputBiasVector": bias])
        }
        let green = flat.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
        let merged = fringe(red: true, shift: d)
            .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: green])
            .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: fringe(red: false, shift: -d)])
        return merged.cropped(to: rect)
    }
}

// MARK: - グリッチ(水平の帯ごとに横へずらす)

/// グリッチ(音MAD向け): 画面(クリップ枠)を水平の帯(スライス)に分け、帯ごとに横方向へずらす。
/// 帯ごとのずれは「seed とフレーム時刻の刻み」から決まる決定的な擬似乱数(SplitMix64)で、同じ入力・引数・時刻なら必ず同じ絵になる。
/// 引数 `fixed`(0/1)が 1 のときは刻みを混ぜず seed だけで形を決める(全フレーム同じ形)。
public enum GlitchEffect {
    /// 時刻の刻み(1 秒あたり)。クリップ時刻をこの刻みに切り捨てて乱数の種に混ぜる。
    public static let ticksPerSecond = 60.0

    /// 時刻(クリップ頭からの秒)→ 刻み番号。境界の浮動小数誤差で 1 つずれないよう小さな下駄を履かせる。
    public static func tick(atClipTime t: Double) -> Int {
        guard t.isFinite else { return 0 }
        return Int((t * ticksPerSecond + 1e-4).rounded(.down))
    }

    /// 帯ごとの横ずれ(画素、右が正)。上の帯から順に `bands` 個。各値は -maxShift〜+maxShift の整数。
    public static func shifts(bands: Int, maxShift: Double, seed: Int, tick: Int) -> [Int] {
        let n = max(bands, 0)
        guard n > 0 else { return [] }
        var rng = SplitMix64(seed: UInt64(bitPattern: Int64(seed)) &* 0x9E3779B97F4A7C15 ^ UInt64(bitPattern: Int64(tick)) &* 0xD6E8FEB86659FD93)
        let m = maxShift.isFinite ? max(maxShift, 0) : 0
        return (0..<n).map { _ in Int((((rng.nextUnit() * 2) - 1) * m).rounded()) }
    }

    /// 帯の境界の行(画素、上端から数えた本数。0 と高さを含む `bands + 1` 個)。
    static func rowEdges(height: Int, bands: Int) -> [Int] {
        (0...bands).map { Int((Double($0) * Double(height) / Double(bands)).rounded()) }
    }

    public static func apply(_ image: CIImage, bounds: CGRect, bands: Int, maxShift: Double, seed: Int, tick: Int) -> CIImage {
        let rect = image.extent
        guard !rect.isInfinite, !rect.isEmpty, !bounds.isEmpty, !bounds.isInfinite, maxShift > 0 else { return image }
        let h = Int(bounds.height.rounded())
        let n = min(max(bands, 1), max(h, 1))
        let dx = shifts(bands: n, maxShift: maxShift, seed: seed, tick: tick)
        guard dx.contains(where: { $0 != 0 }) else { return image }
        let edges = rowEdges(height: h, bands: n)
        let top = bounds.maxY.rounded()   // 枠の上端(CI 座標)を画素の格子へ
        let src = image.clampedToExtent()
        var out = src.cropped(to: rect)
        for i in 0..<n where dx[i] != 0 {
            // 上端の帯は絵の上端まで、下端の帯は絵の下端まで伸ばす(枠の外も穴にしない)。
            let yTop = i == 0 ? rect.maxY : top - CGFloat(edges[i])
            let yBottom = i == n - 1 ? rect.minY : top - CGFloat(edges[i + 1])
            guard yTop > yBottom else { continue }
            let band = CGRect(x: rect.minX, y: yBottom, width: rect.width, height: yTop - yBottom)
            out = src.transformed(by: CGAffineTransform(translationX: CGFloat(dx[i]), y: 0)).cropped(to: band).composited(over: out)
        }
        return out.cropped(to: rect)
    }
}
