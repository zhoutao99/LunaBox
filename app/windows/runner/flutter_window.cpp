#include "flutter_window.h"

#include <optional>
#include <string>
#include <variant>

#include "flutter/generated_plugin_registrant.h"
#include "window_theme.h"

namespace {

bool ReadBool(const flutter::EncodableMap& args,
              const char* key,
              bool fallback) {
  const auto it = args.find(flutter::EncodableValue(std::string(key)));
  if (it == args.end()) {
    return fallback;
  }
  if (const auto* value = std::get_if<bool>(&it->second)) {
    return *value;
  }
  return fallback;
}

std::uint32_t ReadColor(const flutter::EncodableMap& args,
                        const char* key,
                        std::uint32_t fallback) {
  const auto it = args.find(flutter::EncodableValue(std::string(key)));
  if (it == args.end()) {
    return fallback;
  }
  if (const auto* value = std::get_if<std::int32_t>(&it->second)) {
    return static_cast<std::uint32_t>(*value);
  }
  if (const auto* value = std::get_if<std::int64_t>(&it->second)) {
    return static_cast<std::uint32_t>(*value);
  }
  return fallback;
}

}  // namespace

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
  window_channel_ = std::make_unique<
      flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "pwb/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "setWindowTheme") {
          result->NotImplemented();
          return;
        }
        const auto* arguments =
            std::get_if<flutter::EncodableMap>(call.arguments());
        if (arguments == nullptr) {
          result->Error("invalid_arguments",
                        "setWindowTheme expects a map argument.");
          return;
        }
        const bool dark = ReadBool(*arguments, "dark", false);
        const std::uint32_t caption = ReadColor(*arguments, "caption", 0);
        const std::uint32_t text = ReadColor(*arguments, "text", 0);
        const std::uint32_t accent = ReadColor(*arguments, "accent", 0);
        const std::uint32_t on_accent =
            ReadColor(*arguments, "onAccent", 0xFFFFFFFF);
        const std::uint32_t star = ReadColor(*arguments, "star", 0xFFD4AF37);
        const std::uint32_t border = ReadColor(*arguments, "border", 0);
        ApplyPwbWindowTheme(GetHandle(), dark, caption, text, accent,
                            on_accent, star, border);
        result->Success();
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
  window_channel_.reset();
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
