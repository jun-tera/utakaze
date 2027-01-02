/* UtakazeSettings.cpp — 詩風（Windows 版）の設定画面
 *
 * 独立した設定プログラム。読み書きの実体は TSF の殻と共有する
 * 設定ストア（shared/SettingsStore。HKCU\Software\Utakaze）で、
 * 項目と選択肢の組み立ては macOS の SettingsModel／SettingsWindow
 * に揃えた：
 * - 確定モデル（純風／儘風）で配列の選択肢が切り替わる
 * - 利用者は「配列」を選ぶだけ。「エンジン」という言葉は出さない
 * - パネルの表示は「ガイド面」「漢字面」の2分類
 * - キーボード種別は自動判別／ANSI／JIS／ISO の手動上書き
 * 書き込みは「適用」か「OK」の時にまとめて行う（macOS は項目ごと
 * の即時書き込みだが、ここは Windows の設定画面の作法に寄せた）。
 */
#include <windows.h>
#include <commdlg.h>
#include <shlobj.h>
#include <algorithm>
#include <string>
#include <vector>
#include "../shared/SettingsStore.h"
#include "resource.h"

namespace {

using utakaze_settings::GetStringValue;

/* ---- 文字列の変換 ---- */

std::wstring Utf8ToWide(const std::string& s) {
    if (s.empty()) return L"";
    int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(),
                                nullptr, 0);
    if (n <= 0) return L"";
    std::wstring w((size_t)n, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), w.data(), n);
    return w;
}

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

std::wstring ExeDirectory() {
    wchar_t path[MAX_PATH * 2] = {};
    GetModuleFileNameW(nullptr, path, (DWORD)(sizeof(path) / sizeof(path[0])));
    std::wstring s = path;
    size_t pos = s.find_last_of(L"\\/");
    return pos == std::wstring::npos ? s : s.substr(0, pos);
}

std::wstring UserDataDirectory() {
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

bool FileExists(const std::wstring& path) {
    DWORD a = GetFileAttributesW(path.c_str());
    return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
}

/* ---- 配列の選択肢（SettingsModel の写し） ---- */

struct Choice {
    std::string id;
    std::wstring title;
    std::wstring detail;
    bool enabled = true;
};

/* JSON の軽い読み取り：format と name、engine.type だけを拾う。
   SettingsModel.classify と同じ振り分け（prefix-face と
   romaji-table のみ有効。それ以外は理由つきで選べない） */
bool ReadJsonStringField(const std::string& text, const char* field,
                         size_t from, std::string* out) {
    std::string needle = std::string("\"") + field + "\"";
    size_t pos = text.find(needle, from);
    if (pos == std::string::npos) return false;
    pos = text.find(':', pos + needle.size());
    if (pos == std::string::npos) return false;
    pos = text.find('"', pos);
    if (pos == std::string::npos) return false;
    size_t end = pos + 1;
    std::string value;
    while (end < text.size() && text[end] != '"') {
        if (text[end] == '\\' && end + 1 < text.size()) end++;
        value += text[end];
        end++;
    }
    if (end >= text.size()) return false;
    *out = value;
    return true;
}

Choice ClassifyJson(const std::wstring& path, const std::string& name) {
    Choice choice;
    choice.id = "json:" + name;
    HANDLE h = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
                           nullptr, OPEN_EXISTING, 0, nullptr);
    if (h == INVALID_HANDLE_VALUE) {
        choice.title = Utf8ToWide(name);
        choice.detail = L"読み込めませんでした";
        choice.enabled = false;
        return choice;
    }
    LARGE_INTEGER size = {};
    GetFileSizeEx(h, &size);
    std::string text;
    if (size.QuadPart > 0 && size.QuadPart < 16 * 1024 * 1024) {
        text.resize((size_t)size.QuadPart);
        DWORD read = 0;
        ReadFile(h, text.data(), (DWORD)text.size(), &read, nullptr);
        text.resize(read);
    }
    CloseHandle(h);

    std::string format;
    if (!ReadJsonStringField(text, "format", 0, &format) ||
        format != "utakaze.kana-layout") {
        choice.title = Utf8ToWide(name);
        choice.detail = L"読み込めませんでした";
        choice.enabled = false;
        return choice;
    }
    std::string title = name;
    ReadJsonStringField(text, "name", 0, &title);
    choice.title = Utf8ToWide(title);
    size_t enginePos = text.find("\"engine\"");
    std::string type;
    if (enginePos == std::string::npos ||
        !ReadJsonStringField(text, "type", enginePos, &type)) {
        choice.detail = L"種別が分かりません";
        choice.enabled = false;
        return choice;
    }
    if (type == "prefix-face") {
        choice.detail = L"面型の配列";
    } else if (type == "romaji-table") {
        choice.detail = L"ローマ字表型の配列";
    } else if (type == "chord-face") {
        choice.detail = L"同時打鍵型はまだ扱えません";
        choice.enabled = false;
    } else if (type == "state-machine") {
        choice.detail = L"この種別は専用エンジンが必要です";
        choice.enabled = false;
    } else {
        choice.detail = L"種別が分かりません";
        choice.enabled = false;
    }
    return choice;
}

