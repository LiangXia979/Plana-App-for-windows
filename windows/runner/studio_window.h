#ifndef RUNNER_STUDIO_WINDOW_H_
#define RUNNER_STUDIO_WINDOW_H_

#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>
#include <windows.h>

#include <memory>

class StudioWindow;

// A second view of the running engine. No second profile, isolate or app.
class StudioWindowHost {
 public:
  StudioWindowHost(HWND main, flutter::BinaryMessenger* messenger);
  ~StudioWindowHost();
  bool CloseBeforeMain();

 private:
  HWND main_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  std::unique_ptr<StudioWindow> window_;
  bool close_main_ = false;
};

#endif  // RUNNER_STUDIO_WINDOW_H_
