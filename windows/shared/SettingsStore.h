/* SettingsStore.h — 詩風・窓の設定ストア（レジストリ）の共有実装
 *
 * 設定の置き場所は HKCU\Software\Utakaze、値名は共通部の設定キー
 * （SettingsModel の集約）そのまま。文字列は REG_SZ（UTF-16 を
 * UTF-8 へ写す）、真偽値は REG_DWORD で持つ。TSF の殻
 * （HostCallbacks の host コールバック）と設定画面プログラム
 * （UtakazeSettings）の両方がこの1実装を使うので、読み書きの
 * 形式は常に一致する。
 *
 * 読み取りの契約は C の口のヘッダ（utakaze_core.h）と同じ：
 * - GetString は未設定（または REG_SZ でない）なら -1 を返し、
 *   設定があれば buf へ書ける分だけ書いて全長を返す
 * - GetBool は REG_DWORD をそのまま、REG_SZ の "true"／"1" も
 *   真として読む（手で書かれた値への互換）
 */
#pragma once

#include <windows.h>
#include <cstddef>
#include <cstdint>
#include <string>

namespace utakaze_settings {

/* 設定キーのパス（HKCU 配下） */
extern const wchar_t* kSettingsKeyPath;

int32_t GetString(const char* key, char* buf, size_t bufSize);
bool GetBool(const char* key);
bool HasValue(const char* key);
void SetString(const char* key, const char* value);
void SetBool(const char* key, bool value);
void Remove(const char* key);

/* std::string で受ける便宜版（未設定なら false） */
bool GetStringValue(const char* key, std::string* out);

} /* namespace utakaze_settings */
