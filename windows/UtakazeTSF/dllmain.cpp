/* dllmain.cpp — DLL の入口、クラスファクトリ、登録
 *
 * 登録の内容：
 * - HKCR\CLSID\{CLSID} の InprocServer32（ThreadingModel=Apartment）
 * - TSF の言語プロファイル（日本語 0x0411、表示名「詩風」）
 * - カテゴリ GUID_TFCAT_TIP_KEYBOARD
 * 第3段（実機検証）が済むまでは、登録しても実機での有効化確認は
 * していない段階のコードである。
 */
#include <windows.h>
#include <initguid.h>
#include <msctf.h>
#include <olectl.h>
#include <strsafe.h>
#include "TextService.h"

HMODULE g_hModule = nullptr;
long g_objectCount = 0;
long g_lockCount = 0;

/* {[EF9B63BC-F5D0-4A4D-91DC-0F2DEA86E88E]} */
DEFINE_GUID(CLSID_UtakazeTextService_G, 0xef9b63bc, 0xf5d0, 0x4a4d,
            0x91, 0xdc, 0x0f, 0x2d, 0xea, 0x86, 0xe8, 0x8e);
/* {1553237B-2603-4790-A11E-6CF666423B3E} */
DEFINE_GUID(GUID_UtakazeProfile_G, 0x1553237b, 0x2603, 0x4790,
            0xa1, 0x1e, 0x6c, 0xf6, 0x66, 0x42, 0x3b, 0x3e);

const CLSID CLSID_UtakazeTextService = CLSID_UtakazeTextService_G;
const GUID GUID_UtakazeProfile = GUID_UtakazeProfile_G;

namespace {

/* ---- クラスファクトリ ---- */

class ClassFactory : public IClassFactory {
public:
    STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
        if (!ppv) return E_INVALIDARG;
        *ppv = nullptr;
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IClassFactory)) {
            *ppv = (IClassFactory*)this;
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }
    STDMETHODIMP_(ULONG) AddRef() override {
        return (ULONG)InterlockedIncrement(&ref_);
    }
    STDMETHODIMP_(ULONG) Release() override {
        long r = InterlockedDecrement(&ref_);
        if (r == 0) delete this;
        return (ULONG)r;
    }
    STDMETHODIMP CreateInstance(IUnknown* pUnkOuter, REFIID riid,
                                void** ppv) override {
        if (!ppv) return E_INVALIDARG;
        *ppv = nullptr;
        if (pUnkOuter) return CLASS_E_NOAGGREGATION;
        TextService* service = new TextService();
        if (!service) return E_OUTOFMEMORY;
        HRESULT hr = service->QueryInterface(riid, ppv);
        service->Release();
        return hr;
    }
    STDMETHODIMP LockServer(BOOL fLock) override {
        if (fLock) InterlockedIncrement(&g_lockCount);
        else InterlockedDecrement(&g_lockCount);
        return S_OK;
    }

private:
    long ref_ = 1;
};

/* ---- レジストリの補助 ---- */

std::wstring ClsidKeyPath() {
    wchar_t clsidText[64] = {};
    StringFromGUID2(CLSID_UtakazeTextService, clsidText, 64);
    return std::wstring(L"CLSID\\") + clsidText;
}

bool SetRegString(HKEY root, const std::wstring& subKey,
                  const wchar_t* valueName, const std::wstring& value) {
    HKEY h = nullptr;
    if (RegCreateKeyExW(root, subKey.c_str(), 0, nullptr, 0,
                        KEY_WRITE, nullptr, &h, nullptr) != ERROR_SUCCESS) {
        return false;
    }
    LONG r = RegSetValueExW(h, valueName, 0, REG_SZ,
                            (const BYTE*)value.c_str(),
                            (DWORD)((value.size() + 1) * sizeof(wchar_t)));
    RegCloseKey(h);
    return r == ERROR_SUCCESS;
}

std::wstring ModulePath() {
    wchar_t path[MAX_PATH * 2] = {};
    GetModuleFileNameW(g_hModule, path, (DWORD)(sizeof(path) / sizeof(path[0])));
    return path;
}

