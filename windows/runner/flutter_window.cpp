#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "firewall.h"
#include "notifications.h"
#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  windows_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "dev.hyperlane/windows",
      &flutter::StandardMethodCodec::GetInstance());
  windows_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "firewallStatus") {
          result->Success(flutter::EncodableValue(hyperlane::FirewallStatus()));
        } else if (call.method_name() == "fixFirewall") {
          bool include_public = false;
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            const auto found = args->find(flutter::EncodableValue(std::string("includePublic")));
            if (found != args->end()) {
              if (const auto* value = std::get_if<bool>(&found->second)) include_public = *value;
            }
          }
          result->Success(flutter::EncodableValue(hyperlane::FixFirewall(GetHandle(), include_public)));
        } else if (call.method_name() == "showToast") {
          std::string title, body;
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue(std::string("title")));
            if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
              title = std::get<std::string>(it->second);
            }
            it = args->find(flutter::EncodableValue(std::string("body")));
            if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
              body = std::get<std::string>(it->second);
            }
          }
          // Simple toast using ShellExecute to open a URL (opens Settings as fallback)
          // For a real toast, we'd use the Windows Runtime API. For now, just log.
          bool ok = hyperlane::ShowToast(GetHandle(), "Hyperlane", title.c_str(), body.c_str(), 0);
          result->Success(flutter::EncodableValue(ok));
        } else if (call.method_name() == "takePendingPaths") {
          dart_ready_ = true;
          flutter::EncodableList list;
          list.reserve(pending_paths_.size());
          for (const auto& path : pending_paths_) {
            list.emplace_back(path);
          }
          pending_paths_.clear();
          result->Success(flutter::EncodableValue(std::move(list)));
        } else {
          result->NotImplemented();
        }
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  windows_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_COPYDATA: {
      const auto* cds = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (cds != nullptr && cds->dwData == 0x484C5031 && cds->cbData > 0 &&
          cds->lpData != nullptr) {
        const char* data = static_cast<const char*>(cds->lpData);
        const size_t size = cds->cbData;
        std::vector<std::string> paths;
        size_t start = 0;
        for (size_t i = 0; i < size; ++i) {
          if (data[i] == '\0') {
            if (i > start) {
              paths.emplace_back(data + start, i - start);
            }
            start = i + 1;
          }
        }
        if (start < size) {
          paths.emplace_back(data + start, size - start);
        }
        if (::IsIconic(hwnd)) {
          ::ShowWindow(hwnd, SW_RESTORE);
        }
        ::SetForegroundWindow(hwnd);
        if (!paths.empty()) {
          if (dart_ready_ && windows_channel_) {
            flutter::EncodableList list;
            list.reserve(paths.size());
            for (const auto& path : paths) {
              list.emplace_back(path);
            }
            windows_channel_->InvokeMethod(
                "openPaths",
                std::make_unique<flutter::EncodableValue>(std::move(list)));
          } else {
            pending_paths_.insert(pending_paths_.end(), paths.begin(),
                                  paths.end());
          }
        }
        return TRUE;
      }
      break;
    }
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
