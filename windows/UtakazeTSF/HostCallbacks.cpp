/* HostCallbacks.cpp — host コールバックの実装
 *
 * 設定ストアの実体は shared/SettingsStore（設定画面プログラムと
 * 共有する1実装）へ寄せ、ここは C の口の関数ポインタへ写すだけに
 * する。資源の解決とキーボード種別の判別はこのファイルの領分 */
#include "HostCallbacks.h"
#include "../shared/SettingsStore.h"
#include <shlobj.h>
#include <vector>

namespace {

HMODULE g_module = nullptr;

std::string WideToUtf8(const std::wstring& w) {
    if (w.empty()) return "";
    int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(),
                                nullptr, 0, nullptr, nullptr);
    std::string s((size_t)n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(),
                        s.data(), n, nullptr, nullptr);
    return s;
}

std::wstring Utf8ToWide(const char* s) {
    if (!s || !*s) return L"";
    int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, nullptr, 0);
    std::wstring w((size_t)(n > 0 ? n - 1 : 0), L'\0');
    if (n > 1) MultiByteToWideChar(CP_UTF8, 0, s, -1, w.data(), n);
    return w;
}

/* 書き込みの作法：buf へ書ける分だけ書き、全長を返す。
   切り捨て時は NUL 終端を守る（ヘッダの契約） */
int32_t WriteOut(const std::string& s, char* buf, size_t buf_size) {
    if (buf && buf_size > 0) {
        size_t n = s.size() < buf_size - 1 ? s.size() : buf_size - 1;
        memcpy(buf, s.data(), n);
        buf[n] = '\0';
    }
    return (int32_t)s.size();
}

/* ---- 設定ストア（レジストリ。実体は shared/SettingsStore） ---- */

int32_t SettingsGetString(void* ctx, const char* key, char* buf, size_t buf_size) {
    (void)ctx;
    return utakaze_settings::GetString(key, buf, buf_size);
}

bool SettingsGetBool(void* ctx, const char* key) {
    (void)ctx;
    return utakaze_settings::GetBool(key);
}

bool SettingsHasValue(void* ctx, const char* key) {
    (void)ctx;
    return utakaze_settings::HasValue(key);
}

void SettingsSetString(void* ctx, const char* key, const char* value) {
    (void)ctx;
    utakaze_settings::SetString(key, value);
}

void SettingsSetBool(void* ctx, const char* key, bool value) {
    (void)ctx;
    utakaze_settings::SetBool(key, value);
}

void SettingsRemove(void* ctx, const char* key) {
    (void)ctx;
    utakaze_settings::Remove(key);
}

/* ---- リソースロケータ ---- */

bool FileExists(const std::wstring& path) {
    DWORD a = GetFileAttributesW(path.c_str());
    return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
}

int32_t ResourceLocate(void* ctx, int kind, const char* name,
                       const char* ext, const char* subdirectory,
                       int32_t index, char* buf, size_t buf_size) {
    (void)ctx;
    std::wstring moduleDir = ModuleDirectory(g_module);
    std::wstring userDir = UserDataDirectoryPath();
    std::wstring path;
    bool existenceChecked = false;

    auto fileName = [&]() {
        std::wstring f = Utf8ToWide(name);
        if (ext && *ext) {
            f += L".";
            f += Utf8ToWide(ext);
        }
        return f;
    };

    switch (kind) {
    case UTAKAZE_RES_DATA_FILE:
        /* 探索順：利用者側の差し替え用 → 同梱（本体の作法）。
           パスの組み立てだけを行い、実在の判定は読み手に任せる */
        if (index == 0) path = userDir + L"\\data\\" + fileName();
        else if (index == 1) path = moduleDir + L"\\Resources\\" + fileName();
        else return -1;
        break;
    case UTAKAZE_RES_BUNDLED:
        path = moduleDir + L"\\Resources\\";
        if (subdirectory && *subdirectory) {
            path += Utf8ToWide(subdirectory);
            path += L"\\";
        }
        path += fileName();
        existenceChecked = true;
        break;
    case UTAKAZE_RES_CODE_TABLE_DIR:
        if (index != 0) return -1;
        path = userDir + L"\\code-tables";
        break;
    case UTAKAZE_RES_USER_DATA_DIR:
        if (index != 0) return -1;
        path = userDir;
        break;
    case UTAKAZE_RES_USER_LAYOUTS_DIR:
        if (index != 0) return -1;
        path = userDir + L"\\layouts";
        break;
    case UTAKAZE_RES_BUNDLED_LAYOUTS_DIR:
        if (index != 0) return -1;
        path = moduleDir + L"\\Resources\\layouts";
        break;
    default:
        return -1;
    }
    if (existenceChecked && !FileExists(path)) return -1;
    return WriteOut(WideToUtf8(path), buf, buf_size);
}

/* ---- キーボード種別 ----
   現在のキーボードレイアウトから寄せる近似：日本語レイアウトは
   JIS、それ以外はロケールで ANSI／ISO を分ける。第3段（実機検証）
   で詰める前提の置き方 */
int KeyboardKindDetect(void* ctx) {
    (void)ctx;
    HKL layout = GetKeyboardLayout(0);
    LANGID lang = LOWORD((DWORD)(ULONG_PTR)layout);
    if (lang == 0x0411) return UTAKAZE_KB_JIS;
    if (PRIMARYLANGID(lang) == LANG_ENGLISH) return UTAKAZE_KB_ANSI;
    return UTAKAZE_KB_ISO;
}

/* ---- 診断ログ ---- */

void DiagLog(void* ctx, const char* text) {
    (void)ctx;
    if (!SettingsGetBool(nullptr, "keyDiagnosticLog")) return;
    OutputDebugStringA(text);
    OutputDebugStringA("\n");
}

} /* namespace */

std::wstring ModuleDirectory(HMODULE hModule) {
    wchar_t path[MAX_PATH * 2] = {};
    GetModuleFileNameW(hModule, path, (DWORD)(sizeof(path) / sizeof(path[0])));
    std::wstring s = path;
    size_t pos = s.find_last_of(L"\\/");
    return pos == std::wstring::npos ? s : s.substr(0, pos);
}

std::wstring UserDataDirectoryPath() {
    wchar_t* appData = nullptr;
    std::wstring dir;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_RoamingAppData, 0,
                                       nullptr, &appData)) && appData) {
        dir = appData;
        CoTaskMemFree(appData);
    }
    if (dir.empty()) return L"";
    return dir + L"\\Utakaze";
}

utakaze_host_t MakeUtakazeHost(HMODULE hModule) {
    g_module = hModule;
    utakaze_host_t host = {};
    host.struct_size = (uint32_t)sizeof(host);
    host.context = nullptr;
    host.settings_get_string = SettingsGetString;
    host.settings_get_bool = SettingsGetBool;
    host.settings_has_value = SettingsHasValue;
    host.settings_set_string = SettingsSetString;
    host.settings_set_bool = SettingsSetBool;
    host.settings_remove = SettingsRemove;
    host.resource_locate = ResourceLocate;
    host.keyboard_kind_detect = KeyboardKindDetect;
    host.diag_log = DiagLog;
    return host;
}
