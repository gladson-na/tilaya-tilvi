#include "hotkey.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace tilda {
namespace {

using flutter::EncodableValue;

// A shortcut is some keys held together. Dictation (hold) sends "down" and "up";
// a meeting shortcut (tap) sends only "down", once per press.
struct Combo {
  std::vector<int> keys;
  std::vector<bool> down;
  bool hold = false;
  bool swallow = false;  // the keys never reach other programs (so Windows' own Win+Shift+S stays quiet)
};

std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_channel;
HHOOK g_hook = nullptr;
std::map<int, Combo> g_combos;
int g_winner = 0;  // id of the shortcut held right now, 0 for none

// Left and right versions of a modifier count as the same key.
bool Matches(int target, DWORD vk) {
  switch (target) {
    case VK_CONTROL: return vk == VK_LCONTROL || vk == VK_RCONTROL || vk == VK_CONTROL;
    case VK_SHIFT:   return vk == VK_LSHIFT || vk == VK_RSHIFT || vk == VK_SHIFT;
    case VK_MENU:    return vk == VK_LMENU || vk == VK_RMENU || vk == VK_MENU;
    case VK_LWIN:    return vk == VK_LWIN || vk == VK_RWIN;
    default:         return static_cast<int>(vk) == target;
  }
}

// The fully held shortcut with the most keys wins, so Ctrl+Shift+Win beats Ctrl+Win.
void Evaluate() {
  int best = 0;
  size_t best_n = 0;
  for (const auto& [id, c] : g_combos) {
    if (c.keys.empty()) continue;
    bool all = true;
    for (bool d : c.down) all = all && d;
    if (all && c.keys.size() > best_n) {
      best = id;
      best_n = c.keys.size();
    }
  }
  if (best == g_winner) return;
  if (g_winner && g_combos[g_winner].hold && g_channel) {
    // Adding keys to a held shortcut (Ctrl+Win, then Shift and S) is a new shortcut, not the end of talking.
    bool bigger = best != 0;
    for (int key : g_combos[g_winner].keys) {
      bool found = false;
      if (best) for (int k : g_combos[best].keys) found = found || k == key;
      bigger = bigger && found;
    }
    g_channel->InvokeMethod(bigger ? "cancel" : "up", std::make_unique<EncodableValue>(g_winner));
  }
  g_winner = best;
  if (best && g_channel) {
    g_channel->InvokeMethod("down", std::make_unique<EncodableValue>(best));
  }
}

LRESULT CALLBACK KeyProc(int code, WPARAM wparam, LPARAM lparam) {
  if (code == HC_ACTION && !g_combos.empty()) {
    const auto* k = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lparam);
    // Ignore our own typing (injected keys), so it cannot start a loop. The automatic tests press keys this way, so they may ask for them.
    static const bool test_keys = GetEnvironmentVariableW(L"TILDA_TEST_KEYS", nullptr, 0) > 0;
    if (test_keys || !(k->flags & LLKHF_INJECTED)) {
      bool down = wparam == WM_KEYDOWN || wparam == WM_SYSKEYDOWN;
      bool up = wparam == WM_KEYUP || wparam == WM_SYSKEYUP;
      if (down || up) {
        for (auto& [id, c] : g_combos) {
          for (size_t i = 0; i < c.keys.size(); ++i) {
            if (Matches(c.keys[i], k->vkCode)) c.down[i] = down;
          }
        }
        int before = g_winner;
        Evaluate();
        if (down && g_winner && g_combos[g_winner].swallow) {
          bool mine = false;
          for (int key : g_combos[g_winner].keys) mine = mine || Matches(key, k->vkCode);
          if (mine) {
            // A harmless key press in between stops Windows opening the Start menu when Win is let go.
            if (before != g_winner) {
              INPUT in[2]{};
              in[0].type = in[1].type = INPUT_KEYBOARD;
              in[0].ki.wVk = in[1].ki.wVk = 0xE8;
              in[1].ki.dwFlags = KEYEVENTF_KEYUP;
              SendInput(2, in, sizeof(INPUT));
            }
            return 1;
          }
        }
      }
    }
  }
  return CallNextHookEx(g_hook, code, wparam, lparam);
}

void TypeText(const std::string& utf8) {
  int n = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  if (n <= 1) return;
  std::vector<wchar_t> wide(n);
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, wide.data(), n);
  std::vector<INPUT> inputs;
  for (int i = 0; i + 1 < n; ++i) {  // n includes the terminating zero
    INPUT in{};
    in.type = INPUT_KEYBOARD;
    in.ki.wScan = wide[i];
    in.ki.dwFlags = KEYEVENTF_UNICODE;
    inputs.push_back(in);
    in.ki.dwFlags = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP;
    inputs.push_back(in);
  }
  SendInput(static_cast<UINT>(inputs.size()), inputs.data(), sizeof(INPUT));
}


// ---- Screen capture: dim the screen, drag a box, hand the pixels back --------------------------------

