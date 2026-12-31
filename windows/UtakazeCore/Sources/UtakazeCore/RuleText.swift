import Foundation

// ルールファイル（my.rule 等）のテキスト解読。
//
// 従来は MamakazeEngine.decodeRuleText が担い、CodeTable.swift も
// それを呼んでいたため、CodeTable と MamakazeEngine の間に循環
// 依存があった（移植の第1段の棚卸しで特定）。解読を独立した
// このファイルへ切り出すことで循環を解消する。
// 中身は EUC-JP で試し、だめなら UTF-8（従来どおり）。

enum RuleTextDecoder {
    /// ルールファイルのバイト列を文字列へ変換する。
    /// EUC-JP、UTF-8 の順に試し、どちらでも読めなければ nil
    static func decode(_ data: Data) -> String? {
        if let s = EucJp.decode(data) { return s }
        return String(data: data, encoding: .utf8)
    }
}
