/* TextService.cpp — テキストサービスの実装 */
#include "TextService.h"
#include "KeyMap.h"
#include "HostCallbacks.h"

namespace {

std::wstring Utf8ToWide(const char* s) {
    if (!s) return L"";
    int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, nullptr, 0);
    if (n <= 1) return L"";
    std::wstring w((size_t)(n - 1), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s, -1, w.data(), n);
    return w;
}

/* 編集セッション：ApplyNow を文脈の編集クッキーの下で走らせる */
class EditSession : public ITfEditSession {
public:
    EditSession(TextService* service, ITfContext* context,
                std::vector<TextService::InstructionForApply> insts,
                std::wstring marked, bool hasMarked)
        : service_(service), context_(context), insts_(std::move(insts)),
          marked_(std::move(marked)), hasMarked_(hasMarked) {
        context_->AddRef();
    }
    ~EditSession() { context_->Release(); }

    STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
        if (!ppv) return E_INVALIDARG;
        *ppv = nullptr;
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_ITfEditSession)) {
            *ppv = (ITfEditSession*)this;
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
    STDMETHODIMP DoEditSession(TfEditCookie ec) override {
        return service_->ApplyNow(context_, ec, insts_, marked_, hasMarked_);
    }

private:
    long ref_ = 1;
    TextService* service_;
    ITfContext* context_;
    std::vector<TextService::InstructionForApply> insts_;
    std::wstring marked_;
    bool hasMarked_;
};

} /* namespace */

/* ------------------------------------------------------------------ */

TextService::TextService() {
    InterlockedIncrement(&g_objectCount);
}

TextService::~TextService() {
    InterlockedDecrement(&g_objectCount);
}

STDMETHODIMP TextService::QueryInterface(REFIID riid, void** ppv) {
    if (!ppv) return E_INVALIDARG;
    *ppv = nullptr;
    if (IsEqualIID(riid, IID_IUnknown) ||
        IsEqualIID(riid, IID_ITfTextInputProcessor)) {
        *ppv = (ITfTextInputProcessor*)this;
    } else if (IsEqualIID(riid, IID_ITfKeyEventSink)) {
        *ppv = (ITfKeyEventSink*)this;
    } else if (IsEqualIID(riid, IID_ITfThreadMgrEventSink)) {
        *ppv = (ITfThreadMgrEventSink*)this;
    } else if (IsEqualIID(riid, IID_ITfCompositionSink)) {
        *ppv = (ITfCompositionSink*)this;
    }
    if (*ppv) {
        AddRef();
        return S_OK;
    }
    return E_NOINTERFACE;
}

STDMETHODIMP_(ULONG) TextService::AddRef() {
    return (ULONG)InterlockedIncrement(&refCount_);
}

STDMETHODIMP_(ULONG) TextService::Release() {
    long r = InterlockedDecrement(&refCount_);
    if (r == 0) delete this;
    return (ULONG)r;
}

/* ---- 有効化／無効化 ---- */

STDMETHODIMP TextService::Activate(ITfThreadMgr* pThreadMgr, TfClientId tfClientId) {
    threadMgr_ = pThreadMgr;
    threadMgr_->AddRef();
    clientId_ = tfClientId;
    CreateEngine();
    HRESULT hr = InitKeyEventSink();
    if (FAILED(hr)) return hr;
    InitThreadMgrEventSink();
    if (engine_) utakaze_activate(engine_);
    return S_OK;
}

STDMETHODIMP TextService::Deactivate() {
    if (engine_) {
        /* 後片付けの指示は、文脈が特定できないため挿入系だけは
           捨てる（macOS 側でも deactivate の指示は純風では空、
           儘風でも面の後片付けが主） */
        utakaze_instruction_t insts[16];
        utakaze_deactivate(engine_, insts, 16);
    }
    if (composition_) {
        composition_->Release();
        composition_ = nullptr;
    }
    UninitSinks();
    DestroyEngine();
    if (threadMgr_) {
        threadMgr_->Release();
        threadMgr_ = nullptr;
    }
    clientId_ = TF_CLIENTID_NULL;
    return S_OK;
}

