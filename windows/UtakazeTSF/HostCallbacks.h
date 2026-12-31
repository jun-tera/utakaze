/* HostCallbacks.h — 殻が共通部へ提供する host コールバックの実装
 *
 * 設定の置き場所：HKCU\Software\Utakaze（値名＝共通部の設定キー）。
 * 第4段の判断事項（設定の置き場所）の既定としてレジストリにした。
 * 資源の置き場所：同梱は DLL と同じフォルダの Resources、
 * 利用者側は %APPDATA%\Utakaze。
 * 診断ログは設定 keyDiagnosticLog が有効な時だけ OutputDebugString
 * へ出す（ファイルへは書かない。macOS 側の脅威モデル F1 の教訓）。
 */
#pragma once

#include <windows.h>
#include <string>
#include "utakaze_core.h"

/* utakaze_host_t を組み立てる。hModule は DLL のモジュール
   ハンドル（資源の基準位置）。context は使わない（NULL） */
utakaze_host_t MakeUtakazeHost(HMODULE hModule);

/* DLL と同じフォルダ（末尾の区切りなし） */
std::wstring ModuleDirectory(HMODULE hModule);

/* %APPDATA%\Utakaze のパス（無ければ空） */
std::wstring UserDataDirectoryPath();
