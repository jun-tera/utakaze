// swift-tools-version:5.9
import PackageDescription

// 詩風の共通エンジン（UtakazeCore）：確定モデル・かな入力部・辞書・
// コード表など、OS に依存しない側のパッケージ（移植の第2段で分離。
// 設計は ime/PORTING-DESIGN.md）。
// このパッケージのソースは import が Foundation のみで、単独で
// ビルドできることが分離の受け入れ条件。macOS のアプリ本体
// （ime/build.sh）は当面、このソース群を殻（GifuInputMethod/）と
// 一緒に単一モジュールとしてコンパイルする（従来の作法のまま）。
// ただし CApi.swift だけはアプリ本体に含めない（C の口は SwiftPM と
// tests-capi でのみ使う。アプリ本体は Swift の口を直接使う）。
// Windows では、このパッケージをそのまま持っていき、C の口越しに
// TSF の殻（C++）から使う想定。
//
// UtakazeCoreC は C の口の型（utakaze_core.h）の置き場所。第4段で追加。
// @_cdecl の輸出関数は Swift 定義の構造体を引数に取れないため、
// 型はヘッダ自身を正本として C ターゲットから取り込む。
//
// Windows では product を dynamic に固定する（TSF の殻が import
// ライブラリ経由でリンクし、UtakazeCore.dll として隣に置く形が
// 第4段の組み込み方式。SwiftPM の automatic だと Windows での
// 形が版で揺れるため明示する）。macOS では従来どおり automatic。
#if os(Windows)
let coreLibraryType: Product.Library.LibraryType? = .dynamic
#else
let coreLibraryType: Product.Library.LibraryType? = nil
#endif

let package = Package(
    name: "UtakazeCore",
    products: [
        .library(name: "UtakazeCore", type: coreLibraryType, targets: ["UtakazeCore"])
    ],
    targets: [
        .target(
            name: "UtakazeCoreC",
            path: "Sources/UtakazeCoreC",
            publicHeadersPath: "include"
        ),
        .target(
            name: "UtakazeCore",
            dependencies: ["UtakazeCoreC"],
            path: "Sources/UtakazeCore"
        )
    ]
)