void TextService::CreateEngine() {
    if (!hostReady_) {
        host_ = MakeUtakazeHost(g_hModule);
        hostReady_ = true;
    }
    /* 確定モデルの選択は設定 determinationModel（"mamakaze" の時だけ
       儘風モデル。それ以外は純風。macOS 側の作法と同じ） */
    char modelBuf[32] = {};
    int model = UTAKAZE_MODEL_JUNPU;
    if (host_.settings_get_string &&
        host_.settings_get_string(host_.context, "determinationModel",
                                  modelBuf, sizeof(modelBuf)) >= 0 &&
        strcmp(modelBuf, "mamakaze") == 0) {
        model = UTAKAZE_MODEL_MAMAKAZE;
    }
    utakaze_create_params_t params = {};
    params.struct_size = (uint32_t)sizeof(params);
    params.model = model;
    params.host = &host_;
    engine_ = utakaze_engine_create(&params);
}

void TextService::DestroyEngine() {
    if (engine_) {
        utakaze_engine_destroy(engine_);
        engine_ = nullptr;
    }
}

/* ---- シンクの登録 ---- */

HRESULT TextService::InitKeyEventSink() {
    ITfKeystrokeMgr* pKeystrokeMgr = nullptr;
    HRESULT hr = threadMgr_->QueryInterface(IID_ITfKeystrokeMgr,
                                            (void**)&pKeystrokeMgr);
    if (FAILED(hr)) return hr;
    hr = pKeystrokeMgr->AdviseKeyEventSink(clientId_, (ITfKeyEventSink*)this,
                                           TRUE);
    pKeystrokeMgr->Release();
    return hr;
}

HRESULT TextService::InitThreadMgrEventSink() {
    ITfSource* pSource = nullptr;
    HRESULT hr = threadMgr_->QueryInterface(IID_ITfSource, (void**)&pSource);
    if (FAILED(hr)) return hr;
    hr = pSource->AdviseSink(IID_ITfThreadMgrEventSink,
                             (ITfThreadMgrEventSink*)this,
                             &threadMgrSinkCookie_);
    pSource->Release();
    return hr;
}

void TextService::UninitSinks() {
    if (threadMgr_) {
        ITfKeystrokeMgr* pKeystrokeMgr = nullptr;
        if (SUCCEEDED(threadMgr_->QueryInterface(IID_ITfKeystrokeMgr,
                                                 (void**)&pKeystrokeMgr))) {
            pKeystrokeMgr->UnadviseKeyEventSink(clientId_);
            pKeystrokeMgr->Release();
        }
        if (threadMgrSinkCookie_ != TF_INVALID_COOKIE) {
            ITfSource* pSource = nullptr;
            if (SUCCEEDED(threadMgr_->QueryInterface(IID_ITfSource,
                                                     (void**)&pSource))) {
                pSource->UnadviseSink(threadMgrSinkCookie_);
                pSource->Release();
            }
            threadMgrSinkCookie_ = TF_INVALID_COOKIE;
        }
    }
}

/* ---- キーイベント ---- */

STDMETHODIMP TextService::OnSetFocus(BOOL fForeground) {
    (void)fForeground;
    return S_OK;
}

STDMETHODIMP TextService::OnTestKeyDown(ITfContext* pContext, WPARAM wParam,
                                        LPARAM lParam, BOOL* pfEaten) {
    /* 判定だけの呼び出しではエンジンの状態を変えられないため、
       「入力中」または「入力を始めうるキー」の範囲で先に食べる
       近似にする。実際の消費は OnKeyDown の結果が正で、食い違いが
       出うる範囲は ime/README.md スタック36 の残る論点に残す */
    if (!engine_) {
        *pfEaten = FALSE;
        return S_OK;
    }
    MappedKey key = MapWindowsKey(wParam, lParam);
    bool printable = !key.character.empty();
    bool special = key.positionCode == "NonConvert" ||
                   key.positionCode == "KanaMode" ||
                   key.positionCode == "Space" ||
                   key.positionCode == "Enter" ||
                   key.positionCode == "Backspace" ||
                   key.positionCode == "Escape";
    *pfEaten = (!utakaze_is_idle(engine_) || printable || special) ? TRUE : FALSE;
    return S_OK;
}

STDMETHODIMP TextService::OnTestKeyUp(ITfContext* pContext, WPARAM wParam,
                                      LPARAM lParam, BOOL* pfEaten) {
    (void)pContext; (void)wParam; (void)lParam;
    *pfEaten = FALSE;
    return S_OK;
}

STDMETHODIMP TextService::OnKeyDown(ITfContext* pContext, WPARAM wParam,
                                    LPARAM lParam, BOOL* pfEaten) {
    bool consumed = false;
    HRESULT hr = HandleKey(pContext, wParam, lParam, &consumed);
    if (FAILED(hr)) {
        *pfEaten = FALSE;
        return hr;
    }
    *pfEaten = consumed ? TRUE : FALSE;
    return S_OK;
}

