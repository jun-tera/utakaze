/* UtakazeCoreStub.c — CI のリンク確認専用のスタブ
 *
 * 本物の共通部（Swift の UtakazeCore）は、Windows 実機での検証
 * （移植の第3段）が済むまでこの DLL には組み込まない。GitHub Actions
 * の windows-latest で殻（TSF）が MSVC でビルドできることだけを
 * 確認するため、C の口の全関数に何もしない実装を用意してリンクを
 * 通す。実機で使う時は、このファイルの代わりに本物のライブラリを
 * リンクすること（vcxproj の UtakazeCoreStub.c の行を外す）。
 */
#include "utakaze_core.h"

uint32_t utakaze_abi_version(void) { return UTAKAZE_ABI_VERSION; }

utakaze_engine_t* utakaze_engine_create(const utakaze_create_params_t* params) {
    (void)params;
    return (utakaze_engine_t*)0;
}

void utakaze_engine_destroy(utakaze_engine_t* engine) { (void)engine; }

int32_t utakaze_key_down(utakaze_engine_t* engine, const utakaze_key_t* key,
                         utakaze_instruction_t* out, size_t out_capacity,
                         bool* consumed) {
    (void)engine; (void)key; (void)out; (void)out_capacity;
    if (consumed) *consumed = false;
    return 0;
}

void utakaze_activate(utakaze_engine_t* engine) { (void)engine; }

int32_t utakaze_deactivate(utakaze_engine_t* engine,
                           utakaze_instruction_t* out, size_t out_capacity) {
    (void)engine; (void)out; (void)out_capacity;
    return 0;
}

int32_t utakaze_panel_close_requested(utakaze_engine_t* engine,
                                      utakaze_instruction_t* out,
                                      size_t out_capacity) {
    (void)engine; (void)out; (void)out_capacity;
    return 0;
}

const char* utakaze_flush_as_kana(utakaze_engine_t* engine) {
    (void)engine;
    return (const char*)0;
}

void utakaze_reload_model_resources(utakaze_engine_t* engine) { (void)engine; }

const char* utakaze_marked_text(utakaze_engine_t* engine) {
    (void)engine;
    return (const char*)0;
}

bool utakaze_is_idle(utakaze_engine_t* engine) {
    (void)engine;
    return true;
}

bool utakaze_get_face(utakaze_engine_t* engine, int which,
                      utakaze_face_t* out) {
    (void)engine; (void)which;
    if (out) out->present = false;
    return false;
}

const char* utakaze_face_cell(utakaze_engine_t* engine, int which,
                              int32_t row, int32_t col) {
    (void)engine; (void)which; (void)row; (void)col;
    return (const char*)0;
}

int32_t utakaze_face_row_cells(utakaze_engine_t* engine, int which,
                               int32_t row) {
    (void)engine; (void)which; (void)row;
    return 0;
}

const char* utakaze_face_key_order(utakaze_engine_t* engine, int which,
                                   int32_t row) {
    (void)engine; (void)which; (void)row;
    return (const char*)0;
}

int32_t utakaze_face_cell_style(utakaze_engine_t* engine, int which,
                                int32_t row, int32_t col) {
    (void)engine; (void)which; (void)row; (void)col;
    return 0;
}
