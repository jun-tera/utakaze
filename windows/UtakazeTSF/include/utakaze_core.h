/* utakaze_core.h — 詩風共通エンジン（UtakazeCore）の C の口
 *
 * 位置づけ：Windows 移植 第4段で確定した版。実装は Swift 側の
 * UtakazeCore/Sources/UtakazeCore/CApi.swift（＋CoreServices.swift）。
 * 設計の土台は ime/PORTING-DESIGN.md 第3節と、Swift 側の実装済みの
 * 受け口（DeterminationModel.swift／ModelServices）。
 * なお Windows 実機での読み込み・打鍵確認（第3段）は後回しになって
 * おり、この口の実地検証は macOS 上の tests-capi までである。
 *
 * 決め事：
 * - 文字列は全て UTF-8、NUL 終端
 * - エンジンが返す文字列（const char* の戻り値と、指示の中の
 *   text／position_code）はエンジン所有で、そのエンジンへの次の
 *   「状態変更系の呼び出し」（key_down／activate／deactivate／
 *   panel_close_requested／flush_as_kana／reload_model_resources）
 *   まで有効。読み取り系の呼び出し（marked_text／is_idle／面の
 *   各読み取り）では消えないので、get_face の見出しを受けてから
 *   行・セルを読みにいける。殻は必要なら複写すること
 * - 指示（utakaze_instruction_t の列）は呼び出し側が用意した配列へ
 *   書き、総件数を返す。容量が足りない場合は入る分だけ書いて総件数
 *   を返すので、殻は大きい配列で再試行できる
 * - キーの論理位置は W3C UI Events の code 値の文字列
 *   （"KeyA"、"Digit1"、"Semicolon"、"IntlRo"、"IntlYen"、
 *   "Convert"、"NonConvert" 等）。Swift 側 KeyPosition の rawValue
 *   と同じ体系。対応表に無い macOS の番号は "Mac#<番号>" の退避
 *   表現で一意に保つ（第2段の決定）
 * - 設定と資源の置き場所は、殻が host コールバックで提供する
 *   （Swift 側の SettingsStore／ResourceLocating の写し）
 * - host コールバックはプロセス全体で1組だけ（最初の生成で渡した
 *   ものが効く）。共通部の差し込み口がプロセス全体の設計である
 *   ためで、殻はコールバックをプロセス共通の実装にし、context に
 *   インスタンス固有の状態をぶら下げないこと
 * - スレッド：1エンジン＝1入力先。呼び出しは殻の入力スレッドから
 *   直列に行う前提（TSF の作法と同じ）
 * - 日本語キーの確定操作の割り当て（第4段の判断事項への既定）：
 *   無変換キー＝ひらがな確定は論理位置 "NonConvert"、変換キー＝
 *   カタカナ確定は論理位置 "KanaMode" として殻が渡す（macOS の
 *   英数＝102／かな＝104 の写し。Windows の変換キーの素の code は
 *   "Convert" だが、共通部のカタカナ確定の経路は KanaMode 側に
 *   あるため、殻の対応表で寄せる）
 */

#ifndef UTAKAZE_CORE_H
#define UTAKAZE_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* 口の版（形を変えたら上げる。殻は起動時に照合する） */
#define UTAKAZE_ABI_VERSION 1

uint32_t utakaze_abi_version(void);

/* ------------------------------------------------------------------ */
/* 殻 → エンジン：ホストコールバック                                   */
/* ------------------------------------------------------------------ */

/* キーボード種別（KeyboardKind の写し） */
enum utakaze_keyboard_kind {
    UTAKAZE_KB_UNKNOWN = 0,
    UTAKAZE_KB_ANSI = 1,
    UTAKAZE_KB_JIS = 2,
    UTAKAZE_KB_ISO = 3
};

/* 資源の種類（ロケータの振り分け用） */
enum utakaze_resource_kind {
    /* 辞書系（dictionary.tsv 等。差し替え用フォルダ→同梱の探索順） */
    UTAKAZE_RES_DATA_FILE = 0,
    /* 同梱のみ（azik.rule、配列 JSON、コード表の同梱分）。
       subdirectory で小フォルダ（"layouts"／"code-tables"）を指定 */
    UTAKAZE_RES_BUNDLED = 1,
    /* コード表の探索フォルダそのもの（path にフォルダを返す） */
    UTAKAZE_RES_CODE_TABLE_DIR = 2,
    /* 利用者データの既定フォルダ（my.rule 等の親。path にフォルダ） */
    UTAKAZE_RES_USER_DATA_DIR = 3,
    /* 配列 JSON の利用者フォルダ（path にフォルダを返す） */
    UTAKAZE_RES_USER_LAYOUTS_DIR = 4,
    /* 配列 JSON の同梱フォルダ（path にフォルダを返す。
       bundledLayoutsDirectory の写し） */
    UTAKAZE_RES_BUNDLED_LAYOUTS_DIR = 5
};

