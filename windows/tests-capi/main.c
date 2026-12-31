/* tests-capi — C の口（utakaze_core.h）越しに共通部を駆動するテスト
 *
 * 詩風・窓 移植の第4段。Swift 側の実装（UtakazeCore の CApi.swift）が
 * ヘッダの契約どおりに動くかを、C の側から実際のヘッダで組んだ
 * 構造体を渡して確かめる。host コールバックはこのファイルが持ち、
 * 設定はメモリ上の小さな表、資源は引数で渡された Resources フォルダ
 * （開発ツリーの GifuInputMethod/Resources）と一時フォルダで受ける。
 *
 * 使い方：tests-capi <Resources フォルダ> [my.rule のパス]
 *   my.rule を渡すと、儘風モデルの規則ファイルとして種まきする
 *   （run-tests.sh の作法に合わせたもの）
 *
 * 期待値は tests-model（Swift の口の駆動テスト）の作法に寄せ、
 * 辞書の中身に依存する部分（面のセル等）は、面に出た文字列と
 * 確定した文字列の一致で見る（実辞書で動かすため）。
 *
 * Windows でもそのまま使える（_WIN32 の時は unistd.h の代わりに
 * io.h を使い、利用者フォルダを %TEMP% の下に置く）。CI では
 * windows/tests-capi/ の写しを clang で組んで実行する。
 */

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <io.h>   /* _access（access の代わり） */
#ifndef F_OK
#define F_OK 0
#endif
#define access _access
#else
#include <unistd.h>
#endif

#include "utakaze_core.h"

/* ------------------------------------------------------------------ */
/* host コールバック：設定ストア（メモリ上の表）                        */
/* ------------------------------------------------------------------ */

#define SETTINGS_MAX 64

typedef struct {
    char key[128];
    char sval[1024];
    int has_sval;
    int bval;
    int present;
} setting_entry_t;

static setting_entry_t g_settings[SETTINGS_MAX];

static setting_entry_t* setting_find(const char* key, int create) {
    int empty = -1;
    for (int i = 0; i < SETTINGS_MAX; i++) {
        if (g_settings[i].present && strcmp(g_settings[i].key, key) == 0) {
            return &g_settings[i];
        }
        if (!g_settings[i].present && empty < 0) empty = i;
    }
    if (!create || empty < 0) return NULL;
    setting_entry_t* e = &g_settings[empty];
    memset(e, 0, sizeof(*e));
    snprintf(e->key, sizeof(e->key), "%s", key);
    e->present = 1;
    return e;
}

static int32_t cb_settings_get_string(void* ctx, const char* key,
                                      char* buf, size_t buf_size) {
    (void)ctx;
    setting_entry_t* e = setting_find(key, 0);
    if (!e || !e->has_sval) return -1;
    size_t len = strlen(e->sval);
    if (buf && buf_size > 0) {
        size_t n = len < buf_size - 1 ? len : buf_size - 1;
        memcpy(buf, e->sval, n);
        buf[n] = '\0';
    }
    return (int32_t)len;
}

static bool cb_settings_get_bool(void* ctx, const char* key) {
    (void)ctx;
    setting_entry_t* e = setting_find(key, 0);
    return e ? e->bval != 0 : false;
}

static bool cb_settings_has_value(void* ctx, const char* key) {
    (void)ctx;
    return setting_find(key, 0) != NULL;
}

static void cb_settings_set_string(void* ctx, const char* key, const char* value) {
    (void)ctx;
    setting_entry_t* e = setting_find(key, 1);
    if (!e) return;
    snprintf(e->sval, sizeof(e->sval), "%s", value);
    e->has_sval = 1;
}

static void cb_settings_set_bool(void* ctx, const char* key, bool value) {
    (void)ctx;
    setting_entry_t* e = setting_find(key, 1);
    if (!e) return;
    e->bval = value ? 1 : 0;
}