std::vector<Choice> JsonLayouts() {
    std::vector<Choice> out;
    std::vector<std::wstring> dirs = {
        UserDataDirectory() + L"\\layouts",
        ExeDirectory() + L"\\Resources\\layouts",
    };
    for (const std::wstring& dir : dirs) {
        std::vector<std::wstring> files;
        WIN32_FIND_DATAW fd = {};
        HANDLE h = FindFirstFileW((dir + L"\\*.json").c_str(), &fd);
        if (h != INVALID_HANDLE_VALUE) {
            do {
                if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
                    files.push_back(fd.cFileName);
                }
            } while (FindNextFileW(h, &fd));
            FindClose(h);
        }
        std::sort(files.begin(), files.end());
        for (const std::wstring& file : files) {
            std::wstring base = file.substr(0, file.size() - 5);  /* .json */
            out.push_back(ClassifyJson(dir + L"\\" + file, WideToUtf8(base)));
        }
    }
    return out;
}

bool CodeTableAvailable(const std::string& name) {
    /* CodeTable.dataAvailable の探索順の写し */
    std::wstring file = Utf8ToWide(name) + L".rule";
    std::string dirSetting;
    if (GetStringValue("mamakaze.codeTableDir", &dirSetting) &&
        !dirSetting.empty()) {
        if (FileExists(Utf8ToWide(dirSetting) + L"\\" + file)) return true;
    }
    if (FileExists(UserDataDirectory() + L"\\code-tables\\" + file)) return true;
    if (FileExists(ExeDirectory() + L"\\Resources\\code-tables\\" + file)) return true;
    if (FileExists(ExeDirectory() + L"\\Resources\\" + file)) return true;
    return false;
}

std::vector<Choice> BuildChoices(bool mamakaze) {
    std::vector<Choice> choices;
    if (mamakaze) {
        choices.push_back({"romaji-rules", L"ローマ字入力",
                           L"内蔵ローマ字＋規則ファイル", true});
        const struct { const char* name; const wchar_t* title; } tables[] = {
            {"tcode", L"T-Code"}, {"tut", L"TUT-Code"},
        };
        for (const auto& t : tables) {
            if (CodeTableAvailable(t.name)) {
                choices.push_back({std::string("code:") + t.name, t.title,
                                   L"コード表", true});
            } else {
                choices.push_back({std::string("code:") + t.name, t.title,
                                   L"データが見つかりません", false});
            }
        }
        return choices;
    }
    choices.push_back({"romaji", L"ローマ字入力", L"内蔵", true});
    choices.push_back({"shirabe", L"調（しらべ）", L"内蔵", true});
    std::vector<std::string> seen;
    for (const Choice& entry : JsonLayouts()) {
        std::string name = entry.id.substr(5);  /* "json:" を外す */
        if (std::find(seen.begin(), seen.end(), name) != seen.end()) continue;
        seen.push_back(name);
        choices.push_back(entry);
    }
    if (std::find(seen.begin(), seen.end(), "tk-code") == seen.end()) {
        choices.push_back({"json:tk-code", L"TK-Code",
                           L"データ未同梱（転記作業中）", false});
    }
    return choices;
}

/* いま保存されている配列の識別子（SettingsModel.selectedChoiceID） */
std::string SelectedChoiceId(bool mamakaze) {
    if (mamakaze) {
        std::string code;
        if (GetStringValue("mamakaze.codeTable", &code) && !code.empty()) {
            return "code:" + code;
        }
        return "romaji-rules";
    }
    std::string engine;
    GetStringValue("kanaEngine", &engine);
    if (engine == "shirabe") return "shirabe";
    if (engine == "json") {
        std::string layout;
        if (!GetStringValue("kanaLayout", &layout) || layout.empty()) {
            layout = "hana";
        }
        return "json:" + layout;
    }
    return "romaji";
}