typedef struct utakaze_host {
    /* 先頭は構造体のバイト数（版管理用。殻が sizeof を入れる。
       橋は自前の写しより小さい構造体を受け付けない） */
    uint32_t struct_size;
    /* 殻側の文脈（コールバックへそのまま渡る） */
    void* context;

    /* 設定ストア（SettingsStore の写し）。
       get_string は殻所有のバッファへ書き、長さを返す（要る長さが
       buf_size を超える場合は切り捨てて全長を返す）。
       未設定は長さ 0 ではなく -1 を返す（空文字列と区別する） */
    int32_t (*settings_get_string)(void* ctx, const char* key,
                                   char* buf, size_t buf_size);
    bool (*settings_get_bool)(void* ctx, const char* key);
    /* 未設定かどうか（object の有無。既定値つき読み分けに使う） */
    bool (*settings_has_value)(void* ctx, const char* key);
    void (*settings_set_string)(void* ctx, const char* key, const char* value);
    void (*settings_set_bool)(void* ctx, const char* key, bool value);
    void (*settings_remove)(void* ctx, const char* key);

    /* リソースロケータ（ResourceLocating の写し）。
       kind に応じて name／ext／subdirectory を使い、解決したパス
       （ファイルまたはフォルダ）を buf へ書いて長さを返す。
       見つからなければ -1。DATA_FILE と CODE_TABLE_DIR は候補が
       複数ありうるため、index（0始まり）で列挙し、尽きたら -1 を
       返す形にする。それ以外の kind は index=0 だけに応答する */
    int32_t (*resource_locate)(void* ctx, int kind, const char* name,
                               const char* ext, const char* subdirectory,
                               int32_t index, char* buf, size_t buf_size);

    /* キーボード種別の自動判別（KeyboardKind.detector の写し）。
       手動上書きの解決はエンジン側（設定ストア経由） */
    int (*keyboard_kind_detect)(void* ctx);

    /* 診断ログ（ModelServices.diagLog の写し） */
    void (*diag_log)(void* ctx, const char* text);
} utakaze_host_t;

/* ------------------------------------------------------------------ */
/* エンジンの生成と破棄                                                */
/* ------------------------------------------------------------------ */

typedef struct utakaze_engine utakaze_engine_t;

/* 確定モデルの選択（DeterminationModel の実装の切り替え） */
enum utakaze_model_kind {
    UTAKAZE_MODEL_JUNPU = 0,    /* 純風モデル */
    UTAKAZE_MODEL_MAMAKAZE = 1  /* 儘風モデル */
};

typedef struct utakaze_create_params {
    uint32_t struct_size;
    int model;                  /* utakaze_model_kind */
    const utakaze_host_t* host; /* コールバック一式（必須） */
} utakaze_create_params_t;

/* 生成に失敗したら NULL（host が無い場合を含む） */
utakaze_engine_t* utakaze_engine_create(const utakaze_create_params_t* params);
void utakaze_engine_destroy(utakaze_engine_t* engine);

/* ------------------------------------------------------------------ */
/* 入力と指示                                                          */
/* ------------------------------------------------------------------ */

/* モデルへ渡すキー（ModelKey の写し）。
   character は殻が正規化した文字（BS="\x7F"、Esc="\x1B"、
   Enter="\r"、それ以外は小文字化した文字。Swift 側の作法と同じ） */
typedef struct utakaze_key {
    const char* character;
    const char* raw_chars;              /* 正規化前の文字 */
    const char* raw_ignoring_modifiers; /* 修飾を除いた文字 */
    const char* position_code;          /* 論理位置（W3C code 値） */
    bool shift;
    bool control;
} utakaze_key_t;

/* モデルから殻への指示（ModelInstruction の写し） */
enum utakaze_instruction_type {
    UTAKAZE_INST_INSERT_TEXT = 0,  /* 確定してアプリへ入れる */
    UTAKAZE_INST_POST_KEY = 1,     /* 合成キーイベントを送る（DK 用） */
    UTAKAZE_INST_BEEP = 2          /* ビープ */
};