static void cb_settings_remove(void* ctx, const char* key) {
    (void)ctx;
    setting_entry_t* e = setting_find(key, 0);
    if (e) e->present = 0;
}

/* ------------------------------------------------------------------ */
/* host コールバック：リソースロケータ                                 */
/* ------------------------------------------------------------------ */

static char g_res_dir[1024];   /* 同梱 Resources の置き場所 */
static char g_user_dir[1024];  /* 利用者フォルダ（一時フォルダ） */

static int32_t write_path(char* buf, size_t buf_size, const char* path) {
    size_t len = strlen(path);
    if (buf && buf_size > 0) {
        size_t n = len < buf_size - 1 ? len : buf_size - 1;
        memcpy(buf, path, n);
        buf[n] = '\0';
    }
    return (int32_t)len;
}

static int32_t cb_resource_locate(void* ctx, int kind, const char* name,
                                  const char* ext, const char* subdirectory,
                                  int32_t index, char* buf, size_t buf_size) {
    (void)ctx;
    char path[2048];
    switch (kind) {
    case UTAKAZE_RES_DATA_FILE: {
        /* 探索順：利用者側の差し替え用 → 同梱（本体の作法の写し。
           パスの組み立てだけを行い、実在の判定は読み手に任せる） */
        if (!name || !ext) return -1;
        if (index == 0) {
            snprintf(path, sizeof(path), "%s/data/%s.%s", g_user_dir, name, ext);
            return write_path(buf, buf_size, path);
        }
        if (index == 1) {
            snprintf(path, sizeof(path), "%s/%s.%s", g_res_dir, name, ext);
            return write_path(buf, buf_size, path);
        }
        return -1;
    }
    case UTAKAZE_RES_BUNDLED: {
        /* 同梱は実在する時だけ返す（Bundle.main.url の作法） */
        if (!name || !ext) return -1;
        if (subdirectory) {
            snprintf(path, sizeof(path), "%s/%s/%s.%s", g_res_dir, subdirectory, name, ext);
        } else {
            snprintf(path, sizeof(path), "%s/%s.%s", g_res_dir, name, ext);
        }
        if (access(path, F_OK) != 0) return -1;
        return write_path(buf, buf_size, path);
    }
    case UTAKAZE_RES_CODE_TABLE_DIR:
        if (index != 0) return -1;
        snprintf(path, sizeof(path), "%s/code-tables", g_user_dir);
        return write_path(buf, buf_size, path);
    case UTAKAZE_RES_USER_DATA_DIR:
        if (index != 0) return -1;
        return write_path(buf, buf_size, g_user_dir);
    case UTAKAZE_RES_USER_LAYOUTS_DIR:
        if (index != 0) return -1;
        snprintf(path, sizeof(path), "%s/layouts", g_user_dir);
        return write_path(buf, buf_size, path);
    default:
        return -1;
    }
}

static int cb_keyboard_kind_detect(void* ctx) {
    (void)ctx;
    return UTAKAZE_KB_ANSI;
}

static int g_diag_count = 0;
static void cb_diag_log(void* ctx, const char* text) {
    (void)ctx;
    (void)text;
    g_diag_count++;
}

static utakaze_host_t g_host = {
    .struct_size = sizeof(utakaze_host_t),
    .context = NULL,
    .settings_get_string = cb_settings_get_string,
    .settings_get_bool = cb_settings_get_bool,
    .settings_has_value = cb_settings_has_value,
    .settings_set_string = cb_settings_set_string,
    .settings_set_bool = cb_settings_set_bool,
    .settings_remove = cb_settings_remove,
    .resource_locate = cb_resource_locate,
    .keyboard_kind_detect = cb_keyboard_kind_detect,
    .diag_log = cb_diag_log,
};

/* ------------------------------------------------------------------ */
/* テストの道具                                                        */
/* ------------------------------------------------------------------ */

static int g_total = 0;
static int g_failures = 0;