STDMETHODIMP TextService::OnKeyUp(ITfContext* pContext, WPARAM wParam,
                                  LPARAM lParam, BOOL* pfEaten) {
    (void)pContext; (void)wParam; (void)lParam;
    *pfEaten = FALSE;
    return S_OK;
}

STDMETHODIMP TextService::OnPreservedKey(ITfContext* pContext, REFGUID rguid,
                                         BOOL* pfEaten) {
    (void)pContext; (void)rguid;
    *pfEaten = FALSE;
    return S_FALSE;
}

HRESULT TextService::HandleKey(ITfContext* pContext, WPARAM wParam,
                               LPARAM lParam, bool* consumed) {
    *consumed = false;
    if (!engine_) return S_OK;

    /* 入力先が切り替わったら、エンジンを畳んでから作り直す
       （状態は入力先ごとに持たない。macOS のコントローラが
       入力先ごとに分かれている作法への近似） */
    if (lastContext_ != pContext) {
        utakaze_instruction_t insts[16];
        utakaze_deactivate(engine_, insts, 16);
        if (composition_) {
            composition_->Release();
            composition_ = nullptr;
        }
        lastMarked_.clear();
        lastContext_ = pContext;
        utakaze_activate(engine_);
    }

    MappedKey key = MapWindowsKey(wParam, lParam);
    utakaze_key_t ck = {};
    ck.character = key.character.c_str();
    ck.raw_chars = key.rawChars.c_str();
    ck.raw_ignoring_modifiers = key.rawIgnoringModifiers.c_str();
    ck.position_code = key.positionCode.c_str();
    ck.shift = key.shift;
    ck.control = key.control;

    utakaze_instruction_t cinsts[32];
    bool c = false;
    int32_t total = utakaze_key_down(engine_, &ck, cinsts, 32, &c);
    *consumed = c;

    std::vector<InstructionForApply> insts;
    int32_t n = total < 32 ? total : 32;
    bool beep = false;
    std::vector<std::string> postKeys;
    for (int32_t i = 0; i < n; i++) {
        if (cinsts[i].type == UTAKAZE_INST_BEEP) {
            beep = true;
        } else if (cinsts[i].type == UTAKAZE_INST_POST_KEY) {
            if (cinsts[i].position_code) postKeys.push_back(cinsts[i].position_code);
        } else if (cinsts[i].type == UTAKAZE_INST_INSERT_TEXT) {
            InstructionForApply a;
            a.text = Utf8ToWide(cinsts[i].text);
            insts.push_back(a);
        }
    }

    const char* marked = utakaze_marked_text(engine_);
    std::wstring markedW = Utf8ToWide(marked);
    bool hasMarked = marked != nullptr;

    if (!insts.empty() || markedW != lastMarked_ || (hasMarked != !lastMarked_.empty())) {
        EditSession* session = new EditSession(this, pContext, insts,
                                               markedW, hasMarked);
        HRESULT hrSession = S_OK;
        HRESULT hr = pContext->RequestEditSession(clientId_, session,
                                                  TF_ES_SYNC | TF_ES_READWRITE,
                                                  &hrSession);
        session->Release();
        if (FAILED(hr) || FAILED(hrSession)) {
            /* 編集セッションが取れなければキーは素通しにする
               （入力を落とさない側に倒す） */
            *consumed = false;
        }
    }

    /* postKeyEvent は編集セッションの外で SendInput する
       （セッション中に送ると自分宛てに戻ってくるため） */
    for (const std::string& code : postKeys) {
        WORD vk = VkFromPositionCode(code);
        if (vk == 0) continue;  /* 送れない位置は落とす（残る論点） */
        INPUT inputs[2] = {};
        inputs[0].type = INPUT_KEYBOARD;
        inputs[0].ki.wVk = vk;
        inputs[1].type = INPUT_KEYBOARD;
        inputs[1].ki.wVk = vk;
        inputs[1].ki.dwFlags = KEYEVENTF_KEYUP;
        SendInput(2, inputs, sizeof(INPUT));
    }
    if (beep) MessageBeep(MB_OK);
    return S_OK;
}

/* ---- 指示の適用 ---- */

