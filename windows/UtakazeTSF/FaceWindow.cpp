/* FaceWindow.cpp — 面（仮想鍵盤）の表示窓の実装
 *
 * 描画は GDI。セルの色は macOS の FaceWindow のパレット（ライト側）
 * を下敷きに、土台の色はシステム色へ寄せた。セルの中身は
 * 「左上に小さくキー文字、中央にセルの字」で、長い文字列は
 * 収まるようフォントを縮小する（macOS の作法と同じ）。
 * 段組みは、段の5つ目のセルの後に左右の手の間の空きを空け、
 * 配置設定が「ずらし」の時は段差を付ける（macOS の作法の写し）。
 */
#include "FaceWindow.h"
#include <windowsx.h>
#include <algorithm>
#include <cmath>

namespace {

const wchar_t* kClassName = L"UtakazeFaceWindow";

std::wstring Utf8ToWideLocal(const std::string& s) {
    if (s.empty()) return L"";
    int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(),
                                nullptr, 0);
    if (n <= 0) return L"";
    std::wstring w((size_t)n, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), w.data(), n);
    return w;
}

struct Palette {
    bool hasFill;
    COLORREF fill;
    COLORREF border;
    int borderWidth;
    bool dashed;
    COLORREF text;
    COLORREF subText;
};

Palette PaletteFor(int style) {
    COLORREF mainText = GetSysColor(COLOR_WINDOWTEXT);
    COLORREF subText = GetSysColor(COLOR_GRAYTEXT);
    COLORREF frame = RGB(0xD6, 0xCB, 0xB6);
    Palette p{};
    p.hasFill = true;
    p.fill = GetSysColor(COLOR_WINDOW);
    p.border = GetSysColor(COLOR_3DSHADOW);
    p.borderWidth = 1;
    p.dashed = false;
    p.text = mainText;
    p.subText = subText;
    switch (style) {
    case 2:  /* vowel（母音） */
        p.fill = RGB(0xFE, 0xF3, 0xC7);
        p.border = RGB(0xF5, 0x9E, 0x0B);
        break;
    case 3:  /* shift（濃い地に白ヌキ） */
        p.fill = RGB(0x21, 0x1E, 0x1A);
        p.border = p.fill;
        p.text = RGB(0xFF, 0xF7, 0xED);
        p.subText = RGB(0xD8, 0xCF, 0xC0);
        break;
    case 4:  /* yoon（拗音） */
        p.fill = RGB(0xCC, 0xFB, 0xF1);
        p.border = RGB(0x11, 0x5E, 0x59);
        p.borderWidth = 2;
        break;
    case 5:  /* independent */
        p.fill = RGB(0xEC, 0xFC, 0xCB);
        p.border = frame;
        break;
    case 6:  /* seion（清音） */
        p.fill = RGB(0xFF, 0xFD, 0xF7);
        p.border = frame;
        break;
    case 7:  /* dakuon（濁音。一段目立たなく） */
        p.fill = RGB(0xF6, 0xEF, 0xE0);
        p.border = frame;
        p.text = RGB(0x45, 0x3F, 0x35);
        break;
    case 8:  /* paon（ぱ行。さらに一段目立たなく） */
        p.fill = RGB(0xEE, 0xE6, 0xD2);
        p.border = RGB(0xCF, 0xC4, 0xAB);
        p.text = RGB(0x6B, 0x64, 0x59);
        break;
    case 9:  /* extKey（拡張キー。破線の枠だけ） */
        p.hasFill = false;
        p.border = frame;
        p.dashed = true;
        p.text = subText;
        break;
    default: /* 0=なし、1=plain */
        break;
    }
    return p;
}

} /* namespace */

FaceWindow::FaceWindow() = default;

FaceWindow::~FaceWindow() {
    if (hwnd_) DestroyWindow(hwnd_);
}

int FaceWindow::Scale(double pt) const {
    return (int)std::lround(pt * (double)dpi_ / 72.0);
}

bool FaceWindow::EnsureWindow() {
    if (hwnd_) return true;
    static bool classRegistered = false;
    if (!classRegistered) {
        WNDCLASSEXW wc = {};
        wc.cbSize = sizeof(wc);
        wc.style = CS_HREDRAW | CS_VREDRAW;
        wc.lpfnWndProc = FaceWindow::WndProc;
        wc.hInstance = GetModuleHandleW(nullptr);
        wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
        wc.lpszClassName = kClassName;
        if (!RegisterClassExW(&wc) &&
            GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
            return false;
        }
        classRegistered = true;
    }
    hwnd_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
        kClassName, L"詩風", WS_POPUP,
        0, 0, 100, 100, nullptr, nullptr, GetModuleHandleW(nullptr), this);
    if (hwnd_) {
        dpi_ = GetDpiForWindow(hwnd_);
        if (dpi_ == 0) dpi_ = 96;
    }
    return hwnd_ != nullptr;
}

