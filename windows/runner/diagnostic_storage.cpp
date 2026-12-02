#include "diagnostic_storage.h"

#include <windows.h>
#include <map>
#include <regex>
#include <string_view>

namespace fs = std::filesystem;
namespace {
bool PlainDirectory(const fs::path& path) {
  const DWORD attr = GetFileAttributesW(path.c_str());
  return attr != INVALID_FILE_ATTRIBUTES && (attr & FILE_ATTRIBUTE_DIRECTORY) &&
         !(attr & FILE_ATTRIBUTE_REPARSE_POINT);
}

// A reused or inaccessible PID is conservatively treated as live. This also
// protects old verbose Dart logs that predate session identifiers.
bool Active(DWORD pid) {
  HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, pid);
  if (!process) return GetLastError() != ERROR_INVALID_PARAMETER;
  const DWORD state = WaitForSingleObject(process, 0);
  CloseHandle(process);
  return state != WAIT_OBJECT_0;
}
}  // namespace

DiagnosticStorage ScanDiagnosticStorage(const fs::path& profile, bool clean) {
  DiagnosticStorage usage;
  if (!PlainDirectory(profile)) return usage;
  static const std::wregex journal(LR"(^[0-9]{18}-([0-9]{1,10})\.(run|end|seen|notified|exit|heartbeat|events(\.1)?|identity|environment(\.tmp)?|window(\.1)?)$)");
  static const std::wregex dart(LR"(^dart-[0-9]+-([0-9]{1,10})-[0-9]+(-s[0-9]{18}-[0-9]{1,10})?\.log(\.1)?$)");
  static const std::wregex nativeLog(LR"(^native-[0-9]{8}-[0-9]{6}-[0-9]{3}-([0-9]{1,10})\.log$)");
  static const std::wregex dump(LR"(^native-[0-9]{8}-[0-9]{6}-[0-9]{3}-([0-9]{1,10})\.dmp$)");
  std::map<DWORD, bool> live;
  for (const auto* folder : {L"logs", L"diagnostics", L"recent-sessions"}) {
    const auto dir = profile / folder;
    if (!PlainDirectory(dir)) continue;
    std::error_code ec;
    for (fs::directory_iterator it(dir, ec), end; !ec && it != end; it.increment(ec)) {
      const auto& path = it->path();
      const DWORD attr = GetFileAttributesW(path.c_str());
      if (attr == INVALID_FILE_ATTRIBUTES || (attr & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT))) continue;
      const auto name = path.filename().wstring();
      std::wsmatch match;
      const std::wstring_view kind(folder);
      const bool owned = kind == L"logs" ? (std::regex_match(name, match, dart) || std::regex_match(name, match, nativeLog)) :
          kind == L"diagnostics" ? std::regex_match(name, match, dump) : std::regex_match(name, match, journal);
      if (!owned) continue;
      const auto raw = std::stoull(match[1].str());
      if (!raw || raw > MAXDWORD) continue;
      const auto pid = static_cast<DWORD>(raw);
      const auto size = static_cast<int64_t>(it->file_size(ec));
      if (ec) { ec.clear(); continue; }
      if (!live.count(pid)) live[pid] = Active(pid);
      usage.total += size;
      if (live[pid]) continue;
      usage.cleanable += size;
      if (clean && !fs::remove(path, ec) && ec) {
        ++usage.failed;
        ec.clear();
      }
    }
    if (ec && clean) ++usage.failed;
  }
  return usage;
}