HRESULT TextService::ApplyNow(ITfContext* pContext, TfEditCookie ec,
                              const std::vector<InstructionForApply>& insts,
                              const std::wstring& marked, bool hasMarked) {
    bool inserted = false;
    for (const InstructionForApply& a : insts) {
        if (composition_) {
            /* 未確定の範囲へ入れ替えて畳む（macOS の insertText が
               marked range を置き換える作法の写し） */
            ITfRange* range = nullptr;
            if (SUCCEEDED(composition_->GetRange(&range)) && range) {
                range->SetText(ec, 0, a.text.data(), (LONG)a.text.size());
                range->Release();
            }
            EndComposition(pContext, ec);
        } else {
            ITfInsertAtSelection* pInsert = nullptr;
            if (SUCCEEDED(pContext->QueryInterface(IID_ITfInsertAtSelection,
                                                   (void**)&pInsert)) && pInsert) {
                ITfRange* insertedRange = nullptr;
                pInsert->InsertTextAtSelection(ec, TF_IAS_QUERYONLY,
                                               a.text.data(), (LONG)a.text.size(),
                                               &insertedRange);
                if (insertedRange) insertedRange->Release();
                pInsert->Release();
            }
        }
        inserted = true;
    }

    if (hasMarked) {
        /* 未確定の同期：コンポジションへ入れる */
        SetCompositionText(pContext, ec, marked);
        lastMarked_ = marked;
    } else {
        if (composition_ && !inserted) {
            /* 挿入も無く未確定も消えた場合は、表示していた文字列を
               そのまま確定として畳む（Escape の取り消し等との
               食い違いは残る論点） */
            EndComposition(pContext, ec);
        }
        lastMarked_.clear();
    }
    return S_OK;
}

HRESULT TextService::SetCompositionText(ITfContext* pContext, TfEditCookie ec,
                                        const std::wstring& text) {
    if (!composition_) {
        /* 選択範囲からコンポジションを始める */
        TF_SELECTION selection = {};
        ULONG fetched = 0;
        if (FAILED(pContext->GetSelection(ec, TF_DEFAULT_SELECTION, 1,
                                          &selection, &fetched)) ||
            fetched == 0) {
            return E_FAIL;
        }
        ITfContextComposition* pCtxComp = nullptr;
        HRESULT hr = pContext->QueryInterface(IID_ITfContextComposition,
                                              (void**)&pCtxComp);
        if (SUCCEEDED(hr) && pCtxComp) {
            hr = pCtxComp->StartComposition(ec, selection.range,
                                            (ITfCompositionSink*)this,
                                            &composition_);
            pCtxComp->Release();
        }
        if (selection.range) selection.range->Release();
        if (FAILED(hr) || !composition_) return E_FAIL;
    }
    ITfRange* range = nullptr;
    if (SUCCEEDED(composition_->GetRange(&range)) && range) {
        range->SetText(ec, 0, text.data(), (LONG)text.size());
        /* キャレットは未確定の末尾へ（macOS の作法と同じ） */
        range->Collapse(ec, TF_ANCHOR_END);
        range->Release();
    }
    return S_OK;
}

HRESULT TextService::EndComposition(ITfContext* pContext, TfEditCookie ec) {
    (void)pContext;
    if (composition_) {
        composition_->EndComposition(ec);
        composition_->Release();
        composition_ = nullptr;
    }
    return S_OK;
}

/* ---- スレッドマネージャのイベント ---- */

STDMETHODIMP TextService::OnInitDocumentMgr(ITfDocumentMgr* pDocMgr) {
    (void)pDocMgr;
    return S_OK;
}

STDMETHODIMP TextService::OnUninitDocumentMgr(ITfDocumentMgr* pDocMgr) {
    (void)pDocMgr;
    return S_OK;
}

STDMETHODIMP TextService::OnSetFocus(ITfDocumentMgr* pDocMgrFocus,
                                     ITfDocumentMgr* pDocMgrPrevFocus) {
    (void)pDocMgrFocus; (void)pDocMgrPrevFocus;
    return S_OK;
}

STDMETHODIMP TextService::OnPushContext(ITfContext* pContext) {
    (void)pContext;
    return S_OK;
}

STDMETHODIMP TextService::OnPopContext(ITfContext* pContext) {
    (void)pContext;
    if (lastContext_ == pContext) lastContext_ = nullptr;
    return S_OK;
}

/* ---- コンポジションの終了通知 ---- */

STDMETHODIMP TextService::OnCompositionTerminated(TfEditCookie ecWrite,
                                                  ITfComposition* pComposition) {
    (void)ecWrite;
    if (composition_ == pComposition) {
        composition_->Release();
        composition_ = nullptr;
        lastMarked_.clear();
        /* アプリ側から畳まれた場合、エンジン側の未確定との
           ずれの吸収は残る論点（次のキーで marked を読み直す
           ため、表示は次の入力で追いつく） */
    }
    return S_OK;
}
