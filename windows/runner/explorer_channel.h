#ifndef RUNNER_EXPLORER_CHANNEL_H_
#define RUNNER_EXPLORER_CHANNEL_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

class ExplorerChannel {
 public:
  ExplorerChannel(HWND owner, flutter::BinaryMessenger* messenger);
  ~ExplorerChannel();
  bool HandleMessage(UINT message, WPARAM wparam);

 private:
  struct Request;
  HWND owner_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> reply_;
  std::shared_ptr<Request> request_;
};

#endif