typedef struct utakaze_instruction {
    int type;
    /* INSERT_TEXT の時だけ有効。エンジン所有で、そのエンジンへの
       次の呼び出しまで有効 */
    const char* text;
    /* POST_KEY の時だけ有効（論理位置の code 値）。寿命は text と同じ */
    const char* position_code;
} utakaze_instruction_t;

/* キーを1つ渡す。消費したかを返し、指示を out へ書いて総件数を
   返す（DeterminationModel.keyDown の写し） */
int32_t utakaze_key_down(utakaze_engine_t* engine, const utakaze_key_t* key,
                         utakaze_instruction_t* out, size_t out_capacity,
                         bool* consumed);

/* 入力先が有効になった（activate の写し。戻り値なし） */
void utakaze_activate(utakaze_engine_t* engine);

/* 入力先が無効になった。後片付けの指示を key_down と同じ作法で返す */
int32_t utakaze_deactivate(utakaze_engine_t* engine,
                           utakaze_instruction_t* out, size_t out_capacity);

/* 鍵盤の閉じるボタン（panelCloseRequested の写し） */
int32_t utakaze_panel_close_requested(utakaze_engine_t* engine,
                                      utakaze_instruction_t* out,
                                      size_t out_capacity);

/* 逃げ道用：抱えている未確定をひらがなで確定して取り出す。
   取り出すものが無ければ NULL（flushAsKana の写し） */
const char* utakaze_flush_as_kana(utakaze_engine_t* engine);

/* モデル固有リソースの再読み込み（reloadModelResources の写し） */
void utakaze_reload_model_resources(utakaze_engine_t* engine);

/* ------------------------------------------------------------------ */
/* 状態の問い合わせ（殻が読み直して表示する）                            */
/* ------------------------------------------------------------------ */

/* 未確定の表示文字列。NULL は「触らない」（Swift 側の nil の写し。
   空文字列とは意味が違うので区別すること） */
const char* utakaze_marked_text(utakaze_engine_t* engine);

/* 素の状態か（未確定・面・絞り込み・モードのいずれも無い） */
bool utakaze_is_idle(utakaze_engine_t* engine);

/* 面の要求（FaceRequest の写し）。face と panel の2系統があり、
   どちらも同じ形で引く。面が無ければ present=false */
enum utakaze_face_category {
    UTAKAZE_FACE_OTHER = 0,  /* 常に出す */
    UTAKAZE_FACE_GUIDE = 1,  /* ガイド面 */
    UTAKAZE_FACE_KANJI = 2   /* 漢字面 */
};

typedef struct utakaze_face {
    bool present;
    const char* title;
    int32_t face_index;
    int32_t total_faces;
    int32_t category;          /* utakaze_face_category */
    bool shows_close_button;
    const char* special_kind;  /* 特殊鍵盤の種類（"dk" 等。通常は NULL） */
    double cell_size;          /* セル一辺 pt。0 は標準 */
    double cell_width;         /* セル横幅 pt。0 は一辺と同じ */
    int32_t row_count;
    /* 段ごとのセル数と中身は utakaze_face_row_cells／
       utakaze_face_cell で引く。段組みは FaceWindow の従来規則
       （rowCounts があればそれ、無ければ10キーずつ）で橋が切る */
} utakaze_face_t;

/* 面の要求を取得する。which は 0=faceRequest、1=panelRequest */
bool utakaze_get_face(utakaze_engine_t* engine, int which,
                      utakaze_face_t* out);
/* セルの文字列（row／col は 0 始まり。範囲外は NULL） */
const char* utakaze_face_cell(utakaze_engine_t* engine, int which,
                              int32_t row, int32_t col);
/* その段のセル数 */
int32_t utakaze_face_row_cells(utakaze_engine_t* engine, int which,
                               int32_t row);
/* セルのキー順（keyOrder のその段の分を UTF-8 で返す。
   1文字とは限らないため文字列で返す） */
const char* utakaze_face_key_order(utakaze_engine_t* engine, int which,
                                   int32_t row);
/* セルの色分類（FaceCellStyle の写し）。対応表（第4段で確定）：
   0=なし（cellStyles 自体が無い場合を含む）、1=plain、2=vowel、
   3=shift、4=yoon、5=independent、6=seion、7=dakuon、8=paon、
   9=extKey */
int32_t utakaze_face_cell_style(utakaze_engine_t* engine, int which,
                                int32_t row, int32_t col);

#ifdef __cplusplus
}
#endif

#endif /* UTAKAZE_CORE_H */
