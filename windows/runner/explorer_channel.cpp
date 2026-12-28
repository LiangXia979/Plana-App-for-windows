#include "explorer_channel.h"

#include <flutter/standard_method_codec.h>
#include <filesystem>
#include <thread>

#include "explorer_reveal.h"

namespace {
constexpr UINT_PTR kRevealTimer = 0x5052564C;
}

struct ExplorerChannel::Request {
  std::atomic<bool> cancelled{false};
  std::atomic<bool> done{false};
  bool opened = false;
  const ULONGLONG deadline = GetTickCount64() + 6000;
};

ExplorerChannel::ExplorerChannel(HWND owner, flutter::BinaryMessenger* messenger)
    : owner_(owner),
      channel_(messenger, "plana/explorer", &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "revealFile") { result->NotImplemented(); return; }
    const auto* path = call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
    if (!path || path->empty() || path->size() > 131072 ||
        path->find('\0') != std::string::npos) {
      result->Error("invalid_path");
      return;
    }
    if (request_) { result->Error("busy"); return; }
    if (!SetTimer(owner_, kRevealTimer, 40, nullptr)) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    // No Flutter objects or window pointers on the worker. A stalled Explorer
    // must not freeze the UI or keep the app from closing.
    try {
      request_ = std::make_shared<Request>();
      std::thread([request = request_, file = std::filesystem::u8path(*path).wstring()] {
        request->opened = RevealExplorerFile(file, request->cancelled) !=
                          RevealResult::kNotOpened;
        request->done.store(true);
      }).detach();
      reply_ = std::move(result);
    } catch (...) {
      KillTimer(owner_, kRevealTimer);
      request_.reset();
      result->Success(flutter::EncodableValue(false));
    }
  });
}

ExplorerChannel::~ExplorerChannel() {
  channel_.SetMethodCallHandler(nullptr);
  KillTimer(owner_, kRevealTimer);
  if (request_) request_->cancelled.store(true);
  if (reply_) reply_->Error("cancelled");
}

bool ExplorerChannel::HandleMessage(UINT message, WPARAM wparam) {
  if (message != WM_TIMER || wparam != kRevealTimer || !request_) return false;
  const bool done = request_->done.load();
  if (!done && GetTickCount64() < request_->deadline) return true;
  KillTimer(owner_, kRevealTimer);
  auto request = std::move(request_);
  auto reply = std::move(reply_);
  if (done) {
    reply->Success(flutter::EncodableValue(request->opened));
  } else {
    request->cancelled.store(true);
    reply->Error("explorer_timeout");
  }
  return true;
}
