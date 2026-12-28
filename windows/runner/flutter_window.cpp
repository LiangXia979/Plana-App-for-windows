#include "flutter_window.h"
#include "exit_observer.h"

#include <optional>
#include <set>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "runtime_diagnostics.h"
#include "diagnostic_storage.h"
#include "recent_sessions.h"
#include "utils.h"

namespace {
flutter::EncodableList DisplayAdapters() {
  std::set<std::wstring> names;
  DISPLAY_DEVICEW display{};
  display.cb = sizeof(display);
  for (DWORD i = 0; EnumDisplayDevicesW(nullptr, i, &display, 0); ++i) {
    if (*display.DeviceString && !(display.StateFlags & DISPLAY_DEVICE_MIRRORING_DRIVER)) {
      names.insert(display.DeviceString);
    }
  }
  flutter::EncodableList adapters;
  for (const auto& name : names) adapters.emplace_back(Utf8FromUtf16(name.c_str()));
  return adapters;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  RecordRuntimeEvent("window-create");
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
    RecordRuntimeEvent("engine-create-failed");
    return false;
  }
  RecordRuntimeEvent("engine-ready");
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  studio_ = std::make_unique<StudioWindowHost>(
      GetHandle(), flutter_controller_->engine()->messenger());
  manual_view_ = std::make_unique<ManualView>(GetHandle(),
      flutter_controller_->view()->GetNativeWindow(), flutter_controller_->engine()->messenger());
  clipboard_channel_ = std::make_unique<ClipboardChannel>(
      GetHandle(), flutter_controller_->engine()->messenger());
  explorer_channel_ = std::make_unique<ExplorerChannel>(
      GetHandle(), flutter_controller_->engine()->messenger());
  proxy_assist_channel_ = std::make_unique<ProxyAssistChannel>(
      GetHandle(), flutter_controller_->engine()->messenger());
  diagnostics_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "plana/diagnostics",
          &flutter::StandardMethodCodec::GetInstance());
  diagnostics_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    using Value = flutter::EncodableValue;
    if (call.method_name() == "status") {
      const auto directory = RuntimeLogDirectory();
      if (directory.empty()) {
        result->Error("profile-unavailable");
        return;
      }
      result->Success(Value(flutter::EncodableMap{
          {Value("enabled"), Value(RuntimeDiagnosticsEnabled())},
          {Value("dumpEnabled"), Value(CrashDumpsEnabled())},
          {Value("recentEnabled"), Value(RecentSessionsEnabled())},
          {Value("session"), Value(CurrentSessionId())},
          {Value("directory"), Value(Utf8FromUtf16(directory.c_str()))}}));
    } else if (call.method_name() == "claimInterruptedSession") {
      result->Success(Value(ClaimInterruptedSession()));
    } else if (call.method_name() == "diagnosticStorage" || call.method_name() == "cleanDiagnosticStorage") {
      const auto directory = RuntimeLogDirectory();
      if (directory.empty()) { result->Error("profile-unavailable"); return; }
      try {
        const auto usage = ScanDiagnosticStorage(std::filesystem::path(directory).parent_path(),
            call.method_name() == "cleanDiagnosticStorage");
        result->Success(Value(flutter::EncodableMap{
            {Value("total"), Value(usage.total)}, {Value("cleanable"), Value(usage.cleanable)},
            {Value("failed"), Value(usage.failed)}}));
      } catch (...) { result->Error("diagnostic-storage-unavailable"); }
    } else if (call.method_name() == "setDumpEnabled") {
      const auto* value = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
      if (value && SetCrashDumpsEnabled(*value)) result->Success();
      else result->Error("preference-write-failed");
    } else if (call.method_name() == "previousSession") {
      result->Success(Value(PreviousSessionId()));
    } else if (call.method_name() == "previousSessions") {
      flutter::EncodableList sessions;
      for (const auto& id : PreviousSessions()) sessions.emplace_back(id);
      result->Success(Value(sessions));
    } else if (call.method_name() == "setRecentEnabled") {
      const auto* value = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
      if (value && SetRecentSessionsEnabled(*value)) {
        EnsureExitObserver();
        const auto window = GetHandle();
        if (*value) RecordWindowState(IsWindowVisible(window) != FALSE,
            IsIconic(window) != FALSE, GetActiveWindow() == window);
        result->Success();
      }
      else result->Error("preference-write-failed");
    } else if (call.method_name() == "setEnabled") {
      const auto* enabled = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
      if (enabled && SetRuntimeDiagnosticsEnabled(*enabled)) {
        EnsureExitObserver();
        result->Success();
      } else {
        result->Error("preference-write-failed");
      }
    } else if (call.method_name() == "displayAdapters") {
      result->Success(Value(DisplayAdapters()));
    } else {
      result->NotImplemented();
    }
  });
  // 原生拦 Ctrl+V 之后,图经 plana/image_drop 的 `paste` 推给 Dart ——
  // 落点仍由 Dart 侧按光标/焦点裁(见 lib/core/ui/image_drop.dart)。
  paste_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "plana/image_drop",
          &flutter::StandardMethodCodec::GetInstance());
  image_clipboard_ = std::make_unique<ImageClipboard>(
      flutter_controller_->view()->GetNativeWindow(),
      [this](ClipboardImage image) {
        flutter::EncodableMap args;
        args[flutter::EncodableValue("x")] =
            flutter::EncodableValue(static_cast<double>(image.position.x));
        args[flutter::EncodableValue("y")] =
            flutter::EncodableValue(static_cast<double>(image.position.y));
        args[flutter::EncodableValue("bytes")] =
            flutter::EncodableValue(std::move(image.bytes));
        args[flutter::EncodableValue("bitmap")] =
            flutter::EncodableValue(image.bitmap);
        args[flutter::EncodableValue("error")] =
            flutter::EncodableValue(image.error);
        args[flutter::EncodableValue("text")] =
            flutter::EncodableValue(image.text);
        args[flutter::EncodableValue("fromFile")] =
            flutter::EncodableValue(image.from_file);
        flutter::EncodableList paths;
        for (auto& path : image.paths) paths.emplace_back(std::move(path));
        args[flutter::EncodableValue("paths")] =
            flutter::EncodableValue(std::move(paths));
        paste_channel_->InvokeMethod(
            "paste",
            std::make_unique<flutter::EncodableValue>(std::move(args)));
      });
  image_drop_window_ = flutter_controller_->view()->GetNativeWindow();
  image_drop_target_ = new ImageDropTarget(
      image_drop_window_, flutter_controller_->engine()->messenger());
  if (FAILED(RegisterDragDrop(image_drop_window_, image_drop_target_))) {
    image_drop_target_->Release();
    image_drop_target_ = nullptr;
    image_drop_window_ = nullptr;
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    RecordRuntimeEvent("first-frame");
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  studio_.reset();
  manual_view_.reset();
  image_clipboard_.reset();
  paste_channel_.reset();
  clipboard_channel_.reset();
  explorer_channel_.reset();
  proxy_assist_channel_.reset();
  diagnostics_channel_.reset();
  if (image_drop_target_) {
    RevokeDragDrop(image_drop_window_);
    image_drop_target_->Release();
    image_drop_target_ = nullptr;
    image_drop_window_ = nullptr;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_SHOWWINDOW || message == WM_SIZE || message == WM_ACTIVATE) {
    RecordWindowState(message == WM_SHOWWINDOW ? wparam != 0 : IsWindowVisible(hwnd) != FALSE,
        message == WM_SIZE ? wparam == SIZE_MINIMIZED : IsIconic(hwnd) != FALSE,
        message == WM_ACTIVATE ? LOWORD(wparam) != WA_INACTIVE : GetActiveWindow() == hwnd);
  }
  if (manual_view_) {
    if (message == WM_SIZE || message == WM_MOVE) manual_view_->Resize();
    if (message == WM_ACTIVATE && LOWORD(wparam) != WA_INACTIVE && manual_view_->Focus()) return 0;
  }
  if (message == WM_CLOSE) RecordRuntimeEvent("window-close-request");
  // Flutter asks Dart to save and confirm exit only for the last top-level
  // window. Detach the studio view first, then retry the normal close.
  if (message == WM_CLOSE && studio_ && studio_->CloseBeforeMain()) return 0;
  if (message == WM_DESTROY) RecordRuntimeEvent("window-destroy");
  if (message == WM_QUERYENDSESSION) RecordRuntimeEvent("system-session-end-request");
  if (message == WM_ENDSESSION) {
    RecordRuntimeEvent(wparam ? "system-session-ending" : "system-session-end-cancelled");
  }
  if (proxy_assist_channel_ && proxy_assist_channel_->HandleMessage(message, wparam)) return 0;
  if (explorer_channel_ && explorer_channel_->HandleMessage(message, wparam)) return 0;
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
      // Windows may send this during CreateWindow or after engine teardown.
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
