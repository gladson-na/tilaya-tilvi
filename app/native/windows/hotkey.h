#ifndef TILDA_HOTKEY_H_
#define TILDA_HOTKEY_H_

#include <flutter/binary_messenger.h>

namespace tilda {
// Adds the "tilda/hotkey" channel: watches two chosen keys, types text into the active box.
void RegisterHotkey(flutter::BinaryMessenger* messenger);
}  // namespace tilda

#endif  // TILDA_HOTKEY_H_