HRESULT RegisterProfiles() {
    ITfInputProcessorProfiles* pProfiles = nullptr;
    HRESULT hr = CoCreateInstance(CLSID_TF_InputProcessorProfiles, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_ITfInputProcessorProfiles,
                                  (void**)&pProfiles);
    if (FAILED(hr)) return hr;

    hr = pProfiles->Register(CLSID_UtakazeTextService);
    if (SUCCEEDED(hr)) {
        const wchar_t* desc = L"詩風";
        hr = pProfiles->AddLanguageProfile(
            CLSID_UtakazeTextService, 0x0411, GUID_UtakazeProfile,
            desc, (ULONG)wcslen(desc), nullptr, 0, 0);
    }
    if (SUCCEEDED(hr)) {
        ITfCategoryMgr* pCategory = nullptr;
        if (SUCCEEDED(CoCreateInstance(CLSID_TF_CategoryMgr, nullptr,
                                       CLSCTX_INPROC_SERVER,
                                       IID_ITfCategoryMgr, (void**)&pCategory))) {
            pCategory->RegisterCategory(CLSID_UtakazeTextService,
                                        GUID_TFCAT_TIP_KEYBOARD,
                                        CLSID_UtakazeTextService);
            pCategory->Release();
        }
        pProfiles->EnableLanguageProfile(CLSID_UtakazeTextService, 0x0411,
                                         GUID_UtakazeProfile, TRUE);
    }
    pProfiles->Release();
    return hr;
}

void UnregisterProfiles() {
    ITfInputProcessorProfiles* pProfiles = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_TF_InputProcessorProfiles, nullptr,
                                   CLSCTX_INPROC_SERVER,
                                   IID_ITfInputProcessorProfiles,
                                   (void**)&pProfiles))) {
        ITfCategoryMgr* pCategory = nullptr;
        if (SUCCEEDED(CoCreateInstance(CLSID_TF_CategoryMgr, nullptr,
                                       CLSCTX_INPROC_SERVER,
                                       IID_ITfCategoryMgr, (void**)&pCategory))) {
            pCategory->UnregisterCategory(CLSID_UtakazeTextService,
                                          GUID_TFCAT_TIP_KEYBOARD,
                                          CLSID_UtakazeTextService);
            pCategory->Release();
        }
        pProfiles->Unregister(CLSID_UtakazeTextService);
        pProfiles->Release();
    }
}

} /* namespace */

/* ---- DLL の輸出 ---- */

BOOL WINAPI DllMain(HMODULE hModule, DWORD reason, LPVOID reserved) {
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        g_hModule = hModule;
        DisableThreadLibraryCalls(hModule);
    }
    return TRUE;
}

STDAPI DllGetClassObject(REFCLSID rclsid, REFIID riid, void** ppv) {
    if (!ppv) return E_INVALIDARG;
    *ppv = nullptr;
    if (!IsEqualCLSID(rclsid, CLSID_UtakazeTextService)) {
        return CLASS_E_CLASSNOTAVAILABLE;
    }
    ClassFactory* factory = new ClassFactory();
    if (!factory) return E_OUTOFMEMORY;
    HRESULT hr = factory->QueryInterface(riid, ppv);
    factory->Release();
    return hr;
}

STDAPI DllCanUnloadNow() {
    // 常に S_FALSE（プロセスが終わるまで解放しない）。
    // 依存する Swift 製 UtakazeCore.dll は FreeLibrary による解放で
    // デタッチ処理が返ってこないことを CI で実測したため（2026-12-31。
    // ロードのみ→FreeLibrary でも再現）。ホスト側の CoFreeUnusedLibraries
    // 等による途中解放を避け、解放はプロセス終了時に寄せる
    return S_FALSE;
}

STDAPI DllRegisterServer() {
    std::wstring key = ClsidKeyPath();
    if (!SetRegString(HKEY_CLASSES_ROOT, key, nullptr, L"詩風")) {
        return E_FAIL;
    }
    if (!SetRegString(HKEY_CLASSES_ROOT, key + L"\\InprocServer32",
                      nullptr, ModulePath())) {
        return E_FAIL;
    }
    if (!SetRegString(HKEY_CLASSES_ROOT, key + L"\\InprocServer32",
                      L"ThreadingModel", L"Apartment")) {
        return E_FAIL;
    }
    return RegisterProfiles();
}

STDAPI DllUnregisterServer() {
    UnregisterProfiles();
    std::wstring key = ClsidKeyPath();
    RegDeleteTreeW(HKEY_CLASSES_ROOT, key.c_str());
    return S_OK;
}
