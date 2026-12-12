#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <array>
#include <cstring>
#include <iostream>

namespace {
int busy_attempts = 0;
bool reader_owns = false;
int premature_queries = 0;
HGLOBAL payload = nullptr;
constexpr UINT kPng = 0xc101;
constexpr std::array<unsigned char, 8> kBytes = {137, 80, 78, 71, 13, 10, 26, 10};

UINT FixtureFormat(const wchar_t* name) { return wcscmp(name, L"PNG") == 0 ? kPng : kPng + 1; }
BOOL FixtureOpen(HWND) {
  if (busy_attempts > 0) {
    --busy_attempts;
    return FALSE;
  }
  reader_owns = true;
  return TRUE;
}
BOOL FixtureAvailable(UINT format) {
  if (!reader_owns) ++premature_queries;
  return reader_owns && format == kPng;
}
HANDLE FixtureData(UINT format) { return reader_owns && format == kPng ? payload : nullptr; }
BOOL FixtureClose() { reader_owns = false; return TRUE; }
}  // namespace

// Run the production reader against a writer that publishes at unlock.
// No test process opens or changes the interactive Windows clipboard.
#define RegisterClipboardFormatW FixtureFormat
#define OpenClipboard FixtureOpen
#define IsClipboardFormatAvailable FixtureAvailable
#define GetClipboardData FixtureData
#define CloseClipboard FixtureClose
#include "../../windows/runner/image_clipboard.cpp"
#undef RegisterClipboardFormatW
#undef OpenClipboard
#undef IsClipboardFormatAvailable
#undef GetClipboardData
#undef CloseClipboard

int main() {
  payload = GlobalAlloc(GMEM_MOVEABLE, kBytes.size());
  if (!payload) return 1;
  const auto buffer = GlobalLock(payload);
  if (!buffer) { GlobalFree(payload); return 1; }
  std::memcpy(buffer, kBytes.data(), kBytes.size());
  GlobalUnlock(payload);
  bool ok = true;
  for (int delay : {0, 1, 3, 5, 9, 10}) {
    busy_attempts = delay;
    const auto read = ReadClipboardImage(nullptr);
    const bool published = delay < 10;
    const bool got_png = read.bytes.size() >= kBytes.size() &&
        std::equal(kBytes.begin(), kBytes.end(), read.bytes.begin());
    ok = ok && read.recognized == published && got_png == published &&
         !reader_owns && read.error.empty() && !premature_queries;
  }
  GlobalFree(payload);
  if (!ok) return 1;
  std::cout << "Five first pastes read the published PNG; the busy timeout queried no formats.\n";
  return 0;
}
