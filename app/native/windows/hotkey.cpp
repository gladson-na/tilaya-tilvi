#include "hotkey.h"

#include <windows.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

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
    g_channel->InvokeMethod("up", std::make_unique<EncodableValue>(g_winner));
  }
  g_winner = best;
  if (best && g_channel) {
    g_channel->InvokeMethod("down", std::make_unique<EncodableValue>(best));
  }
}

LRESULT CALLBACK KeyProc(int code, WPARAM wparam, LPARAM lparam) {
  if (code == HC_ACTION && !g_combos.empty()) {
    const auto* k = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lparam);
    // Ignore our own typing (injected keys), so it cannot start a loop.
    if (!(k->flags & LLKHF_INJECTED)) {
      bool down = wparam == WM_KEYDOWN || wparam == WM_SYSKEYDOWN;
      bool up = wparam == WM_KEYUP || wparam == WM_SYSKEYUP;
      if (down || up) {
        for (auto& [id, c] : g_combos) {
          for (size_t i = 0; i < c.keys.size(); ++i) {
            if (Matches(c.keys[i], k->vkCode)) c.down[i] = down;
          }
        }
        Evaluate();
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

}  // namespace

void RegisterHotkey(flutter::BinaryMessenger* messenger) {
  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "tilda/hotkey", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() == "setKeys") {
          // Arguments: [id, hold (1 or 0), key, key, ...]
          const auto* list = std::get_if<flutter::EncodableList>(call.arguments());
          if (list && list->size() >= 3) {
            Combo c;
            int id = std::get<int32_t>((*list)[0]);
            c.hold = std::get<int32_t>((*list)[1]) == 1;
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
