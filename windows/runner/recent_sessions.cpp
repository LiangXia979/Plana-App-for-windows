#include "recent_sessions.h"

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <chrono>
#include <cstring>
#include <fstream>
#include <vector>

namespace fs = std::filesystem;
namespace {
fs::path root, preference;
std::string session, version;
HANDLE journal = INVALID_HANDLE_VALUE;
std::atomic_bool enabled{false};
constexpr size_t keep_previous = 4;
int last_window_state = -1;

bool IsSessionId(const std::string& id) {
  const auto dash = id.find('-');
  return dash == 18 && id.size() > dash + 1 && id.size() <= dash + 11 &&
      id.find_first_not_of("0123456789") == dash &&
      id.find_first_not_of("0123456789", dash + 1) == std::string::npos;
}

void Append(const char* line) {
  DWORD written;
  WriteFile(journal, line, static_cast<DWORD>(std::strlen(line)), &written, nullptr);
  FlushFileBuffers(journal);
}

// The writer keeps its handle until process teardown, including while paused.
// Windows releases it even after power loss or TerminateProcess.
std::vector<std::string> Inactive() {
  std::vector<std::pair<fs::file_time_type, std::string>> ended;
  std::error_code ec;
  for (const auto& file : fs::directory_iterator(root, ec)) {
    const auto& path = file.path();
    if (path.extension() != ".run" || !fs::is_regular_file(file.symlink_status(ec))) continue;
    const auto id = path.stem().string();
    if (id == session || !IsSessionId(id)) continue;
    HANDLE probe = CreateFileW(path.c_str(), GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (probe != INVALID_HANDLE_VALUE) {
      // Start time misorders overlapping instances. A hard stop has no exit
      // timestamp: remember when it was first observed without a live writer.
      const auto terminal = root / (id + ".end");
      const auto discovered = root / (id + ".seen");
      auto stamp = fs::last_write_time(terminal, ec);
      if (ec) {
        HANDLE first = CreateFileW(discovered.c_str(), GENERIC_WRITE,
            FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (first != INVALID_HANDLE_VALUE) CloseHandle(first);
        stamp = fs::last_write_time(discovered, ec);
      }
      if (ec) stamp = fs::last_write_time(path, ec);
      CloseHandle(probe);
      ended.emplace_back(stamp, id);
    }
  }
  std::sort(ended.rbegin(), ended.rend());
  std::vector<std::string> ids;
  for (const auto& entry : ended) ids.push_back(entry.second);
  return ids;
}

// Reserve one of the four slots for the most recent interrupted session for a week.
void RankForRetention(std::vector<std::string>& ids) {
  if (ids.size() <= keep_previous) return;
  for (size_t i = 0; i < ids.size(); ++i) {
    std::error_code ec;
    if (fs::exists(root / (ids[i] + ".end"), ec) || ec) continue;
    const auto seen = fs::last_write_time(root / (ids[i] + ".seen"), ec);
    if (i >= keep_previous && !ec &&
        fs::file_time_type::clock::now() - seen <= std::chrono::hours(24 * 7)) {
      std::rotate(ids.begin() + keep_previous - 1, ids.begin() + i, ids.begin() + i + 1);
    }
    break;
  }
}

bool OpenJournal() {
  if (journal != INVALID_HANDLE_VALUE) return true;
  std::error_code ec;
  fs::create_directories(root, ec);
  if (ec) return false;
  journal = CreateFileW((root / (session + ".run")).c_str(), FILE_APPEND_DATA,
      FILE_SHARE_READ, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (journal == INVALID_HANDLE_VALUE) return false;
  char header[256];
  std::snprintf(header, sizeof(header), "session=%s version=%s\r\n",
                session.c_str(), version.c_str());
  Append(header);
  for (const auto* name : {"runner", "flutter_windows.dll"}) {
    auto module = GetModuleHandleW(name[0] == 'r' ? nullptr : L"flutter_windows.dll");
    if (!module) continue;
    // The mapped PE image identifies even an engine replaced on disk later.
    const auto base = reinterpret_cast<const BYTE*>(module);
    const auto dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    const auto nt = reinterpret_cast<const IMAGE_NT_HEADERS*>(base + dos->e_lfanew);
    std::snprintf(header, sizeof(header), "loaded=%s peTimestamp=%08lX imageSize=%lu\r\n",
        name, nt->FileHeader.TimeDateStamp, nt->OptionalHeader.SizeOfImage);
    Append(header);
  }
  auto ids = Inactive();
  RankForRetention(ids);
  for (size_t i = keep_previous; i < ids.size(); ++i) {
    if (!fs::remove(root / (ids[i] + ".run"), ec)) continue;
    for (const auto* ext : {".end", ".seen", ".events", ".events.1", ".identity",
                            ".exit", ".heartbeat", ".environment", ".environment.tmp", ".window", ".window.1", ".notified"}) {
      fs::remove(root / (ids[i] + ext), ec);
    }
  }
  return true;
}
}  // namespace

FILETIME SessionCreationTime() {
  FILETIME start{}, end{}, kernel{}, user{};
  GetProcessTimes(GetCurrentProcess(), &start, &end, &kernel, &user);
  return start;
}

void InitializeRecentSessions(const fs::path& profile, const char* app_version) {
  try {
    root = profile / L"recent-sessions";
    preference = profile / L"session-history.disabled";
    const auto ft = SessionCreationTime();
    const auto ticks = (static_cast<ULONGLONG>(ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
    session = std::to_string(ticks) + "-" + std::to_string(GetCurrentProcessId());
    version = app_version;
    enabled = IsSessionId(session) && !fs::exists(preference) && OpenJournal();
  } catch (...) { enabled = false; }
}

bool RecentSessionsEnabled() {
  return enabled && GetFileAttributesW(preference.c_str()) == INVALID_FILE_ATTRIBUTES &&
      GetLastError() == ERROR_FILE_NOT_FOUND;
}
std::string CurrentSessionId() { return session; }

void RecordSessionFault(const char* line) {
  if (RecentSessionsEnabled()) Append(line);
}

void RecordWindowState(bool visible, bool minimized, bool active) noexcept {
  const int state = (visible ? 1 : 0) | (minimized ? 2 : 0) | (active ? 4 : 0);
  if (state == last_window_state || !RecentSessionsEnabled()) return;
  try {
    const auto path = root / (session + ".window");
    std::error_code ec;
    const auto size = fs::file_size(path, ec);
    if (!ec && size >= 4096 &&
        !MoveFileExW(path.c_str(), (root / (session + ".window.1")).c_str(),
                     MOVEFILE_REPLACE_EXISTING)) return;
    // Separate from the runner journal so frequent focus changes never crowd
    // out engine startup, close requests or crash evidence.
    std::ofstream out(path, std::ios::binary | std::ios::app);
    SYSTEMTIME now{};
    GetSystemTime(&now);
    char line[128];
    std::snprintf(line, sizeof(line), "%04u-%02u-%02uT%02u:%02u:%02u.%03uZ visible=%d minimized=%d active=%d\r\n",
        now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond,
        now.wMilliseconds, visible, minimized, active);
    if (out << line << std::flush) last_window_state = state;
  } catch (...) { /* Window messages must still reach Flutter. */ }
}

bool SetRecentSessionsEnabled(bool value) {
  try {
    if (preference.empty() || !IsSessionId(session)) return false;
    if (value) {
      if (!OpenJournal()) return false;
      fs::remove(preference);
      fs::remove(root / (session + ".end"));
      enabled = true;
      last_window_state = -1;
      RecordSessionEvent("recording-resumed", 0);
    } else {
      fs::create_directories(preference.parent_path());
      std::ofstream marker(preference, std::ios::binary);
      if (!marker) return false;
      if (enabled) {
        RecordSessionEvent("recording-paused", 0);
        std::ofstream(root / (session + ".end")) << "recording-paused";
      }
      enabled = false;
    }
    return true;
  } catch (...) { return false; }
}

std::vector<std::string> PreviousSessions() {
  try {
    if (root.empty()) return {};
    auto ids = Inactive();
    RankForRetention(ids);
    if (ids.size() > keep_previous) ids.resize(keep_previous);
    return ids;
  } catch (...) { return {}; }
}

std::string PreviousSessionId() {
  const auto ids = PreviousSessions();
  for (const auto& id : ids) {
    std::error_code ec;
    if (!fs::exists(root / (id + ".end"), ec) && !ec) return id;
  }
  return ids.empty() ? std::string() : ids.front();
}

std::string ClaimInterruptedSession() {
  if (!RecentSessionsEnabled()) return {};
  for (const auto& id : PreviousSessions()) {
    std::error_code ec;
    if (fs::exists(root / (id + ".end"), ec) || ec) continue;
    const auto seen = fs::last_write_time(root / (id + ".seen"), ec);
    if (ec || fs::file_time_type::clock::now() - seen > std::chrono::hours(24 * 7)) return {};
    HANDLE marker = CreateFileW((root / (id + ".notified")).c_str(), GENERIC_WRITE,
        FILE_SHARE_READ, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (marker == INVALID_HANDLE_VALUE) return {};
    CloseHandle(marker);
    return id;
  }
  return {};
}

void RecordSessionEvent(const char* event, DWORD error) {
  if (!enabled) return;
  const bool clean = std::strcmp(event, "runner-exit") == 0 && error == 0;
  if (!RecentSessionsEnabled()) {
    if (clean) {
      try { std::ofstream(root / (session + ".end")) << "recording-paused"; } catch (...) {}
    }
    return;
  }
  LARGE_INTEGER size{};
  if (GetFileSizeEx(journal, &size) && size.QuadPart >= 16384 && !clean) return;
  SYSTEMTIME now{};
  GetSystemTime(&now);
  char line[256];
  std::snprintf(line, sizeof(line), "%04u-%02u-%02uT%02u:%02u:%02u.%03uZ %s error=%lu\r\n",
      now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond,
      now.wMilliseconds, event, error);
  Append(line);
  if (clean) {
    try { std::ofstream(root / (session + ".end")) << "normal-exit"; } catch (...) {}
  }
}
