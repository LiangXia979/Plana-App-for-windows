#include "exit_observer.h"

#include <windows.h>
#include <cstdint>
#include <cstdio>
#include <cwchar>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

#include "recent_sessions.h"
#include "runtime_diagnostics.h"

namespace {
constexpr wchar_t prefix[] = L"--plana-observe-exit=";
HANDLE observer = nullptr;

// The inherited handle identifies the original process even if Windows reuses
// its PID or the process exits before the observer is scheduled.
void Observe(HANDLE parent, const wchar_t* profile_override) {
  FILETIME start{}, end{}, kernel{}, user{};
  const DWORD pid = GetProcessId(parent);
  if (!pid || pid == GetCurrentProcessId() ||
      !GetProcessTimes(parent, &start, &end, &kernel, &user)) return;
  const auto ticks = (static_cast<ULONGLONG>(start.dwHighDateTime) << 32) | start.dwLowDateTime;
  const auto id = std::to_wstring(ticks) + L"-" + std::to_wstring(pid);
  const std::filesystem::path profile(profile_override ? std::wstring(profile_override) : DefaultDiagnosticsProfile());
  if (profile.empty()) return;
  const auto journal = profile / L"recent-sessions" / id;
  auto recording = [&]() {
    return std::filesystem::is_regular_file(journal.wstring() + L".run") &&
        std::filesystem::is_regular_file(profile / L"write-diagnostic-logs.enabled") &&
        !std::filesystem::exists(profile / L"session-history.disabled");
  };
  if (!recording()) return;
  if (WaitForSingleObject(parent, INFINITE) != WAIT_OBJECT_0 || !recording()) return;
  DWORD status;
  if (!GetExitCodeProcess(parent, &status) ||
      !GetProcessTimes(parent, &start, &end, &kernel, &user)) return;
  SYSTEMTIME utc{};
  if (!FileTimeToSystemTime(&end, &utc)) return;
  char line[96];
  std::snprintf(line, sizeof(line), "%04u-%02u-%02uT%02u:%02u:%02u.%03uZ 0x%08lX",
      utc.wYear, utc.wMonth, utc.wDay, utc.wHour, utc.wMinute, utc.wSecond,
      utc.wMilliseconds, status);
  std::ofstream(std::filesystem::path(journal.wstring() + L".exit"), std::ios::binary) << line;
}
}  // namespace

bool RunExitObserverIfRequested(const wchar_t* arguments, const wchar_t* profile_override) {
  const std::wstring args(arguments ? arguments : L"");
  if (args.rfind(prefix, 0) != 0) return false;
  const auto number = args.substr(std::wcslen(prefix));
  if (number.empty() || number.size() > 20 ||
      number.find_first_not_of(L"0123456789") != std::wstring::npos) return true;
  try {
    HANDLE parent = reinterpret_cast<HANDLE>(static_cast<uintptr_t>(std::stoull(number)));
    DWORD flags = 0;
    if (!GetHandleInformation(parent, &flags) || !(flags & HANDLE_FLAG_INHERIT)) return true;
    Observe(parent, profile_override);
    CloseHandle(parent);
  } catch (...) { /* Optional diagnostics must never open the application UI. */ }
  return true;
}

void EnsureExitObserver() {
  if (!RecentSessionsEnabled() || !RuntimeDiagnosticsEnabled()) return;
  if (observer && WaitForSingleObject(observer, 0) == WAIT_TIMEOUT) return;
  if (observer) { CloseHandle(observer); observer = nullptr; }
  wchar_t exe[32768];
  const DWORD length = GetModuleFileNameW(nullptr, exe, 32768);
  if (!length || length >= 32768) {
    RecordRuntimeEvent("exit-observer-start-failed", GetLastError());
    return;
  }

  SIZE_T size = 0;
  InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
  if (!size) {
    RecordRuntimeEvent("exit-observer-start-failed", GetLastError());
    return;
  }
  std::vector<BYTE> buffer(size);
  STARTUPINFOEXW startup{};
  startup.StartupInfo.cb = sizeof(startup);
  startup.lpAttributeList = reinterpret_cast<PPROC_THREAD_ATTRIBUTE_LIST>(buffer.data());
  if (!InitializeProcThreadAttributeList(startup.lpAttributeList, 1, 0, &size)) {
    RecordRuntimeEvent("exit-observer-start-failed", GetLastError());
    return;
  }
  HANDLE parent = nullptr;
  if (DuplicateHandle(GetCurrentProcess(), GetCurrentProcess(), GetCurrentProcess(),
          &parent, SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, TRUE, 0)) {
    if (UpdateProcThreadAttribute(startup.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
            &parent, sizeof(parent), nullptr, nullptr)) {
      std::wstring cmd = L"\"" + std::wstring(exe) + L"\" " + prefix +
          std::to_wstring(reinterpret_cast<uintptr_t>(parent));
      PROCESS_INFORMATION process{};
      if (CreateProcessW(exe, cmd.data(), nullptr, nullptr, TRUE,
              EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW, nullptr, nullptr,
              &startup.StartupInfo, &process)) {
        observer = process.hProcess;
        CloseHandle(process.hThread);
        RecordRuntimeEvent("exit-observer-started");
      } else {
        RecordRuntimeEvent("exit-observer-start-failed", GetLastError());
      }
    } else {
      RecordRuntimeEvent("exit-observer-start-failed", GetLastError());
    }
    CloseHandle(parent);
  } else {
    RecordRuntimeEvent("exit-observer-start-failed", GetLastError());
  }
  DeleteProcThreadAttributeList(startup.lpAttributeList);
}