/* 配列の選択を保存する（SettingsModel.select の写し） */
void ApplyChoice(bool mamakaze, const std::string& id) {
    if (mamakaze) {
        if (id.rfind("code:", 0) == 0) {
            utakaze_settings::SetString("mamakaze.codeTable",
                                        id.substr(5).c_str());
        } else {
            utakaze_settings::Remove("mamakaze.codeTable");
        }
        return;
    }
    if (id == "shirabe") {
        utakaze_settings::SetString("kanaEngine", "shirabe");
    } else if (id.rfind("json:", 0) == 0) {
        utakaze_settings::SetString("kanaEngine", "json");
        utakaze_settings::SetString("kanaLayout", id.substr(5).c_str());
    } else {
        utakaze_settings::SetString("kanaEngine", "romaji");
    }
}

/* パネルの表示（未設定時は true。旧 panelVisible の明示 false を
   引き継ぐ。SettingsModel の読み取りの写し） */
bool PanelVisible(const char* key) {
    if (utakaze_settings::HasValue(key)) {
        return utakaze_settings::GetBool(key);
    }
    if (utakaze_settings::HasValue("panelVisible")) {
        return utakaze_settings::GetBool("panelVisible");
    }
    return true;
}

/* ---- ダイアログ ---- */

std::vector<Choice> g_choices;
bool g_uiMamakaze = false;

void RebuildLayoutList(HWND dlg) {
    HWND list = GetDlgItem(dlg, IDC_LIST_LAYOUT);
    SendMessageW(list, LB_RESETCONTENT, 0, 0);
    g_choices = BuildChoices(g_uiMamakaze);
    for (size_t i = 0; i < g_choices.size(); i++) {
        std::wstring line = g_choices[i].title;
        if (!g_choices[i].detail.empty()) {
            line += L"（";
            line += g_choices[i].detail;
            line += L"）";
        }
        LRESULT idx = SendMessageW(list, LB_ADDSTRING, 0, (LPARAM)line.c_str());
        SendMessageW(list, LB_SETITEMDATA, (WPARAM)idx, (LPARAM)i);
    }
    std::string current = SelectedChoiceId(g_uiMamakaze);
    for (size_t i = 0; i < g_choices.size(); i++) {
        if (g_choices[i].id == current) {
            SendMessageW(list, LB_SETCURSEL, (WPARAM)i, 0);
            break;
        }
    }
}

void LoadControls(HWND dlg) {
    std::string model;
    bool mamakaze = GetStringValue("determinationModel", &model) &&
                    model == "mamakaze";
    g_uiMamakaze = mamakaze;
    CheckRadioButton(dlg, IDC_RADIO_JUNPU, IDC_RADIO_MAMAKAZE,
                     mamakaze ? IDC_RADIO_MAMAKAZE : IDC_RADIO_JUNPU);
    RebuildLayoutList(dlg);

    std::string keyLayout;
    bool is40 = GetStringValue("keyLayout", &keyLayout) && keyLayout == "40";
    CheckRadioButton(dlg, IDC_RADIO_KEY30, IDC_RADIO_KEY40,
                     is40 ? IDC_RADIO_KEY40 : IDC_RADIO_KEY30);

    HWND combo = GetDlgItem(dlg, IDC_COMBO_KIND);
    SendMessageW(combo, CB_RESETCONTENT, 0, 0);
    const wchar_t* kinds[] = {L"自動判別", L"ANSI", L"JIS", L"ISO"};
    for (const wchar_t* k : kinds) {
        SendMessageW(combo, CB_ADDSTRING, 0, (LPARAM)k);
    }
    std::string kind;
    int kindIndex = 0;
    if (GetStringValue("keyboardKind", &kind)) {
        if (kind == "ansi") kindIndex = 1;
        else if (kind == "jis") kindIndex = 2;
        else if (kind == "iso") kindIndex = 3;
    }
    SendMessageW(combo, CB_SETCURSEL, kindIndex, 0);

    CheckDlgButton(dlg, IDC_CHECK_UIOP,
                   utakaze_settings::GetBool("ctrlUiopMirror")
                       ? BST_CHECKED : BST_UNCHECKED);
    CheckDlgButton(dlg, IDC_CHECK_GUIDE,
                   PanelVisible("guidePanelVisible") ? BST_CHECKED : BST_UNCHECKED);
    CheckDlgButton(dlg, IDC_CHECK_KANJI,
                   PanelVisible("kanjiPanelVisible") ? BST_CHECKED : BST_UNCHECKED);
    std::string panelLayout;
    bool square = GetStringValue("panelLayout", &panelLayout) &&
                  panelLayout == "square";
    CheckRadioButton(dlg, IDC_RADIO_PANEL_SQUARE, IDC_RADIO_PANEL_STAG,
                     square ? IDC_RADIO_PANEL_SQUARE : IDC_RADIO_PANEL_STAG);

    std::string userDict, rule;
    if (GetStringValue("mamakazeUserDictionaryPath", &userDict)) {
        SetDlgItemTextW(dlg, IDC_EDIT_USERDICT, Utf8ToWide(userDict).c_str());
    }
    if (GetStringValue("mamakazeRuleFilePath", &rule)) {
        SetDlgItemTextW(dlg, IDC_EDIT_RULE, Utf8ToWide(rule).c_str());
    }
    CheckDlgButton(dlg, IDC_CHECK_AZIK,
                   utakaze_settings::GetBool("mamakaze.azikEnabled")
                       ? BST_CHECKED : BST_UNCHECKED);
    EnableWindow(GetDlgItem(dlg, IDC_CHECK_AZIK), mamakaze ? TRUE : FALSE);
}

