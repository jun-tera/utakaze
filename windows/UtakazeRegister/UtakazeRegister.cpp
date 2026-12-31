// UtakazeRegister.cpp — TSF 登録／解除の小さなヘルパー
//
// 使い方：
//   UtakazeRegister.exe register   <UtakazeTSF.dll のパス>
//   UtakazeRegister.exe unregister <UtakazeTSF.dll のパス>
//
// なぜ regsvr32 でなく専用ヘルパーなのか（2026-12-31、CI で実測）：
// UtakazeTSF.dll が依存する Swift 製 UtakazeCore.dll は、読み込んだ
// プロセスから FreeLibrary で解放するとデタッチ処理が返ってこない
// （60秒のタイムアウトで実測。ロードのみ→FreeLibrary でも再現する）。
// regsvr32 は DllRegisterServer の後に必ず FreeLibrary するため、
// 登録自体は完了してもプロセスが終了せず、MSI のカスタムアクション
// として実行するとインストールが止まってしまう。
// このヘルパーは登録関数を呼んだら FreeLibrary せずに ExitProcess
// で終わる。プロセス終了時のデタッチ（reserved != NULL）は Swift
// ランタイム側が簡略化するため、止まらずに終了できる（同じ手順を
// ctypes から実行して即時完了することを CI で確認済み）。
//
// COM は STA で初期化する。TSF のプロファイル登録 API は STA 前提で、
// MTA では AddLanguageProfile が失敗する（実測 0x800706F4）。

#include <windows.h>
#include <objbase.h>
#include <cwchar>

namespace {

using RegisterFn = HRESULT (STDAPICALLTYPE*)();

int Fail(int code) {
    // 登録の成否だけを終了コードで返す。標準出力には何も出さない
    ::ExitProcess((UINT)code);
    return code;
}

} // namespace

int wmain(int argc, wchar_t** argv) {
    if (argc != 3) {
        return Fail(64);
    }
    const char* entryPoint = nullptr;
    if (wcscmp(argv[1], L"register") == 0) {
        entryPoint = "DllRegisterServer";
    } else if (wcscmp(argv[1], L"unregister") == 0) {
        entryPoint = "DllUnregisterServer";
    } else {
        return Fail(64);
    }

    HRESULT hr = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(hr)) {
        return Fail(65);
    }

    HMODULE module = ::LoadLibraryW(argv[2]);
    if (module == nullptr) {
        return Fail(66);
    }
    auto fn = reinterpret_cast<RegisterFn>(::GetProcAddress(module, entryPoint));
    if (fn == nullptr) {
        return Fail(67);
    }
    hr = fn();
    // ここで FreeLibrary しない（ファイル冒頭の注記参照）
    return Fail(FAILED(hr) ? 1 : 0);
}
