#include "hotkey.h"

#include <windows.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>
#include <vector>

namespace tilda {
namespace {

using flutter::EncodableValue;

std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_channel;
HHOOK g_hook = nullptr;
int g_key_a = 0;
int g_key_b = 0;
bool g_a_down = false;
bool g_b_down = false;
bool g_talking = false;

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

LRESULT CALLBACK KeyProc(int code, WPARAM wparam, LPARAM lparam) {
  if (code == HC_ACTION && g_key_a && g_key_b) {
    const auto* k = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lparam);
    // Ignore our own typing (injected keys), so it cannot start a loop.
    if (!(k->flags & LLKHF_INJECTED)) {
      bool down = wparam == WM_KEYDOWN || wparam == WM_SYSKEYDOWN;
      bool up = wparam == WM_KEYUP || wparam == WM_SYSKEYUP;
      if (down || up) {
        if (Matches(g_key_a, k->vkCode)) g_a_down = down;
        if (Matches(g_key_b, k->vkCode)) g_b_down = down;
        bool both = g_a_down && g_b_down;
        if (both && !g_talking) {
          g_talking = true;
          if (g_channel) g_channel->InvokeMethod("down", nullptr);
        } else if (!both && g_talking) {
          g_talking = false;
          if (g_channel) g_channel->InvokeMethod("up", nullptr);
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

}  // namespace

void RegisterHotkey(flutter::BinaryMessenger* messenger) {
  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "tilda/hotkey", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() == "setKeys") {
          const auto* list = std::get_if<flutter::EncodableList>(call.arguments());
          if (list && list->size() == 2) {
            g_key_a = std::get<int32_t>((*list)[0]);
            g_key_b = std::get<int32_t>((*list)[1]);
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
