import Foundation

// EUC-JP の自前デコーダ（詩風・窓 移植の第2段）。
//
// それまで MamakazeEngine が CFString（Core Foundation）の
// EUC_JP 変換で読んでいたルールファイルを、共通部だけで読める
// ようにするための置き換え。変換の挙動は CFString の実測
// （2026-12-31、Mac Studio で全点照合）と一致させる：
//
//   * 0x00–0x7F はそのまま（0x5C は U+005C、0x7E は U+007E）
//   * 0x8E＋1バイトは JIS X 0201 半角カナの扱いで、
//     U+FF61＋(第2バイト−0xA1)。CFString は第2バイトの範囲を
//     検査せず全バイト値でこの式の値を返すため、そのまま再現する
//   * 0xA1–0xFE＋0xA1–0xFE は JIS X 0208（表は EucJpTable）
//   * 0x8F（JIS X 0212 の導入）は CFString が一切変換できない
//     ため、現れた時点で失敗
//   * 未定義点・範囲外のバイト・末尾で切れた列が1つでもあれば
//     全体を nil にする（CFString の全有全無と一致）

enum EucJp {

    /// EUC-JP のバイト列を文字列へ変換する。変換できない場合は nil
    static func decode(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            switch b {
            case 0x00...0x7F:
                scalars.append(UnicodeScalar(b))
                i += 1
            case 0x8E:
                guard i + 1 < bytes.count else { return nil }
                // CFString の実測どおり、第2バイトを範囲検査せず
                // U+FF61＋(b−0xA1) へ写す（b が小さいと U+FF61 より
                // 前の値になる。それも実測どおり）
                let v = 0xFF61 + Int(bytes[i + 1]) - 0xA1
                guard v >= 0, let s = UnicodeScalar(UInt32(v)) else { return nil }
                scalars.append(s)
                i += 2
            case 0xA1...0xFE:
                guard i + 1 < bytes.count else { return nil }
                let b2 = bytes[i + 1]
                guard (0xA1...0xFE).contains(b2) else { return nil }
                let v = tableValue(ku: Int(b) - 0xA1, ten: Int(b2) - 0xA1)
                guard v != 0, let s = UnicodeScalar(v) else { return nil }
                scalars.append(s)
                i += 2
            default:
                // 0x80–0x8D、0x8F、0x90–0xA0、0xFF は変換できない
                return nil
            }
        }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// JIS X 0208 の表引き。ku／ten は 0 始まり（区−1／点−1）。
    /// 未定義点は 0 を返す
    private static func tableValue(ku: Int, ten: Int) -> UInt32 {
        let hex = EucJpTable.jisX0208Hex
        let index = (ku * 94 + ten) * 4
        let start = hex.index(hex.startIndex, offsetBy: index)
        let end = hex.index(start, offsetBy: 4)
        return UInt32(hex[start..<end], radix: 16) ?? 0
    }
}