struct Grab {
  int x = 0, y = 0, w = 0, h = 0;      // the whole desktop, in pixels
  std::vector<uint8_t> shot;           // the desktop as it was (BGRA)
  std::vector<uint8_t> dim;            // the same, darker
  std::vector<uint8_t> frame;          // what is on screen now: dark, with the chosen box bright
  RECT last{0, 0, 0, 0};               // the box drawn last time
  bool dragging = false, done = false, cancel = false;
  POINT a{}, b{};
  RECT Box() const {
    RECT r{std::min(a.x, b.x), std::min(a.y, b.y), std::max(a.x, b.x), std::max(a.y, b.y)};
    return r;
  }
};
Grab* g_grab = nullptr;

// Copies one box of pixels from one full-size picture to another.
void CopyBox(std::vector<uint8_t>& to, const std::vector<uint8_t>& from, int width, const RECT& r) {
  for (LONG row = r.top; row < r.bottom; ++row) {
    size_t at = (static_cast<size_t>(row) * width + r.left) * 4;
    std::copy(from.begin() + at, from.begin() + at + static_cast<size_t>(r.right - r.left) * 4, to.begin() + at);
  }
}

void PaintGrab(HWND hwnd) {
  PAINTSTRUCT ps;
  HDC dc = BeginPaint(hwnd, &ps);
  Grab& g = *g_grab;
  RECT r = g.Box();
  bool box = (g.dragging || g.done) && r.right > r.left && r.bottom > r.top;
  CopyBox(g.frame, g.dim, g.w, g.last);  // put the old box back to dark
  if (box) CopyBox(g.frame, g.shot, g.w, r);  // the chosen box shows the real, bright screen
  g.last = box ? r : RECT{0, 0, 0, 0};
  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = g.w;
  bi.bmiHeader.biHeight = -g.h;  // top-down
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  StretchDIBits(dc, 0, 0, g.w, g.h, 0, 0, g.w, g.h, g.frame.data(), &bi, DIB_RGB_COLORS, SRCCOPY);
  if (box) {
    HPEN pen = CreatePen(PS_SOLID, 2, RGB(0, 191, 165));
    HGDIOBJ old_pen = SelectObject(dc, pen);
    HGDIOBJ old_brush = SelectObject(dc, GetStockObject(NULL_BRUSH));
    Rectangle(dc, r.left, r.top, r.right, r.bottom);
    SelectObject(dc, old_pen);
    SelectObject(dc, old_brush);
    DeleteObject(pen);
  }
  EndPaint(hwnd, &ps);
}

LRESULT CALLBACK GrabProc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
  if (!g_grab) return DefWindowProc(hwnd, msg, wparam, lparam);
  Grab& g = *g_grab;
  switch (msg) {
    case WM_ERASEBKGND: return 1;
    case WM_PAINT: PaintGrab(hwnd); return 0;
    case WM_SETCURSOR: SetCursor(LoadCursor(nullptr, IDC_CROSS)); return TRUE;
    case WM_LBUTTONDOWN:
      g.a.x = g.b.x = static_cast<short>(LOWORD(lparam));
      g.a.y = g.b.y = static_cast<short>(HIWORD(lparam));
      g.dragging = true;
      SetCapture(hwnd);
      return 0;
    case WM_MOUSEMOVE:
      if (g.dragging) {
        g.b.x = std::max<LONG>(0, std::min<LONG>(g.w, static_cast<short>(LOWORD(lparam))));
        g.b.y = std::max<LONG>(0, std::min<LONG>(g.h, static_cast<short>(HIWORD(lparam))));
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    case WM_LBUTTONUP:
      if (g.dragging) {
        g.dragging = false;
        ReleaseCapture();
        g.done = true;
      }
      return 0;
    case WM_RBUTTONDOWN:
      g.cancel = g.done = true;
      return 0;
    case WM_KEYDOWN:
      if (wparam == VK_ESCAPE) g.cancel = g.done = true;
      return 0;
  }
  return DefWindowProc(hwnd, msg, wparam, lparam);
}