LRESULT CALLBACK FaceWindow::WndProc(HWND hwnd, UINT msg, WPARAM wParam,
                                     LPARAM lParam) {
    FaceWindow* self = nullptr;
    if (msg == WM_NCCREATE) {
        auto* cs = reinterpret_cast<CREATESTRUCTW*>(lParam);
        self = static_cast<FaceWindow*>(cs->lpCreateParams);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)self);
        self->hwnd_ = hwnd;
    } else {
        self = reinterpret_cast<FaceWindow*>(
            GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    }
    if (self) return self->HandleMessage(msg, wParam, lParam);
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT FaceWindow::HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC hdc = BeginPaint(hwnd_, &ps);
        /* ちらつき防止にメモリ DC で組んでから転送する */
        RECT client;
        GetClientRect(hwnd_, &client);
        HDC mem = CreateCompatibleDC(hdc);
        HBITMAP bmp = CreateCompatibleBitmap(hdc, client.right, client.bottom);
        HGDIOBJ old = SelectObject(mem, bmp);
        Paint(mem);
        BitBlt(hdc, 0, 0, client.right, client.bottom, mem, 0, 0, SRCCOPY);
        SelectObject(mem, old);
        DeleteObject(bmp);
        DeleteDC(mem);
        EndPaint(hwnd_, &ps);
        return 0;
    }
    case WM_ERASEBKGND:
        return 1;
    case WM_LBUTTONDOWN: {
        POINT pt = {(LONG)GET_X_LPARAM(lParam), (LONG)GET_Y_LPARAM(lParam)};
        if (hasCloseRect_ && PtInRect(&closeRect_, pt)) {
            if (delegate_) delegate_->OnFaceCloseClicked();
            return 0;
        }
        for (const CellHit& hit : hits_) {
            if (PtInRect(&hit.rect, pt)) {
                if (delegate_) delegate_->OnFaceCellClicked(hit.keyUtf8);
                return 0;
            }
        }
        return 0;
    }
    case WM_NCHITTEST:
        /* フォーカスを奪わず、ドラッグで動かす対象にもしない */
        return HTCLIENT;
    case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
    default:
        return DefWindowProcW(hwnd_, msg, wParam, lParam);
    }
}

void FaceWindow::Show(const FaceData& data, const RECT& caretRect,
                      bool staggered) {
    if (!EnsureWindow()) return;
    data_ = data;
    staggered_ = staggered;
    dpi_ = GetDpiForWindow(hwnd_);
    if (dpi_ == 0) dpi_ = 96;
    HDC hdc = GetDC(hwnd_);
    ComputeLayout(hdc);
    ReleaseDC(hwnd_, hdc);
    SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, windowSize_.cx, windowSize_.cy,
                 SWP_NOMOVE | SWP_NOACTIVATE);
    Position(caretRect);
    ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
    InvalidateRect(hwnd_, nullptr, FALSE);
}

void FaceWindow::Hide() {
    if (hwnd_) ShowWindow(hwnd_, SW_HIDE);
}