/* パスの欄：空欄はキー削除（標準の場所）。存在しないファイルが
   指定されたら前の値へ戻して知らせる（macOS の作法） */
bool SavePathField(HWND dlg, int editId, const char* key, const wchar_t* what) {
    wchar_t buf[MAX_PATH * 2] = {};
    GetDlgItemTextW(dlg, editId, buf, (int)(sizeof(buf) / sizeof(buf[0])));
    std::wstring path = buf;
    if (path.empty()) {
        utakaze_settings::Remove(key);
        return true;
    }
    if (!FileExists(path)) {
        std::wstring msg = what;
        msg += L" のファイルが見つかりませんでした。置き場所は前の値に戻しました。";
        MessageBoxW(dlg, msg.c_str(), L"詩風の設定", MB_OK | MB_ICONWARNING);
        std::string old;
        if (GetStringValue(key, &old)) {
            SetDlgItemTextW(dlg, editId, Utf8ToWide(old).c_str());
        } else {
            SetDlgItemTextW(dlg, editId, L"");
        }
        return false;
    }
    utakaze_settings::SetString(key, WideToUtf8(path).c_str());
    return true;
}

void SaveControls(HWND dlg) {
    bool mamakaze = IsDlgButtonChecked(dlg, IDC_RADIO_MAMAKAZE) == BST_CHECKED;
    if (mamakaze) {
        utakaze_settings::SetString("determinationModel", "mamakaze");
    } else {
        utakaze_settings::Remove("determinationModel");
    }

    HWND list = GetDlgItem(dlg, IDC_LIST_LAYOUT);
    LRESULT sel = SendMessageW(list, LB_GETCURSEL, 0, 0);
    if (sel != LB_ERR) {
        LRESULT data = SendMessageW(list, LB_GETITEMDATA, (WPARAM)sel, 0);
        if (data != LB_ERR && (size_t)data < g_choices.size() &&
            g_choices[(size_t)data].enabled) {
            ApplyChoice(mamakaze, g_choices[(size_t)data].id);
        }
    }

    utakaze_settings::SetString(
        "keyLayout",
        IsDlgButtonChecked(dlg, IDC_RADIO_KEY40) == BST_CHECKED ? "40" : "30");

    LRESULT kind = SendDlgItemMessageW(dlg, IDC_COMBO_KIND, CB_GETCURSEL, 0, 0);
    const char* kindValues[] = {nullptr, "ansi", "jis", "iso"};
    if (kind >= 0 && kind <= 3 && kindValues[kind]) {
        utakaze_settings::SetString("keyboardKind", kindValues[kind]);
    } else {
        utakaze_settings::Remove("keyboardKind");
    }

    utakaze_settings::SetBool("ctrlUiopMirror",
                              IsDlgButtonChecked(dlg, IDC_CHECK_UIOP) == BST_CHECKED);
    utakaze_settings::SetBool("guidePanelVisible",
                              IsDlgButtonChecked(dlg, IDC_CHECK_GUIDE) == BST_CHECKED);
    utakaze_settings::SetBool("kanjiPanelVisible",
                              IsDlgButtonChecked(dlg, IDC_CHECK_KANJI) == BST_CHECKED);
    utakaze_settings::SetString(
        "panelLayout",
        IsDlgButtonChecked(dlg, IDC_RADIO_PANEL_SQUARE) == BST_CHECKED
            ? "square" : "staggered");

    SavePathField(dlg, IDC_EDIT_USERDICT, "mamakazeUserDictionaryPath",
                  L"ユーザー辞書");
    SavePathField(dlg, IDC_EDIT_RULE, "mamakazeRuleFilePath", L"my.rule");
    utakaze_settings::SetBool("mamakaze.azikEnabled",
                              IsDlgButtonChecked(dlg, IDC_CHECK_AZIK) == BST_CHECKED);
}

