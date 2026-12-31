/* main.cpp — 設定ストアの相互検証（Windows）
 *
 * 設定画面プログラムが使う共有ストア（shared/SettingsStore）と、
 * TSF の殻の host コールバック（HostCallbacks）が、同じレジストリ
 * （HKCU\Software\Utakaze）を同じ形式で読み書きできることを
 * 確かめる。片方が書いた値をもう片方が読む往復を、文字列・
 * 真偽値・日本語文字列・削除で見る。
 *
 * 実行環境の実キーを一時的に使うため、元の値は退避して最後に
 * 戻す（無かったキーは消す）。CI（windows-latest）と実機の
 * どちらでも実行できる。
 */
#include <windows.h>
#include <cstdio>
#include <cstring>
#include <string>
#include "../shared/SettingsStore.h"
#include "HostCallbacks.h"

namespace {

int g_failures = 0;
int g_checks = 0;

void Check(const char* name, bool ok) {
    g_checks++;
    if (!ok) g_failures++;
    std::printf("[%s] %s\n", ok ? "ok" : "FAIL", name);
}

void CheckStr(const char* name, const std::string& got, const char* want) {
    bool ok = got == want;
    g_checks++;
    if (!ok) g_failures++;
    std::printf("[%s] %s (got=%s want=%s)\n", ok ? "ok" : "FAIL", name,
                got.c_str(), want);
}

/* 元の値の退避 */
struct Saved {
    bool existed = false;
    bool isDword = false;
    DWORD dword = 0;
    std::string str;
};

Saved SaveKey(const char* key) {
    Saved s;
    char buf[1024];
    if (utakaze_settings::GetString(key, buf, sizeof(buf)) >= 0) {
        s.existed = true;
        s.isDword = false;
        s.str = buf;
    } else if (utakaze_settings::HasValue(key)) {
        s.existed = true;
        s.isDword = true;
        s.dword = utakaze_settings::GetBool(key) ? 1 : 0;
    }
    return s;
}

void RestoreKey(const char* key, const Saved& s) {
    if (!s.existed) {
        utakaze_settings::Remove(key);
    } else if (s.isDword) {
        utakaze_settings::SetBool(key, s.dword != 0);
    } else {
        utakaze_settings::SetString(key, s.str.c_str());
    }
}

} /* namespace */

int main() {
    const char* keys[] = {"determinationModel", "kanaEngine", "kanaLayout",
                          "guidePanelVisible", "utakazeTestScratch"};
    Saved saved[5];
    for (int i = 0; i < 5; i++) saved[i] = SaveKey(keys[i]);

    utakaze_host_t host = MakeUtakazeHost(GetModuleHandleW(nullptr));
    if (!host.settings_get_string || !host.settings_set_string) {
        std::printf("[FAIL] host コールバックが組み立てられなかった\n");
        return 1;
    }

    /* 1. 共有ストア（設定画面側）→ 殻の読み取り */
    utakaze_settings::SetString("determinationModel", "mamakaze");
    {
        char buf[64] = {};
        int32_t n = host.settings_get_string(host.context,
                                             "determinationModel",
                                             buf, sizeof(buf));
        Check("共有ストア→殻：文字列が読める", n >= 0);
        CheckStr("共有ストア→殻：値が一致", buf, "mamakaze");
        Check("共有ストア→殻：has_value",
              host.settings_has_value(host.context, "determinationModel"));
    }

    /* 2. 殻の書き込み → 共有ストアの読み取り */
    host.settings_set_string(host.context, "kanaEngine", "json");
    {
        std::string value;
        Check("殻→共有ストア：文字列が読める",
              utakaze_settings::GetStringValue("kanaEngine", &value));
        CheckStr("殻→共有ストア：値が一致", value, "json");
    }

    /* 3. 真偽値の往復（REG_DWORD） */
    utakaze_settings::SetBool("guidePanelVisible", false);
    Check("共有ストア→殻：false が読める",
          !host.settings_get_bool(host.context, "guidePanelVisible"));
    host.settings_set_bool(host.context, "guidePanelVisible", true);
    Check("殻→共有ストア：true が読める",
          utakaze_settings::GetBool("guidePanelVisible"));

    /* 4. 日本語文字列の往復（REG_SZ の UTF-16 経由） */
    utakaze_settings::SetString("utakazeTestScratch", "日本語テスト");
    {
        char buf[64] = {};
        int32_t n = host.settings_get_string(host.context,
                                             "utakazeTestScratch",
                                             buf, sizeof(buf));
        Check("日本語：殻で読める", n >= 0);
        CheckStr("日本語：値が一致", buf, "日本語テスト");
    }

    /* 5. 削除の往復 */
    utakaze_settings::SetString("kanaLayout", "hana");
    host.settings_remove(host.context, "kanaLayout");
    {
        char buf[64] = {};
        Check("削除：共有ストアで未設定になる",
              utakaze_settings::GetString("kanaLayout", buf, sizeof(buf)) < 0);
        Check("削除：殻でも未設定",
              !host.settings_has_value(host.context, "kanaLayout"));
    }

    /* 6. 未設定の真偽値は false（既定値の作法の前提） */
    utakaze_settings::Remove("utakazeTestScratch");
    Check("未設定の bool は false",
          !host.settings_get_bool(host.context, "utakazeTestScratch"));

    for (int i = 0; i < 5; i++) RestoreKey(keys[i], saved[i]);

    std::printf("settings-store test: %d/%d passed\n",
                g_checks - g_failures, g_checks);
    return g_failures == 0 ? 0 : 1;
}
