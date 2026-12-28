#include "studio_window.h"

#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <sstream>
#include <string>

#include "win32_window.h"

namespace {
using Value = flutter::EncodableValue;
using Channel = flutter::MethodChannel<Value>;

// The engine ships these two Windows entry points in flutter_windows.dll.
// Resolve the optional ABI at runtime so other engines can use the page editor.
struct ViewSize {
  int width;
  int height;
};
using EngineForId = FlutterDesktopEngineRef (*)(int64_t);
using CreateView = FlutterDesktopViewControllerRef (*)(FlutterDesktopEngineRef,
                                                       const ViewSize*);
template <class T>
T EngineFunction(const char* name) {
  auto module = GetModuleHandleW(L"flutter_windows.dll");
  auto proc = module ? GetProcAddress(module, name) : nullptr;
  T result = nullptr;
  static_assert(sizeof(result) == sizeof(proc));
  std::memcpy(&result, &proc, sizeof(result));
  return result;
}

struct Placement {
  std::string device;
  int left = 0;
  int top = 0;
  int width = 1280;
  int height = 800;
  bool maximized = false;
  HMONITOR monitor = nullptr;
};

BOOL CALLBACK FindDisplay(HMONITOR monitor, HDC, LPRECT, LPARAM context) {
  auto* position = reinterpret_cast<Placement*>(context);
  MONITORINFOEXA info{};
  info.cbSize = sizeof(info);
  if (GetMonitorInfoA(monitor, &info) && info.szDevice == position->device) {
    position->monitor = monitor;
    return FALSE;
  }
  return TRUE;
}

std::wstring Wide(const std::string& text) {
  const auto length = MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, nullptr, 0);
  if (length < 2) return L"Plana";
  std::wstring result(length, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, result.data(), length);
  result.pop_back();
  return result;
}

double ScaleFor(HMONITOR monitor) {
  return (std::max)(1.0, FlutterDesktopGetDpiForMonitor(monitor) / 96.0);
}

RECT InitialBounds(HWND main, Placement* pos) {
  if (!pos->device.empty()) {
    EnumDisplayMonitors(nullptr, nullptr, FindDisplay, reinterpret_cast<LPARAM>(pos));
  }
  const bool restore = pos->monitor != nullptr;
  const auto monitor = restore ? pos->monitor :
      MonitorFromWindow(main, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfoW(monitor, &info)) info.rcWork = {0, 0, 1280, 800};
  const auto& work = info.rcWork;
  const auto scale = ScaleFor(monitor);
  const int width = work.right - work.left;
  const int height = work.bottom - work.top;
  const auto extent = [scale, restore](int logical, int available, int minimum) {
    const int limit = restore ? available : static_cast<int>(available * 0.90);
    return std::clamp(static_cast<int>(std::round(logical * scale)),
                      std::min(limit, static_cast<int>(minimum * scale)), limit);
  };
  const int w = extent(pos->width, width, 600);
  const int h = extent(pos->height, height, 420);
  const LONG x = work.left + (restore ? std::clamp(
      static_cast<int>(std::round(pos->left * scale)), 0, width - w) : (width - w) / 2);
  const LONG y = work.top + (restore ? std::clamp(
      static_cast<int>(std::round(pos->top * scale)), 0, height - h) : (height - h) / 2);
  return {x, y, x + w, y + h};
}
}  // namespace

class StudioWindow final : public Win32Window {
 public:
  StudioWindow(HWND main, Channel* channel) : main_(main), channel_(channel) {}
  ~StudioWindow() override { Destroy(); }

