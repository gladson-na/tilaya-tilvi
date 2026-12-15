#ifndef TILDA_HOTKEY_H_
#define TILDA_HOTKEY_H_

#include <flutter/binary_messenger.h>

namespace tilda {
// Adds the "tilda/hotkey" channel: watches shortcuts of up to 5 keys, types text into the active box, grabs a dragged screen box.
void RegisterHotkey(flutter::BinaryMessenger* messenger);
}  // namespace tilda

#endif  // TILDA_HOTKEY_H_
