/* SettingsStore.cpp — 設定ストア（レジストリ）の実装 */
#include "SettingsStore.h"
#include <vector>

namespace utakaze_settings {

const wchar_t* kSettingsKeyPath = L"Software\\Utakaze";

namespace {

std::string WideToUtf8(const std::wstring& w) {
    if (w.empty()) return "";
    int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(),
                                nullptr, 0, nullptr, nullptr);
    if (n <= 0) return "";
    std::string s((size_t)n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(),
                        s.data(), n, nullptr, nullptr);
    return s;
}

std::wstring Utf8ToWide(const char* s) {
    if (!s || !*s) return L"";
    int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, nullptr, 0);
    if (n <= 1) return L"";
    std::wstring w((size_t)(n - 1), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s, -1, w.data(), n);
    return w;
}

HKEY OpenSettings(bool create) {
    HKEY h = nullptr;
    if (create) {
        RegCreateKeyExW(HKEY_CURRENT_USER, kSettingsKeyPath, 0, nullptr,
                        0, KEY_READ | KEY_WRITE, nullptr, &h, nullptr);
    } else {
        RegOpenKeyExW(HKEY_CURRENT_USER, kSettingsKeyPath, 0, KEY_READ, &h);
    }
    return h;
}

/* 書き込みの作法：buf へ書ける分だけ書き、全長を返す。
   切り捨て時は NUL 終端を守る（C の口のヘッダの契約） */
int32_t WriteOut(const std::string& s, char* buf, size_t bufSize) {
    if (buf && bufSize > 0) {
        size_t n = s.size() < bufSize - 1 ? s.size() : bufSize - 1;
        memcpy(buf, s.data(), n);
        buf[n] = '\0';
    }
    return (int32_t)s.size();
}

} /* namespace */

int32_t GetString(const char* key, char* buf, size_t bufSize) {
    HKEY h = OpenSettings(false);
    if (!h) return -1;
    std::wstring wkey = Utf8ToWide(key);
    DWORD type = 0;
    DWORD bytes = 0;
    LONG r = RegQueryValueExW(h, wkey.c_str(), nullptr, &type, nullptr, &bytes);
    if (r != ERROR_SUCCESS || type != REG_SZ) {
        RegCloseKey(h);
        return -1;
    }
    std::vector<wchar_t> data(bytes / sizeof(wchar_t) + 1, L'\0');
    r = RegQueryValueExW(h, wkey.c_str(), nullptr, &type,
                         (BYTE*)data.data(), &bytes);
    RegCloseKey(h);
    if (r != ERROR_SUCCESS) return -1;
    return WriteOut(WideToUtf8(data.data()), buf, bufSize);
}

bool GetStringValue(const char* key, std::string* out) {
    char buf[1024];
    int32_t n = GetString(key, buf, sizeof(buf));
    if (n < 0) return false;
    if ((size_t)n < sizeof(buf)) {
        *out = buf;
        return true;
    }
    /* 長い値は取り直す */
    std::vector<char> big((size_t)n + 1);
    GetString(key, big.data(), big.size());
    *out = big.data();
    return true;
}

bool GetBool(const char* key) {
    HKEY h = OpenSettings(false);
    if (!h) return false;
    std::wstring wkey = Utf8ToWide(key);
    DWORD type = 0;
    DWORD bytes = 0;
    LONG r = RegQueryValueExW(h, wkey.c_str(), nullptr, &type, nullptr, &bytes);
    if (r != ERROR_SUCCESS) {
        RegCloseKey(h);
        return false;
    }
    if (type == REG_DWORD) {
        DWORD value = 0;
        bytes = sizeof(value);
        r = RegQueryValueExW(h, wkey.c_str(), nullptr, &type,
                             (BYTE*)&value, &bytes);
        RegCloseKey(h);
        return r == ERROR_SUCCESS && value != 0;
    }
    if (type == REG_SZ) {
        std::vector<wchar_t> data(bytes / sizeof(wchar_t) + 1, L'\0');
        r = RegQueryValueExW(h, wkey.c_str(), nullptr, &type,
                             (BYTE*)data.data(), &bytes);
        RegCloseKey(h);
        if (r != ERROR_SUCCESS) return false;
        return wcscmp(data.data(), L"true") == 0 ||
               wcscmp(data.data(), L"1") == 0;
    }
    RegCloseKey(h);
    return false;
}

bool HasValue(const char* key) {
    HKEY h = OpenSettings(false);
    if (!h) return false;
    std::wstring wkey = Utf8ToWide(key);
    LONG r = RegQueryValueExW(h, wkey.c_str(), nullptr, nullptr, nullptr, nullptr);
    RegCloseKey(h);
    return r == ERROR_SUCCESS;
}

void SetString(const char* key, const char* value) {
    HKEY h = OpenSettings(true);
    if (!h) return;
    std::wstring wkey = Utf8ToWide(key);
    std::wstring wval = Utf8ToWide(value);
    RegSetValueExW(h, wkey.c_str(), 0, REG_SZ, (const BYTE*)wval.c_str(),
                   (DWORD)((wval.size() + 1) * sizeof(wchar_t)));
    RegCloseKey(h);
}

void SetBool(const char* key, bool value) {
    HKEY h = OpenSettings(true);
    if (!h) return;
    std::wstring wkey = Utf8ToWide(key);
    DWORD v = value ? 1 : 0;
    RegSetValueExW(h, wkey.c_str(), 0, REG_DWORD, (const BYTE*)&v, sizeof(v));
    RegCloseKey(h);
}

void Remove(const char* key) {
    HKEY h = OpenSettings(true);
    if (!h) return;
    RegDeleteValueW(h, Utf8ToWide(key).c_str());
    RegCloseKey(h);
}

} /* namespace utakaze_settings */