  bool Open(int64_t engine_id, const std::string& title, const std::string& saved) {
    auto find = EngineFunction<EngineForId>("FlutterDesktopEngineForId");
    auto create = EngineFunction<CreateView>("FlutterDesktopEngineCreateViewController");
    if (!find || !create || !engine_id) return false;
    const auto engine = find(engine_id);
    if (!engine) return false;
    Placement pos;
    std::istringstream input(saved);
    if (!(input >> pos.device >> pos.left >> pos.top >> pos.width >> pos.height
                >> pos.maximized) || pos.width < 1 || pos.height < 1 ||
        pos.width > 65535 || pos.height > 65535 || pos.left < -65535 ||
        pos.left > 65535 || pos.top < -65535 || pos.top > 65535) {
      pos = Placement{};
    }
    normal_ = InitialBounds(main_, &pos);
    maximized_ = pos.maximized;
    if (!Create(Wide(title), Point(0, 0), Size(1280, 800))) return false;
    SetWindowPos(GetHandle(), nullptr, normal_.left, normal_.top,
                 normal_.right - normal_.left, normal_.bottom - normal_.top,
                 SWP_NOZORDER | SWP_NOACTIVATE);
    const auto area = GetClientArea();
    const ViewSize size{static_cast<int>(area.right), static_cast<int>(area.bottom)};
    view_ = create(engine, &size);
    if (!view_) return false;
    SetChildContent(FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(view_)));
    return true;
  }

  int64_t id() const { return FlutterDesktopViewControllerGetViewId(view_); }

  void Present(const std::string& title) {
    const auto hwnd = GetHandle();
    if (!title.empty()) SetWindowTextW(hwnd, Wide(title).c_str());
    if (!IsWindowVisible(hwnd)) ShowWindow(hwnd, maximized_ ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL);
    if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
    SetForegroundWindow(hwnd);
    SetFocus(FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(view_)));
    FlutterDesktopViewControllerForceRedraw(view_);
  }

  void RequestClose() {
    if (closing_) return;
    closing_ = true;
    channel_->InvokeMethod("requestClose", std::make_unique<Value>(id()));
  }

  std::string SavePosition() {
    const auto monitor = MonitorFromRect(&normal_, MONITOR_DEFAULTTONEAREST);
    MONITORINFOEXA info{};
    info.cbSize = sizeof(info);
    if (!GetMonitorInfoA(monitor, &info)) return {};
    const auto scale = ScaleFor(monitor);
    std::ostringstream data;
    data << info.szDevice << ' ' << std::lround((normal_.left - info.rcWork.left) / scale)
         << ' ' << std::lround((normal_.top - info.rcWork.top) / scale)
         << ' ' << std::lround((normal_.right - normal_.left) / scale)
         << ' ' << std::lround((normal_.bottom - normal_.top) / scale)
         << ' ' << maximized_;
    return data.str();
  }

  void ToggleFullscreen() {
    const auto hwnd = GetHandle();
    if (!fullscreen_) {
      fullscreen_ = true;
      if (maximized_) ShowWindow(hwnd, SW_RESTORE);
      SetWindowLongPtrW(hwnd, GWL_STYLE, GetWindowLongPtrW(hwnd, GWL_STYLE) &
                        ~static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW));
      CoverDisplay();
    } else {
      SetWindowLongPtrW(hwnd, GWL_STYLE, GetWindowLongPtrW(hwnd, GWL_STYLE) | WS_OVERLAPPEDWINDOW);
      SetWindowPos(hwnd, nullptr, normal_.left, normal_.top, normal_.right - normal_.left,
                   normal_.bottom - normal_.top, SWP_NOZORDER | SWP_FRAMECHANGED);
      if (maximized_) ShowWindow(hwnd, SW_MAXIMIZE);
      fullscreen_ = false;
    }
  }

 protected:
  LRESULT MessageHandler(HWND hwnd, UINT message, WPARAM w, LPARAM l) noexcept override {
    if (message == WM_CLOSE) {
      if (view_) RequestClose();
      return 0;
    }
    if (message == WM_GETMINMAXINFO) {
      const auto monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
      const auto scale = ScaleFor(monitor);
      auto* limits = reinterpret_cast<MINMAXINFO*>(l);
      limits->ptMinTrackSize = {static_cast<LONG>(600 * scale), static_cast<LONG>(420 * scale)};
      return 0;
    }
    if (message == WM_DISPLAYCHANGE && view_) {
      if (fullscreen_) {
        CoverDisplay();
      } else if (!MonitorFromRect(&normal_, MONITOR_DEFAULTTONULL)) {
        Placement pos;
        normal_ = InitialBounds(main_, &pos);
        SetWindowPos(hwnd, nullptr, normal_.left, normal_.top, normal_.right - normal_.left,
                     normal_.bottom - normal_.top, SWP_NOZORDER | SWP_NOACTIVATE);
      }
    }
    if (view_ && !fullscreen_ && (message == WM_SIZE || message == WM_MOVE) &&
        IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
      maximized_ = IsZoomed(hwnd) != FALSE;
      if (!maximized_) GetWindowRect(hwnd, &normal_);
    }
    if (view_) {
      LRESULT result = 0;
      if (FlutterDesktopViewControllerHandleTopLevelWindowProc(
              view_, hwnd, message, w, l, &result)) return result;
    }
    return Win32Window::MessageHandler(hwnd, message, w, l);
  }

  void OnDestroy() override {
    if (view_) {
      auto controller = view_;
      view_ = nullptr;
      FlutterDesktopViewControllerDestroy(controller);
    }
  }

 private:
  void CoverDisplay() {
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    if (GetMonitorInfoW(MonitorFromWindow(GetHandle(), MONITOR_DEFAULTTONEAREST), &info)) {
      const auto& r = info.rcMonitor;
      SetWindowPos(GetHandle(), HWND_TOP, r.left, r.top, r.right - r.left,
                   r.bottom - r.top, SWP_FRAMECHANGED);
    }
  }
  HWND main_;
  Channel* channel_;
  FlutterDesktopViewControllerRef view_ = nullptr;
  RECT normal_{};
  bool maximized_ = false;
  bool fullscreen_ = false;
  bool closing_ = false;
};

