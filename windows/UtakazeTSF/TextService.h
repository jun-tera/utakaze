/* TextService.h — 詩風（Windows の殻）のテキストサービス
 *
 * ITfTextInputProcessor（有効化／無効化）、ITfKeyEventSink
 * （キー入力の受け取り）、ITfThreadMgrEventSink（入力先の切り替え
 * 検知）、ITfCompositionSink（コンポジションの終了通知）を実装し、
 * 共通部（C の口）との間でキーと指示と未確定文字列をやり取りする。
 *
 * 面（仮想鍵盤）の表示は FaceWindow が担い、表示内容は C の口の
 * 面の読み取り（utakaze_get_face 等）から SyncFace が組み立てる。
 * 表示の振り分け（panelGate）は口の橋側で適用済み。
 */
#pragma once

#include <windows.h>
#include <msctf.h>
#include <string>
#include <vector>
#include "utakaze_core.h"
#include "FaceWindow.h"

class TextService : public ITfTextInputProcessor,
                    public ITfKeyEventSink,
                    public ITfThreadMgrEventSink,
                    public ITfCompositionSink,
                    public FaceWindow::Delegate {
public:
    TextService();
    ~TextService();

    /* IUnknown */
    STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override;
    STDMETHODIMP_(ULONG) AddRef() override;
    STDMETHODIMP_(ULONG) Release() override;

    /* ITfTextInputProcessor */
    STDMETHODIMP Activate(ITfThreadMgr* pThreadMgr, TfClientId tfClientId) override;
    STDMETHODIMP Deactivate() override;

    /* ITfKeyEventSink */
    STDMETHODIMP OnSetFocus(BOOL fForeground) override;
    STDMETHODIMP OnTestKeyDown(ITfContext* pContext, WPARAM wParam,
                               LPARAM lParam, BOOL* pfEaten) override;
    STDMETHODIMP OnTestKeyUp(ITfContext* pContext, WPARAM wParam,
                             LPARAM lParam, BOOL* pfEaten) override;
    STDMETHODIMP OnKeyDown(ITfContext* pContext, WPARAM wParam,
                           LPARAM lParam, BOOL* pfEaten) override;
    STDMETHODIMP OnKeyUp(ITfContext* pContext, WPARAM wParam,
                         LPARAM lParam, BOOL* pfEaten) override;
    STDMETHODIMP OnPreservedKey(ITfContext* pContext, REFGUID rguid,
                                BOOL* pfEaten) override;

    /* ITfThreadMgrEventSink */
    STDMETHODIMP OnInitDocumentMgr(ITfDocumentMgr* pDocMgr) override;
    STDMETHODIMP OnUninitDocumentMgr(ITfDocumentMgr* pDocMgr) override;
    STDMETHODIMP OnSetFocus(ITfDocumentMgr* pDocMgrFocus,
                            ITfDocumentMgr* pDocMgrPrevFocus) override;
    STDMETHODIMP OnPushContext(ITfContext* pContext) override;
    STDMETHODIMP OnPopContext(ITfContext* pContext) override;

    /* ITfCompositionSink */
    STDMETHODIMP OnCompositionTerminated(TfEditCookie ecWrite,
                                         ITfComposition* pComposition) override;

    /* 編集セッション（TextService.cpp 内の EditSession）から呼ばれる。
       挿入の適用は insertText だけに絞った形で運ぶ */
    struct InstructionForApply {
        std::wstring text;
    };
    HRESULT ApplyNow(ITfContext* pContext, TfEditCookie ec,
                     const std::vector<InstructionForApply>& instructions,
                     const std::wstring& marked, bool hasMarked);

    /* FaceWindow::Delegate（面のマウス操作） */
    void OnFaceCellClicked(const std::string& keyUtf8) override;
    void OnFaceCloseClicked() override;

private:
    HRESULT InitKeyEventSink();
    HRESULT InitThreadMgrEventSink();
    void UninitSinks();

    /* エンジンの生成／破棄（設定 determinationModel で選択） */
    void CreateEngine();
    void DestroyEngine();

    /* キー1つ分：共通部へ渡し、指示と未確定を文脈へ反映する */
    HRESULT HandleKey(ITfContext* pContext, WPARAM wParam, LPARAM lParam,
                      bool* consumed);
    /* キーの適用本体（物理キーと面クリックの合成キーで共用）。
       指示の適用まで行い、最後に面の表示を同期する */
    HRESULT DispatchKey(ITfContext* pContext, const utakaze_key_t& key,
                        bool* consumed);
    /* 指示列（key_down／panel_close_requested の戻り）の適用。
       編集セッションが取れなかったら false（呼び出し側はキーの
       消費を取り消して素通しにする） */
    bool ApplyInstructions(ITfContext* pContext,
                           const utakaze_instruction_t* insts, int32_t total);
    /* コンポジションへ文字列を入れる／作る／畳む */
    HRESULT SetCompositionText(ITfContext* pContext, TfEditCookie ec,
                               const std::wstring& text);
    HRESULT EndComposition(ITfContext* pContext, TfEditCookie ec);

    /* 面の表示同期：口から面を読み、あれば出し、無ければ隠す。
       表示位置のアンカー（キャレット矩形）は表示中は凍結する
       （macOS の panelAnchorRect の作法） */
    void SyncFace(ITfContext* pContext);
    bool ReadFace(int which, FaceData* out);
    bool GetCaretRect(ITfContext* pContext, RECT* out);

    long refCount_ = 1;
    ITfThreadMgr* threadMgr_ = nullptr;
    TfClientId clientId_ = TF_CLIENTID_NULL;
    DWORD keySinkCookie_ = TF_INVALID_COOKIE;
    DWORD threadMgrSinkCookie_ = TF_INVALID_COOKIE;

    utakaze_host_t host_{};
    bool hostReady_ = false;
    utakaze_engine_t* engine_ = nullptr;
    ITfComposition* composition_ = nullptr;
    ITfContext* lastContext_ = nullptr;
    /* 直近にコンポジションへ入れた未確定（同期の差分判定用） */
    std::wstring lastMarked_;

    FaceWindow faceWindow_;
    ITfContext* faceContext_ = nullptr;
    RECT faceAnchor_{};
    bool faceAnchorValid_ = false;
};

/* DLL のモジュールハンドル（dllmain.cpp が持つ） */
extern HMODULE g_hModule;
/* オブジェクト数とロック数（DllCanUnloadNow 用） */
extern long g_objectCount;
extern long g_lockCount;

/* このサービスの CLSID とプロファイル GUID（dllmain.cpp で定義） */
extern const CLSID CLSID_UtakazeTextService;
extern const GUID GUID_UtakazeProfile;