bool BrowseForFile(HWND dlg, int editId) {
    wchar_t buf[MAX_PATH * 2] = {};
    GetDlgItemTextW(dlg, editId, buf, (int)(sizeof(buf) / sizeof(buf[0])));
    OPENFILENAMEW ofn = {};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = dlg;
    ofn.lpstrFile = buf;
    ofn.nMaxFile = (DWORD)(sizeof(buf) / sizeof(buf[0]));
    ofn.lpstrFilter = L"すべてのファイル\0*.*\0";
    ofn.Flags = OFN_FILEMUSTEXIST | OFN_HIDEREADONLY;
    if (GetOpenFileNameW(&ofn)) {
        SetDlgItemTextW(dlg, editId, buf);
        return true;
    }
    return false;
}

INT_PTR CALLBACK DlgProc(HWND dlg, UINT msg, WPARAM wParam, LPARAM lParam) {
    (void)lParam;
    switch (msg) {
    case WM_INITDIALOG:
        LoadControls(dlg);
        return TRUE;
    case WM_COMMAND:
        switch (LOWORD(wParam)) {
        case IDC_RADIO_JUNPU:
        case IDC_RADIO_MAMAKAZE:
            if (HIWORD(wParam) == BN_CLICKED) {
                g_uiMamakaze =
                    IsDlgButtonChecked(dlg, IDC_RADIO_MAMAKAZE) == BST_CHECKED;
                EnableWindow(GetDlgItem(dlg, IDC_CHECK_AZIK),
                             g_uiMamakaze ? TRUE : FALSE);
                RebuildLayoutList(dlg);
            }
            return TRUE;
        case IDC_LIST_LAYOUT:
            if (HIWORD(wParam) == LBN_SELCHANGE) {
                /* 選べない選択肢は選択を戻す（macOS の作法） */
                HWND list = GetDlgItem(dlg, IDC_LIST_LAYOUT);
                LRESULT sel = SendMessageW(list, LB_GETCURSEL, 0, 0);
                if (sel != LB_ERR) {
                    LRESULT data =
                        SendMessageW(list, LB_GETITEMDATA, (WPARAM)sel, 0);
                    if (data != LB_ERR && (size_t)data < g_choices.size() &&
                        !g_choices[(size_t)data].enabled) {
                        std::string current = SelectedChoiceId(g_uiMamakaze);
                        for (size_t i = 0; i < g_choices.size(); i++) {
                            if (g_choices[i].id == current) {
                                SendMessageW(list, LB_SETCURSEL, (WPARAM)i, 0);
                                break;
                            }
                        }
                    }
                }
            }
            return TRUE;
        case IDC_BTN_USERDICT:
            BrowseForFile(dlg, IDC_EDIT_USERDICT);
            return TRUE;
        case IDC_BTN_RULE:
            BrowseForFile(dlg, IDC_EDIT_RULE);
            return TRUE;
        case IDC_APPLY:
            SaveControls(dlg);
            return TRUE;
        case IDOK:
            SaveControls(dlg);
            EndDialog(dlg, IDOK);
            return TRUE;
        case IDCANCEL:
            EndDialog(dlg, IDCANCEL);
            return TRUE;
        }
        return FALSE;
    case WM_CLOSE:
        EndDialog(dlg, IDCANCEL);
        return TRUE;
    }
    return FALSE;
}

} /* namespace */

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE, LPWSTR, int) {
    DialogBoxParamW(hInstance, MAKEINTRESOURCEW(IDD_SETTINGS), nullptr,
                    DlgProc, 0);
    return 0;
}