StudioWindowHost::StudioWindowHost(HWND main, flutter::BinaryMessenger* messenger)
    : main_(main), channel_(messenger, "plana/prompt_studio",
                            &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    if (method == "create") {
      const auto* args = call.arguments() ?
          std::get_if<flutter::EncodableList>(call.arguments()) : nullptr;
      if (!args || args->size() != 3 || window_) {
        result->Error("invalid-studio-request");
        return;
      }
      const auto* title = std::get_if<std::string>(&args->at(1));
      const auto* position = std::get_if<std::string>(&args->at(2));
      auto window = std::make_unique<StudioWindow>(main_, &channel_);
      if (!title || !position || !window->Open(args->at(0).LongValue(), *title, *position)) {
        result->Error("studio-unavailable");
        return;
      }
      window_ = std::move(window);
      result->Success(Value(window_->id()));
      return;
    }
    if (method == "destroy") {
      window_.reset();
      result->Success();
      if (close_main_) {
        close_main_ = false;
        PostMessageW(main_, WM_CLOSE, 0, 0);
      }
      return;
    }
    if (!window_) {
      result->Error("studio-closed");
      return;
    }
    if (method == "show") {
      const auto* title = call.arguments() ?
          std::get_if<std::string>(call.arguments()) : nullptr;
      window_->Present(title ? *title : "");
      result->Success();
    } else if (method == "showMain") {
      if (IsIconic(main_)) ShowWindow(main_, SW_RESTORE);
      SetForegroundWindow(main_);
      result->Success();
    } else if (method == "fullscreen") {
      window_->ToggleFullscreen();
      result->Success();
    } else if (method == "placement") {
      result->Success(Value(window_->SavePosition()));
    } else {
      result->NotImplemented();
    }
  });
}

StudioWindowHost::~StudioWindowHost() {
  channel_.SetMethodCallHandler(nullptr);
  window_.reset();
}

bool StudioWindowHost::CloseBeforeMain() {
  if (!window_) return false;
  close_main_ = true;
  window_->RequestClose();
  return true;
}
