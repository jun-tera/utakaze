/* FaceWindow.h — 面（仮想鍵盤）の表示窓
 *
 * macOS の FaceWindow に相当する、殻側の浮動ウィンドウ。表示内容は
 * C の口（utakaze_get_face 等）から TextService が読み取って
 * FaceData に詰めて渡す。表示の振り分け（panelGate）は口の橋側で
 * 適用済みなので、ここは「present な面があれば出す」だけを見る。
 *
 * 見た目は Windows の候補窓の流儀に寄せる：システム色の地に、
 * セルの色分類（調パネルの色分け）は macOS と同じ色合いで塗る。
 * フォーカスは奪わない（WS_EX_NOACTIVATE）ので、マウスクリックは
 * そのままセル選択として Delegate へ届く。
 */
#pragma once

#include <windows.h>
#include <string>
#include <vector>

struct FaceCellData {
    std::wstring text;     /* セルの表示文字列 */
    std::string keyUtf8;   /* そのセルを選ぶキー（keyOrder の1文字分） */
    int style = 0;         /* 色分類（utakaze_face_cell_style の 0〜9） */
};

struct FaceRowData {
    std::vector<FaceCellData> cells;
};

struct FaceData {
    bool present = false;
    int which = 0;               /* 0=faceRequest、1=panelRequest */
    std::wstring title;          /* 見出し（読み） */
    int faceIndex = 0;
    int totalFaces = 0;
    bool showsCloseButton = false;
    double cellSizePt = 0;       /* 0 は標準（37pt） */
    double cellWidthPt = 0;      /* 0 は一辺と同じ */
    std::vector<FaceRowData> rows;
    int totalKeys = 0;           /* 全セル数（段差表の選択に使う） */
};

class FaceWindow {
public:
    struct Delegate {
        virtual ~Delegate() = default;
        /* セルがクリックされた。そのセルを選ぶキー（UTF-8） */
        virtual void OnFaceCellClicked(const std::string& keyUtf8) = 0;
        /* 「閉じる」ボタンがクリックされた */
        virtual void OnFaceCloseClicked() = 0;
    };

    FaceWindow();
    ~FaceWindow();

    void SetDelegate(Delegate* delegate) { delegate_ = delegate; }

    /* 面を表示／差し替える。caretRect はキャレットの画面矩形
       （位置決めのアンカー）。staggered は段差つき配置かどうか */
    void Show(const FaceData& data, const RECT& caretRect, bool staggered);
    void Hide();
    bool IsVisible() const {
        return hwnd_ != nullptr && ::IsWindowVisible(hwnd_);
    }

private:
    static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam,
                                    LPARAM lParam);
    LRESULT HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam);

    bool EnsureWindow();
    void ComputeLayout(HDC hdc);
    void Paint(HDC hdc);
    void Position(const RECT& caretRect);
    int Scale(double pt) const;  /* pt→px（この窓の DPI で） */

    Delegate* delegate_ = nullptr;
    HWND hwnd_ = nullptr;
    FaceData data_;
    bool staggered_ = true;
    UINT dpi_ = 96;

    /* レイアウト結果（Paint と当たり判定で共有） */
    SIZE windowSize_{};
    struct CellHit {
        RECT rect;
        std::string keyUtf8;
    };
    std::vector<CellHit> hits_;
    RECT closeRect_{};
    bool hasCloseRect_ = false;
};
