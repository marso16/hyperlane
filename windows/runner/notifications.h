#ifndef RUNNER_NOTIFICATIONS_H_
#define RUNNER_NOTIFICATIONS_H_

#include <flutter/encodable_value.h>
#include <windows.h>

namespace hyperlane {

// Shows a Windows 10/11 toast notification. Returns true if the toast was
// created (even if the user didn't click it). The |callback_id| is an
// opaque integer that Dart can use to match the activation callback.
bool ShowToast(HWND owner, const char* app_id, const char* title, const char* body, int64_t callback_id);

}  // namespace hyperlane

#endif  // RUNNER_NOTIFICATIONS_H_