static void check(const char* name, int cond) {
    g_total++;
    if (!cond) {
        g_failures++;
        printf("FAIL: %s\n", name);
    }
}

static void check_str(const char* name, const char* got, const char* want) {
    g_total++;
    if (!got || !want || strcmp(got, want) != 0) {
        g_failures++;
        printf("FAIL: %s (got %s, want %s)\n", name,
               got ? got : "(null)", want ? want : "(null)");
    }
}

#define INST_MAX 32

typedef struct {
    utakaze_instruction_t inst[INST_MAX];
    int32_t count;
    bool consumed;
} key_result_t;

static key_result_t send_key(utakaze_engine_t* e, const char* ch,
                             const char* raw, const char* raw_ign,
                             const char* pos, bool shift, bool control) {
    utakaze_key_t key;
    memset(&key, 0, sizeof(key));
    key.character = ch;
    key.raw_chars = raw;
    key.raw_ignoring_modifiers = raw_ign;
    key.position_code = pos;
    key.shift = shift;
    key.control = control;
    key_result_t r;
    memset(&r, 0, sizeof(r));
    r.count = utakaze_key_down(e, &key, r.inst, INST_MAX, &r.consumed);
    return r;
}

/* ローマ字1文字分のキーを送る（文字→論理位置の最小対応） */
static void pos_for_char(char c, char* out, size_t n) {
    if (c >= 'a' && c <= 'z') {
        snprintf(out, n, "Key%c", 'A' + (c - 'a'));
    } else if (c >= '0' && c <= '9') {
        snprintf(out, n, "Digit%c", c);
    } else if (c == ' ') {
        snprintf(out, n, "Space");
    } else if (c == ';') {
        snprintf(out, n, "Semicolon");
    } else if (c == ',') {
        snprintf(out, n, "Comma");
    } else if (c == '.') {
        snprintf(out, n, "Period");
    } else if (c == '/') {
        snprintf(out, n, "Slash");
    } else if (c == '-') {
        snprintf(out, n, "Minus");
    } else {
        snprintf(out, n, "Key%c", c);
    }
}

/* ローマ字を1字ずつ打ち、insertText を全部つなげて返す */
static void type_romaji(utakaze_engine_t* e, const char* text,
                        char* inserted, size_t inserted_size) {
    inserted[0] = '\0';
    for (const char* p = text; *p; p++) {
        char ch[2] = {*p, '\0'};
        char pos[16];
        pos_for_char(*p, pos, sizeof(pos));
        key_result_t r = send_key(e, ch, ch, ch, pos, false, false);
        int32_t n = r.count < INST_MAX ? r.count : INST_MAX;
        for (int32_t i = 0; i < n; i++) {
            if (r.inst[i].type == UTAKAZE_INST_INSERT_TEXT && r.inst[i].text) {
                strncat(inserted, r.inst[i].text, inserted_size - strlen(inserted) - 1);
            }
        }
    }
}

static utakaze_engine_t* make_engine(int model) {
    utakaze_create_params_t params;
    memset(&params, 0, sizeof(params));
    params.struct_size = sizeof(params);
    params.model = model;
    params.host = &g_host;
    return utakaze_engine_create(&params);
}

/* ------------------------------------------------------------------ */
/* 本体                                                                */
/* ------------------------------------------------------------------ */

int main(int argc, char** argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: tests-capi <Resources dir> [my.rule path]\n");
        return 2;
    }
    snprintf(g_res_dir, sizeof(g_res_dir), "%s", argv[1]);
#ifdef _WIN32
    /* 利用者フォルダは %TEMP% の下（ロケータが組み立てるパスは
       '/' 区切りのままで Windows のファイル API も受ける） */
    {
        const char* tmp = getenv("TEMP");
        snprintf(g_user_dir, sizeof(g_user_dir), "%s/utakaze-capi-user",
                 tmp ? tmp : ".");
    }
#else
    snprintf(g_user_dir, sizeof(g_user_dir), "/tmp/utakaze-capi-user");
