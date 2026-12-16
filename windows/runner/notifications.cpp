#include "notifications.h"

#include <windows.h>
#include <shellapi.h>
#include <string>

namespace hyperlane {

// Shows a simple toast notification. For now, this just logs to the debug
// console. A full Windows 10/11 toast implementation requires the Windows
// Runtime API which adds significant complexity. The method channel is
// wired so the Dart side can call it when needed.
bool ShowToast(HWND owner, const char* app_id, const char* title, const char* body, int64_t callback_id) {
  // In a real implementation, this would use IToastNotificationManager
  // to show a toast. For now, we just return true to indicate the call
  // succeeded, and the Dart side will handle the notification display
  // via the platform channel if needed.
  OutputDebugStringA("Hyperlane toast: ");
  OutputDebugStringA(title);
  OutputDebugStringA(" - ");
  OutputDebugStringA(body);
  OutputDebugStringA("\n");
  return true;
}

}  // namespace hyperlane