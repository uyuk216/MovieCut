import Foundation
import CoreVideo

// HDR 書き出しの 1 コマ変換(第7波 配線): 8bit の SDR(Rec.709・sRGB 符号化)の作業結果 →
// BT.2020 の PQ/HLG 10bit(ARGB2101010 LE パック)。作業空間は Rec.709 固定のまま、書き出しの出口だけで変える部分実装。
// 変換: 8bit 値 → SDR の輝度(`HdrTransfer.sdrEOTF`、100 nits 基準)→ 線形で Rec.709→BT.2020 → 各チャンネルを
// `HdrTransfer.encodeLuminance` で符号化 → 10bit。写像は表引き(輝度側 4096 刻みの線形補間)なので、毎コマ同じ結果。
// 近似: SDR の EOTF は指数 2.4(`HdrTransfer` のコメントどおり)。sRGB 区分式との差・OOTF は扱わない。
// 文字まわりには触らない。

public struct HdrFrameConverter: Sendable {
    public let transfer: HdrTransferFunction
    public let peakNits: Double
    /// 8bit の符号値 → SDR の輝度(0...1。1 = 100 nits)
    private let decode: [Double]
    /// 輝度(0...1。1 = 100 nits)→ 10bit 符号(0...1023 の小数)。4097 点
    private let encode: [Double]
    private static let tableSize = 4096

    public init(transfer: HdrTransferFunction, peakNits: Double) {
        self.transfer = transfer
        self.peakNits = peakNits
        decode = (0..<256).map { HdrTransfer.sdrEOTF(Double($0) / 255) / HdrTransfer.sdrPeakNits }
        // 線形の輝度が 1(= SDR 白)を少し超えることがある(BT.2020 への行列で)ので、上限は 1.0 に丸めて符号化する
        encode = (0...Self.tableSize).map { i in
            let lum = Double(i) / Double(Self.tableSize) * HdrTransfer.sdrPeakNits
            return HdrTransfer.encodeLuminance(lum, transfer: transfer, peakNits: peakNits) * 1023
        }
    }

    /// Rec.709 の線形 RGB → BT.2020 の線形 RGB(両方 D65)。
    static let toRec2020: [[Double]] = [
        [0.6274039, 0.3292830, 0.0433131],
        [0.0690973, 0.9195404, 0.0113623],
        [0.0163914, 0.0880133, 0.8955953],
    ]

    /// 1 画素(8bit の R・G・B)→ 10bit の R・G・B。
    public func convert(r: UInt8, g: UInt8, b: UInt8) -> (r: UInt32, g: UInt32, b: UInt32) {
        let lr = decode[Int(r)], lg = decode[Int(g)], lb = decode[Int(b)]
        let m = Self.toRec2020
        return (code(m[0][0] * lr + m[0][1] * lg + m[0][2] * lb),
                code(m[1][0] * lr + m[1][1] * lg + m[1][2] * lb),
                code(m[2][0] * lr + m[2][1] * lg + m[2][2] * lb))
    }

    private func code(_ lum: Double) -> UInt32 {
        let x = min(max(lum, 0), 1) * Double(Self.tableSize)
        let i = min(Int(x), Self.tableSize - 1)
        let f = x - Double(i)
        let v = encode[i] * (1 - f) + encode[i + 1] * f
        return UInt32(min(max(v.rounded(), 0), 1023))
    }

    /// BGRA(premultipliedFirst・リトルエンディアン。不透明な背景を想定)の 1 コマ → ARGB2101010 LE パックへ書く。
    /// 事前乗算は不透明なコマでは無関係。透明が残る画素は黒の上に重なった値として扱う(事前乗算のまま使う)。
    public func convertFrame(src: UnsafePointer<UInt8>, srcBytesPerRow: Int, width: Int, height: Int,
                             dst: UnsafeMutablePointer<UInt8>, dstBytesPerRow: Int) {
        for y in 0..<height {
            let s = src + y * srcBytesPerRow
            let d = UnsafeMutableRawPointer(dst + y * dstBytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                // メモリ上は B, G, R, A の順
                let c = convert(r: s[x * 4 + 2], g: s[x * 4 + 1], b: s[x * 4])
                d[x] = (3 << 30) | (c.r << 20) | (c.g << 10) | c.b
            }
        }
    }

    // MARK: 書き出しの記述

    /// 動画ファイルに記録する色の性質(AVVideoColorProperties 用の文字列)。
    public var colorPrimaries: String { "ITU_R_2020" }
    public var transferFunctionName: String { transfer == .pq ? "SMPTE_ST_2084_PQ" : "ITU_R_2100_HLG" }

    /// マスタリング表示(ST 2086)を 24 バイトのメタデータにする(緑・青・赤・白色点・最大・最小。ビッグエンディアン)。
    /// 色度は 0.00002 単位、輝度は 0.0001 cd/m² 単位。
    public static func masteringDisplayData(_ m: HdrMasteringDisplay) -> Data {
        func u16(_ v: Double) -> [UInt8] { let n = UInt16(min(max((v / 0.00002).rounded(), 0), 65535)); return [UInt8(n >> 8), UInt8(n & 0xFF)] }
        func u32(_ v: Double) -> [UInt8] {
            let n = UInt32(min(max((v / 0.0001).rounded(), 0), Double(UInt32.max)))
            return [UInt8(n >> 24), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
        }
        var out: [UInt8] = []
        for p in [m.green, m.blue, m.red, m.white] { out += u16(p.x) + u16(p.y) }
        out += u32(m.maxLuminance) + u32(m.minLuminance)
        return Data(out)
    }

    /// コンテンツライトレベル(MaxCLL・MaxFALL。各 16 ビット・ビッグエンディアンの nits)を 4 バイトにする。どちらかが無ければ nil。
    public static func contentLightLevelData(maxCLL: Double?, maxFALL: Double?) -> Data? {
        guard let cll = maxCLL, let fall = maxFALL else { return nil }
        func u16(_ v: Double) -> [UInt8] { let n = UInt16(min(max(v.rounded(), 0), 65535)); return [UInt8(n >> 8), UInt8(n & 0xFF)] }
        return Data(u16(cll) + u16(fall))
    }
}