#endif
    if (argc >= 3) {
        /* 儘風の規則ファイルを利用者フォルダではなく実物へ向ける */
        cb_settings_set_string(NULL, "mamakazeRuleFilePath", argv[2]);
    }

    check("abi version", utakaze_abi_version() == UTAKAZE_ABI_VERSION);

    /* host 無しでは生成できない */
    {
        utakaze_create_params_t params;
        memset(&params, 0, sizeof(params));
        params.struct_size = sizeof(params);
        params.model = UTAKAZE_MODEL_JUNPU;
        params.host = NULL;
        check("host 無しは NULL", utakaze_engine_create(&params) == NULL);
    }

    /* ---- 純風モデル ---- */
    {
        utakaze_engine_t* e = make_engine(UTAKAZE_MODEL_JUNPU);
        check("純風の生成", e != NULL);
        utakaze_activate(e);

        /* ローマ字：k で保留、ka で か（tests-model 1 の写し） */
        key_result_t r = send_key(e, "k", "k", "k", "KeyK", false, false);
        check("k は消費", r.consumed);
        check_str("k で保留表示", utakaze_marked_text(e), "k");
        r = send_key(e, "a", "a", "a", "KeyA", false, false);
        check("ka は消費", r.consumed);
        check("ka は挿入なし", r.count == 0);
        check_str("ka で か", utakaze_marked_text(e), "か");
        check("未確定ありは idle でない", !utakaze_is_idle(e));

        /* flushAsKana：抱えた読みを取り出して空になる */
        check_str("flush で か", utakaze_flush_as_kana(e), "か");
        check("flush 後は idle", utakaze_is_idle(e));
        check("flush 2回目は NULL", utakaze_flush_as_kana(e) == NULL);

        /* Space で面が開く。セルに出た字を、そのキーを押して確定する */
        type_romaji(e, "ka", (char[256]){0}, 256);
        r = send_key(e, " ", " ", " ", "Space", false, false);
        check("space は消費", r.consumed);
        utakaze_face_t face;
        memset(&face, 0, sizeof(face));
        check("面が出る", utakaze_get_face(e, 0, &face) && face.present);
        check_str("見出しは か", face.title, "か");
        check("漢字面の分類", face.category == UTAKAZE_FACE_KANJI);
        check("面は1面以上", face.total_faces >= 1);
        check("段がある", face.row_count >= 1);
        check("1段目にセルがある", utakaze_face_row_cells(e, 0, 0) >= 1);
        /* 最初の空でないセルを探し、その位置のキーで選ぶ */
        char cell_text[256] = "";
        char cell_key = 0;
        for (int32_t row = 0; row < face.row_count && !cell_key; row++) {
            const char* order = utakaze_face_key_order(e, 0, row);
            int32_t cells = utakaze_face_row_cells(e, 0, row);
            for (int32_t col = 0; col < cells; col++) {
                const char* cell = utakaze_face_cell(e, 0, row, col);
                if (cell && cell[0]) {
                    snprintf(cell_text, sizeof(cell_text), "%s", cell);
                    cell_key = order[col];
                    break;
                }
            }
        }
        check("空でないセルがある", cell_key != 0);
        {
            char ch[2] = {cell_key, '\0'};
            char pos[16];
            pos_for_char(cell_key, pos, sizeof(pos));
            r = send_key(e, ch, ch, ch, pos, false, false);
            check("選択で1件の挿入", r.count == 1 &&
                  r.inst[0].type == UTAKAZE_INST_INSERT_TEXT);
            check_str("挿入はセルの字", r.count >= 1 ? r.inst[0].text : NULL, cell_text);
        }
        memset(&face, 0, sizeof(face));
        check("確定後は面が閉じる", !utakaze_get_face(e, 0, &face));
        check("確定後は未確定に触らない", utakaze_marked_text(e) == NULL);

        /* Enter：かなを挿入し、素通しになる（tests-model 6 の写し） */
        type_romaji(e, "ka", (char[256]){0}, 256);
        r = send_key(e, "\r", "\r", "\r", "Enter", false, false);
        check("Enter で か を挿入", r.count == 1 &&
              r.inst[0].type == UTAKAZE_INST_INSERT_TEXT &&
              strcmp(r.inst[0].text, "か") == 0);
        check("Enter は素通し", !r.consumed);

        /* Ctrl+J＝ひらがな確定、Ctrl+K＝カタカナ確定（tests-model 7） */
        type_romaji(e, "ka", (char[256]){0}, 256);
        r = send_key(e, "j", "j", "j", "KeyJ", false, true);
        check("Ctrl+J で か", r.count == 1 &&
              strcmp(r.inst[0].text, "か") == 0 && r.consumed);
        type_romaji(e, "ka", (char[256]){0}, 256);
        r = send_key(e, "k", "k", "k", "KeyK", false, true);
        check("Ctrl+K で カ", r.count == 1 &&
              strcmp(r.inst[0].text, "カ") == 0);

        /* 無変換＝ひらがな確定、かな＝カタカナ確定（tests-model 8。
           C の口では論理位置で渡す） */
        type_romaji(e, "ka", (char[256]){0}, 256);
        r = send_key(e, "", "", "", "NonConvert", false, false);
        check("無変換で か", r.count == 1 &&
              strcmp(r.inst[0].text, "か") == 0);
        type_romaji(e, "ka", (char[256]){0}, 256);
        r = send_key(e, "", "", "", "KanaMode", false, false);
        check("かなキーで カ", r.count == 1 &&
              strcmp(r.inst[0].text, "カ") == 0);

        /* 指示の総件数の作法：容量 0 でも総件数が返る */
        type_romaji(e, "ka", (char[256]){0}, 256);
        {
            utakaze_key_t key;
            memset(&key, 0, sizeof(key));
            key.character = "j";
            key.raw_chars = "j";
            key.raw_ignoring_modifiers = "j";
            key.position_code = "KeyJ";
            key.control = true;
            bool consumed = false;
            int32_t total = utakaze_key_down(e, &key, NULL, 0, &consumed);
            check("容量0でも総件数", total == 1 && consumed);
        }

        /* deactivate（純風は後片付けの指示なし） */
        {
            utakaze_instruction_t inst[INST_MAX];
            int32_t n = utakaze_deactivate(e, inst, INST_MAX);
            check("純風の deactivate は空", n == 0);
        }
        utakaze_engine_destroy(e);
    }

    /* ---- 儘風モデル ---- */
    {
        utakaze_engine_t* e = make_engine(UTAKAZE_MODEL_MAMAKAZE);
        check("儘風の生成", e != NULL);
        utakaze_activate(e);

        /* 即確定：ka → か が打鍵の場で insertText になる */
        char inserted[512];
        type_romaji(e, "ka", inserted, sizeof(inserted));
        check_str("儘風 ka は即 か", inserted, "か");
        check("儘風は idle", utakaze_is_idle(e));

        type_romaji(e, "kyou", inserted, sizeof(inserted));
        check_str("儘風 kyou は きょう", inserted, "きょう");

        /* Ctrl+J の確定：kan の n が ん になる（tests-model の写し） */
        type_romaji(e, "kan", inserted, sizeof(inserted));
        check_str("儘風 kan の即確定は か", inserted, "か");
        key_result_t r = send_key(e, "j", "j", "j", "KeyJ", false, true);
        check("儘風 Ctrl+J で ん", r.count == 1 &&
              r.inst[0].type == UTAKAZE_INST_INSERT_TEXT &&
              strcmp(r.inst[0].text, "ん") == 0);

        utakaze_engine_destroy(e);
    }

    printf("tests-capi: %d/%d passed\n", g_total - g_failures, g_total);
    return g_failures == 0 ? 0 : 1;
}