void FaceWindow::Position(const RECT& caretRect) {
    RECT work = {};
    HMONITOR monitor = MonitorFromRect(&caretRect, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi = {};
    mi.cbSize = sizeof(mi);
    if (monitor && GetMonitorInfoW(monitor, &mi)) {
        work = mi.rcWork;
    } else {
        SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
    }
    LONG caretHeight = caretRect.bottom - caretRect.top;
    LONG gap = Scale(8) + std::max<LONG>(0, Scale(20) - caretHeight);
    LONG x = caretRect.left;
    LONG y = caretRect.bottom + gap;
    if (y + windowSize_.cy > work.bottom) {
        y = caretRect.top - Scale(8) - windowSize_.cy;  /* 下に収まらなければ上 */
    }
    LONG margin = 4;
    x = std::min(std::max(x, work.left + margin),
                 std::max(work.left + margin, work.right - windowSize_.cx - margin));
    y = std::min(y, work.bottom - windowSize_.cy - margin);
    y = std::max(y, work.top + margin);
    SetWindowPos(hwnd_, HWND_TOPMOST, x, y, 0, 0,
                 SWP_NOSIZE | SWP_NOACTIVATE);
}

void FaceWindow::ComputeLayout(HDC hdc) {
    hits_.clear();
    hasCloseRect_ = false;

    double cellPt = data_.cellSizePt > 0 ? data_.cellSizePt : 37.0;
    double cellWPt = data_.cellWidthPt > 0 ? data_.cellWidthPt : cellPt;
    int cellW = Scale(cellWPt);
    int cellH = Scale(cellPt);
    int gap = Scale(4);
    int pad = Scale(10);
    int midGap = Scale(16);

    /* 見出し行の高さはメッセージフォントから */
    NONCLIENTMETRICSW ncm = {};
    ncm.cbSize = sizeof(ncm);
    SystemParametersInfoW(SPI_GETNONCLIENTMETRICS, sizeof(ncm), &ncm, 0);
    HFONT headerFont = CreateFontIndirectW(&ncm.lfMessageFont);
    HGDIOBJ oldFont = SelectObject(hdc, headerFont);
    TEXTMETRICW tm = {};
    GetTextMetricsW(hdc, &tm);
    int headerH = tm.tmHeight + Scale(6);
    SelectObject(hdc, oldFont);
    DeleteObject(headerFont);

    /* 段差（macOS の段差表の写し。キーの総数で表を選ぶ） */
    static const double kOffsets30[] = {0, 10, 31, 0};
    static const double kOffsets40[] = {0, 0, 10, 31};
    const double* offsets = data_.totalKeys > 30 ? kOffsets40 : kOffsets30;

    int y = pad + headerH + Scale(4);
    int maxRight = 0;
    for (size_t r = 0; r < data_.rows.size(); r++) {
        int x = pad;
        if (staggered_ && r < 4) x += Scale(offsets[r]);
        const FaceRowData& row = data_.rows[r];
        for (size_t c = 0; c < row.cells.size(); c++) {
            if (c == 5) x += midGap;  /* 左右の手の間の空き */
            CellHit hit;
            hit.rect = {x, y, x + cellW, y + cellH};
            hit.keyUtf8 = row.cells[c].keyUtf8;
            hits_.push_back(hit);
            x += cellW + gap;
        }
        maxRight = std::max(maxRight, x - gap);
        y += cellH + gap;
    }
    int contentBottom = data_.rows.empty() ? y : y - gap;
    windowSize_.cx = maxRight + pad;
    windowSize_.cy = contentBottom + pad;

    if (data_.showsCloseButton) {
        int closeW = Scale(24);
        closeRect_ = {windowSize_.cx - pad - closeW, pad,
                      windowSize_.cx - pad, pad + headerH};
        hasCloseRect_ = true;
    }
}

void FaceWindow::Paint(HDC hdc) {
    RECT client = {0, 0, windowSize_.cx, windowSize_.cy};
    HBRUSH bg = GetSysColorBrush(COLOR_WINDOW);
    FillRect(hdc, &client, bg);
    HPEN framePen = CreatePen(PS_SOLID, 1, GetSysColor(COLOR_3DSHADOW));
    HGDIOBJ oldPen = SelectObject(hdc, framePen);
    HGDIOBJ oldBrush = SelectObject(hdc, GetStockObject(NULL_BRUSH));
    Rectangle(hdc, 0, 0, windowSize_.cx, windowSize_.cy);
    SelectObject(hdc, oldBrush);
    SelectObject(hdc, oldPen);
    DeleteObject(framePen);

    double cellPt = data_.cellSizePt > 0 ? data_.cellSizePt : 37.0;
    double cellWPt = data_.cellWidthPt > 0 ? data_.cellWidthPt : cellPt;
    int cellW = Scale(cellWPt);
    int cellH = Scale(cellPt);
    int pad = Scale(10);

    NONCLIENTMETRICSW ncm = {};
    ncm.cbSize = sizeof(ncm);
    SystemParametersInfoW(SPI_GETNONCLIENTMETRICS, sizeof(ncm), &ncm, 0);

    /* 見出し：タイトル＋面番号。右端に閉じるボタン（特殊鍵盤の時） */
    {
        HFONT font = CreateFontIndirectW(&ncm.lfMessageFont);
        HGDIOBJ old = SelectObject(hdc, font);
        SetTextColor(hdc, GetSysColor(COLOR_GRAYTEXT));
        SetBkMode(hdc, TRANSPARENT);
        std::wstring header = data_.title;
        header += L"　";
        header += std::to_wstring(data_.faceIndex + 1);
        header += L"面／";
        header += std::to_wstring(data_.totalFaces);
        header += L"面";
        RECT rc = {pad, pad, windowSize_.cx - pad, pad + Scale(24)};
        if (hasCloseRect_) rc.right = closeRect_.left - Scale(4);
        DrawTextW(hdc, header.c_str(), -1, &rc,
                  DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
        SelectObject(hdc, old);
        DeleteObject(font);
    }
    if (hasCloseRect_) {
        HBRUSH brush = GetSysColorBrush(COLOR_BTNFACE);
        FillRect(hdc, &closeRect_, brush);
        HPEN pen = CreatePen(PS_SOLID, 1, GetSysColor(COLOR_3DSHADOW));
        HGDIOBJ op = SelectObject(hdc, pen);
        HGDIOBJ ob = SelectObject(hdc, GetStockObject(NULL_BRUSH));
        Rectangle(hdc, closeRect_.left, closeRect_.top, closeRect_.right,
                  closeRect_.bottom);
        SelectObject(hdc, ob);
        SelectObject(hdc, op);
        DeleteObject(pen);
        HFONT font = CreateFontIndirectW(&ncm.lfMessageFont);
        HGDIOBJ old = SelectObject(hdc, font);
        SetTextColor(hdc, GetSysColor(COLOR_WINDOWTEXT));
        SetBkMode(hdc, TRANSPARENT);
        RECT rc = closeRect_;
        DrawTextW(hdc, L"✕", -1, &rc,
                  DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        SelectObject(hdc, old);
        DeleteObject(font);
    }

    /* セル */
    size_t hitIndex = 0;
    for (const FaceRowData& row : data_.rows) {
        for (const FaceCellData& cell : row.cells) {
            if (hitIndex >= hits_.size()) break;
            const RECT& rc = hits_[hitIndex++].rect;
            Palette pal = PaletteFor(cell.style);
            /* 中指ホームの D／K は枠を太く（macOS の作法。色分類が
               無いセルだけ） */
            int borderWidth = pal.borderWidth;
            if (cell.style == 0 &&
                (cell.keyUtf8 == "d" || cell.keyUtf8 == "k")) {
                borderWidth = 3;
            }
            if (pal.hasFill) {
                HBRUSH brush = CreateSolidBrush(pal.fill);
                FillRect(hdc, &rc, brush);
                DeleteObject(brush);
            }
            HPEN pen = CreatePen(pal.dashed ? PS_DASH : PS_SOLID,
                                 borderWidth, pal.border);
            HGDIOBJ op = SelectObject(hdc, pen);
            HGDIOBJ ob = SelectObject(hdc, GetStockObject(NULL_BRUSH));
            RoundRect(hdc, rc.left, rc.top, rc.right, rc.bottom,
                      Scale(6), Scale(6));
            SelectObject(hdc, ob);
            SelectObject(hdc, op);
            DeleteObject(pen);

            /* キー文字（左上に小さく） */
            {
                LOGFONTW lf = ncm.lfMessageFont;
                lf.lfHeight = -std::max(8, (int)Scale(9));
                HFONT font = CreateFontIndirectW(&lf);
                HGDIOBJ old = SelectObject(hdc, font);
                SetTextColor(hdc, pal.subText);
                SetBkMode(hdc, TRANSPARENT);
                std::wstring keyLabel = Utf8ToWideLocal(cell.keyUtf8);
                for (wchar_t& ch : keyLabel) ch = towupper(ch);
                RECT krc = {rc.left + Scale(4), rc.top + Scale(2),
                            rc.right - Scale(2), rc.top + Scale(14)};
                DrawTextW(hdc, keyLabel.c_str(), -1, &krc,
                          DT_LEFT | DT_TOP | DT_SINGLELINE);
                SelectObject(hdc, old);
                DeleteObject(font);
            }
            /* セルの字（中央。収まらなければ縮小、下限は macOS と同じ7pt） */
            if (!cell.text.empty()) {
                int fontPt = 16;
                HFONT font = nullptr;
                for (;;) {
                    LOGFONTW lf = ncm.lfMessageFont;
                    lf.lfHeight = -Scale(fontPt);
                    if (font) DeleteObject(font);
                    font = CreateFontIndirectW(&lf);
                    HGDIOBJ old = SelectObject(hdc, font);
                    SIZE sz = {};
                    GetTextExtentPoint32W(hdc, cell.text.c_str(),
                                          (int)cell.text.size(), &sz);
                    SelectObject(hdc, old);
                    if (sz.cx <= cellW - Scale(4) || fontPt <= 7) break;
                    fontPt = std::max(7, (int)(fontPt * (cellW - Scale(4)) /
                                               (double)sz.cx));
                    if (fontPt == 16) fontPt = 15;  /* 進まない場合の保険 */
                }
                HGDIOBJ old = SelectObject(hdc, font);
                SetTextColor(hdc, pal.text);
                SetBkMode(hdc, TRANSPARENT);
                RECT trc = rc;
                trc.top += Scale(4);
                DrawTextW(hdc, cell.text.c_str(), -1, &trc,
                          DT_CENTER | DT_VCENTER | DT_SINGLELINE);
                SelectObject(hdc, old);
                DeleteObject(font);
            }
        }
    }
}