// Returns {"w", "h", "bytes" (BGRA)} for the box the person dragged, or a null value when they cancel.
EncodableValue GrabRegion() {
  Grab g;
  g.x = GetSystemMetrics(SM_XVIRTUALSCREEN);
  g.y = GetSystemMetrics(SM_YVIRTUALSCREEN);
  g.w = GetSystemMetrics(SM_CXVIRTUALSCREEN);
  g.h = GetSystemMetrics(SM_CYVIRTUALSCREEN);
  if (g.w <= 0 || g.h <= 0) return EncodableValue();

  HDC screen = GetDC(nullptr);
  HDC mem = CreateCompatibleDC(screen);
  HBITMAP bmp = CreateCompatibleBitmap(screen, g.w, g.h);
  HGDIOBJ old = SelectObject(mem, bmp);
  BitBlt(mem, 0, 0, g.w, g.h, screen, g.x, g.y, SRCCOPY | CAPTUREBLT);
  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = g.w;
  bi.bmiHeader.biHeight = -g.h;
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  g.shot.assign(static_cast<size_t>(g.w) * g.h * 4, 0);
  GetDIBits(mem, bmp, 0, g.h, g.shot.data(), &bi, DIB_RGB_COLORS);
  SelectObject(mem, old);
  DeleteObject(bmp);
  DeleteDC(mem);
  ReleaseDC(nullptr, screen);

  g.dim = g.shot;  // a little grayish: about 55% as bright
  for (size_t i = 0; i + 3 < g.dim.size(); i += 4) {
    g.dim[i] = static_cast<uint8_t>(g.dim[i] * 55 / 100);
    g.dim[i + 1] = static_cast<uint8_t>(g.dim[i + 1] * 55 / 100);
    g.dim[i + 2] = static_cast<uint8_t>(g.dim[i + 2] * 55 / 100);
  }

  g.frame = g.dim;

  static bool registered = false;
  HINSTANCE inst = GetModuleHandle(nullptr);
  if (!registered) {
    WNDCLASS wc{};
    wc.lpfnWndProc = GrabProc;
    wc.hInstance = inst;
    wc.hCursor = LoadCursor(nullptr, IDC_CROSS);
    wc.lpszClassName = L"TildaGrab";
    RegisterClass(&wc);
    registered = true;
  }
  g_grab = &g;
  HWND hwnd = CreateWindowEx(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, L"TildaGrab", L"", WS_POPUP, g.x, g.y, g.w, g.h,
                             nullptr, nullptr, inst, nullptr);
  if (!hwnd) {
    g_grab = nullptr;
    return EncodableValue();
  }
  ShowWindow(hwnd, SW_SHOW);
  SetForegroundWindow(hwnd);
  SetFocus(hwnd);
  MSG msg;
  while (!g.done && GetMessage(&msg, nullptr, 0, 0) > 0) {
    TranslateMessage(&msg);
    DispatchMessage(&msg);
  }
  DestroyWindow(hwnd);
  g_grab = nullptr;

  RECT r = g.Box();
  int bw = r.right - r.left, bh = r.bottom - r.top;
  if (g.cancel || bw < 8 || bh < 8) return EncodableValue();
  std::vector<uint8_t> out(static_cast<size_t>(bw) * bh * 4);
  for (int row = 0; row < bh; ++row) {
    const uint8_t* src = g.shot.data() + (static_cast<size_t>(r.top + row) * g.w + r.left) * 4;
    uint8_t* dst = out.data() + static_cast<size_t>(row) * bw * 4;
    std::copy(src, src + static_cast<size_t>(bw) * 4, dst);
    for (int col = 0; col < bw; ++col) dst[col * 4 + 3] = 255;  // the screen copy has no alpha
  }
  return EncodableValue(flutter::EncodableMap{{EncodableValue("w"), EncodableValue(bw)},
                                              {EncodableValue("h"), EncodableValue(bh)},
                                              {EncodableValue("bytes"), EncodableValue(std::move(out))}});
}

// Brings Tilaya's window to the front so the answer can be seen.
void RaiseApp() {
  HWND w = FindWindow(L"FLUTTER_RUNNER_WIN32_WINDOW", nullptr);
  if (!w) return;
  if (IsIconic(w)) ShowWindow(w, SW_RESTORE);
  // Windows only lets the program in use hand over the front. Joining its input thread for a moment makes the request count.
  HWND front = GetForegroundWindow();
  if (front == w) return;
  DWORD me = GetCurrentThreadId();
  DWORD other = front ? GetWindowThreadProcessId(front, nullptr) : 0;
  bool joined = other && other != me && AttachThreadInput(me, other, TRUE);
  BringWindowToTop(w);
  SetForegroundWindow(w);
  if (joined) AttachThreadInput(me, other, FALSE);
}

}  // namespace

void RegisterHotkey(flutter::BinaryMessenger* messenger) {
  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "tilda/hotkey", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() == "setKeys") {
          // Arguments: [id, mode (1 hold, 0 tap, 2 tap + swallow), key, key, ...]
          const auto* list = std::get_if<flutter::EncodableList>(call.arguments());
          if (list && list->size() >= 3) {
            Combo c;
            int id = std::get<int32_t>((*list)[0]);
            int mode = std::get<int32_t>((*list)[1]);  // 1 hold, 0 tap, 2 tap and keep the keys from other programs
            c.hold = mode == 1;
            c.swallow = mode == 2;
            for (size_t i = 2; i < list->size(); ++i) {
              c.keys.push_back(std::get<int32_t>((*list)[i]));
            }
            c.down.assign(c.keys.size(), false);
            g_combos[id] = c;
          }
          if (!g_hook) {
            g_hook = SetWindowsHookEx(WH_KEYBOARD_LL, KeyProc, GetModuleHandle(nullptr), 0);
          }
          result->Success();
        } else if (call.method_name() == "grabRegion") {
          EncodableValue got = GrabRegion();
          RaiseApp();
          result->Success(got);
        } else if (call.method_name() == "raise") {
          RaiseApp();
          result->Success();
        } else if (call.method_name() == "typeText") {
          const auto* text = std::get_if<std::string>(call.arguments());
          if (text) TypeText(*text);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

}  // namespace tilda
