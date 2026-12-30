#include "runtime_diagnostics.h"
#include "recent_sessions.h"

#include <dbghelp.h>
#include <shlobj.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <regex>
#include <vector>

namespace {
std::filesystem::path profile;
std::string app_version;
volatile LONG recording = 0;
volatile LONG capture_dump = 0;
HANDLE log_file = INVALID_HANDLE_VALUE;
wchar_t dump_path[32768] = {};
wchar_t crash_journal[32768] = {};
wchar_t telemetry_marker[32768] = {};
LONG marking_telemetry = 0;
LONG handling_crash = 0;
HMODULE dbghelp_module = nullptr;
using DumpWriter = decltype(&MiniDumpWriteDump);
DumpWriter dump_writer = nullptr;
LPTOP_LEVEL_EXCEPTION_FILTER previous_filter = nullptr;

void WriteLog(const char* message) {
  if (!RuntimeDiagnosticsEnabled()) return;
  DWORD written = 0;
  WriteFile(log_file, message, static_cast<DWORD>(std::strlen(message)),
            &written, nullptr);
  FlushFileBuffers(log_file);
}

// No allocation, log parsing, network or file creation on the faulting thread.
// The Dart opt-in file starts with "1:v1:". Replace only that first byte.
void MarkTelemetryCrash(const EXCEPTION_POINTERS* exception) {
  if (!telemetry_marker[0] ||
      InterlockedCompareExchange(&marking_telemetry, 1, 0) != 0) return;
  HANDLE file = CreateFileW(telemetry_marker, GENERIC_READ | GENERIC_WRITE,
      FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
      FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  char prefix[5] = {};
  DWORD size = 0;
  if (ReadFile(file, prefix, 5, &size, nullptr) && size == 5 &&
      std::memcmp(prefix, "1:v1:", 5) == 0 &&
      SetFilePointer(file, 0, nullptr, FILE_BEGIN) == 0) {
    const auto* record = exception ? exception->ExceptionRecord : nullptr;
    const DWORD code = record ? record->ExceptionCode : 0;
    const char kind = code == EXCEPTION_ACCESS_VIOLATION ? 'A'
                    : code == EXCEPTION_STACK_OVERFLOW ? 'S'
                    : code == 0xC0000017u ? 'M' : 'O';
    WriteFile(file, &kind, 1, &size, nullptr);
  }
  CloseHandle(file);
}

LONG WINAPI RecordCrash(EXCEPTION_POINTERS* exception) {
  MarkTelemetryCrash(exception);
  if ((RecentSessionsEnabled() || RuntimeDiagnosticsEnabled() || CrashDumpsEnabled()) &&
      InterlockedCompareExchange(&handling_crash, 1, 0) == 0) {
    const auto* record = exception ? exception->ExceptionRecord : nullptr;
    char line[1024];
    HMODULE fault_module = nullptr;
    wchar_t module_path[MAX_PATH] = {};
    const void* address = record ? record->ExceptionAddress : nullptr;
    if (address && GetModuleHandleExW(
                       GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                           GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                       reinterpret_cast<LPCWSTR>(address), &fault_module)) {
      GetModuleFileNameW(fault_module, module_path, MAX_PATH);
    }
    const wchar_t* module_name = std::wcsrchr(module_path, L'\\');
    module_name = module_name ? module_name + 1 : module_path;
    std::snprintf(line, sizeof(line),
                  "native-crash code=0x%08lX address=%p module=%ls offset=0x%llX\r\n",
                  record ? record->ExceptionCode : DWORD{0}, address, module_name,
                  static_cast<unsigned long long>(
                      reinterpret_cast<ULONG_PTR>(address) -
                      reinterpret_cast<ULONG_PTR>(fault_module)));
    RecordSessionFault(line);
    if (CrashDumpsEnabled() && !RecentSessionsEnabled() && crash_journal[0]) {
      // A dump-only opt-in still needs a session identity in the report picker.
      HANDLE minimal = CreateFileW(crash_journal, FILE_APPEND_DATA, FILE_SHARE_READ,
          nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
      if (minimal != INVALID_HANDLE_VALUE) {
        DWORD written;
        WriteFile(minimal, line, static_cast<DWORD>(std::strlen(line)), &written, nullptr);
        CloseHandle(minimal);
      }
    }
    WriteLog(line);
    if (CrashDumpsEnabled() && dump_writer && dump_path[0]) {
      HANDLE dump = CreateFileW(dump_path, GENERIC_WRITE, 0, nullptr,
                                CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
      if (dump != INVALID_HANDLE_VALUE) {
        MINIDUMP_EXCEPTION_INFORMATION info = {};
        info.ThreadId = GetCurrentThreadId();
        info.ExceptionPointers = exception;
        const BOOL saved = dump_writer(
            GetCurrentProcess(), GetCurrentProcessId(), dump, MiniDumpNormal,
            exception ? &info : nullptr, nullptr, nullptr);
        const DWORD error = saved ? 0 : GetLastError();
        FlushFileBuffers(dump);
        CloseHandle(dump);
        std::snprintf(line, sizeof(line), "minidump saved=%d error=%lu\r\n",
                      saved ? 1 : 0, error);
        WriteLog(line);
        if (!saved) DeleteFileW(dump_path);
      }
    }
  }
  // Preserve Windows reporting and the previous handler, if one exists.
  return previous_filter ? previous_filter(exception) : EXCEPTION_CONTINUE_SEARCH;
}

void TrimReports(const std::filesystem::path& directory, const wchar_t* extension,
                 size_t keep) {
  const auto attr = GetFileAttributesW(directory.c_str());
  if (attr == INVALID_FILE_ATTRIBUTES || (attr & FILE_ATTRIBUTE_REPARSE_POINT)) return;
  static const std::wregex owned(LR"(^native-[0-9]{8}-[0-9]{6}-[0-9]{3}-[0-9]{1,10}\.(log|dmp)$)");
  std::vector<std::filesystem::path> reports;
  std::error_code error;
  for (const auto& entry : std::filesystem::directory_iterator(directory, error)) {
    if (entry.path().extension() == extension && std::regex_match(entry.path().filename().wstring(), owned) &&
        std::filesystem::is_regular_file(entry.symlink_status(error))) {
      reports.push_back(entry.path());
    }
  }
  std::sort(reports.begin(), reports.end());
  for (size_t i = 0; i + keep < reports.size(); ++i) {
    std::filesystem::remove(reports[i], error);
  }
}

std::filesystem::path PreferencePath() {
  return profile / L"write-diagnostic-logs.enabled";
}

// Keep the handle valid until process exit. A fault can arrive on another
// thread while the UI toggles recording; the exception filter never takes a lock.
bool PrepareLog() {
  if (log_file == INVALID_HANDLE_VALUE) {
    const std::filesystem::path directory(RuntimeLogDirectory());
    std::error_code error;
    std::filesystem::create_directories(directory, error);
    if (error) return false;
    TrimReports(directory, L".log", 9);
    SYSTEMTIME now = {};
    const auto started = SessionCreationTime();
    FileTimeToSystemTime(&started, &now);
    wchar_t name[100];
    std::swprintf(name, 100, L"native-%04u%02u%02u-%02u%02u%02u-%03u-%lu",
                   now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute,
                   now.wSecond, now.wMilliseconds, GetCurrentProcessId());
    const auto stem = directory / name;
    const auto log_path = stem.wstring() + L".log";
    log_file = CreateFileW(log_path.c_str(), FILE_APPEND_DATA,
                          FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                          CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (log_file == INVALID_HANDLE_VALUE) return false;

  }
  return true;
}

bool PrepareDump() {
  if (dump_writer && dump_path[0]) return true;
  SYSTEMTIME now{};
  const auto started = SessionCreationTime();
  if (!FileTimeToSystemTime(&started, &now)) return false;
  wchar_t name[100];
  std::swprintf(name, std::size(name), L"native-%04u%02u%02u-%02u%02u%02u-%03u-%lu.dmp",
                now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute,
                now.wSecond, now.wMilliseconds, GetCurrentProcessId());
  const auto directory = profile / L"diagnostics";
  std::error_code error;
  std::filesystem::create_directories(directory, error);
  if (error) return false;
  const auto history = profile / L"recent-sessions";
  std::filesystem::create_directories(history, error);
  if (error) return false;
  const auto journal = (history / (CurrentSessionId() + ".run")).wstring();
  if (journal.size() >= std::size(crash_journal)) return false;
  std::copy(journal.begin(), journal.end(), crash_journal);
  crash_journal[journal.size()] = L'\0';
  const auto path = (directory / name).wstring();
  if (path.size() >= std::size(dump_path)) return false;
  if (!dbghelp_module) dbghelp_module = LoadLibraryExW(L"dbghelp.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!dbghelp_module) return false;
  const auto address = GetProcAddress(dbghelp_module, "MiniDumpWriteDump");
  if (!address) return false;
  static_assert(sizeof(address) == sizeof(dump_writer));
  std::memcpy(&dump_writer, &address, sizeof(dump_writer));
  std::copy(path.begin(), path.end(), dump_path);
  dump_path[path.size()] = L'\0';
  return true;
}

void StartRecording() {
  InterlockedExchange(&recording, 1);
  char line[256];
  std::snprintf(line, sizeof(line), "session-start version=%s pid=%lu\r\n",
                app_version.c_str(), GetCurrentProcessId());
  WriteLog(line);
}
}  // namespace

std::wstring DefaultDiagnosticsProfile() {
  PWSTR local = nullptr;
  const auto status = SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_DEFAULT, nullptr, &local);
  std::filesystem::path result;
  if (SUCCEEDED(status) && local) result = std::filesystem::path(local) / L"Plana app for windows";
  CoTaskMemFree(local);
  return result.wstring();
}

std::wstring RuntimeLogDirectory() {
  return profile.empty() ? std::wstring() : (profile / L"logs").wstring();
}

bool RuntimeDiagnosticsEnabled() {
  return InterlockedCompareExchange(&recording, 0, 0) != 0;
}

bool CrashDumpsEnabled() {
  return InterlockedCompareExchange(&capture_dump, 0, 0) != 0;
}

bool SetCrashDumpsEnabled(bool value) {
  try {
    if (profile.empty() || (value && !PrepareDump())) return false;
    std::filesystem::create_directories(profile);
    const auto marker = profile / L"crash-dump.preference";
    const auto pending = profile / (L"crash-dump-" + std::to_wstring(GetCurrentProcessId()) + L".tmp");
    {
      std::ofstream out(pending, std::ios::binary | std::ios::trunc);
      out << (value ? '1' : '0');
      out.close();
      if (!out) return false;
    }
    if (!MoveFileExW(pending.c_str(), marker.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) return false;
    InterlockedExchange(&capture_dump, value ? 1 : 0);
    return true;
  } catch (...) { return false; }
}

bool InitializeRuntimeDiagnostics(const char* version, const std::wstring& profile_override) {
  try {
    app_version = version;
    profile = profile_override;
    if (profile.empty()) {
      profile = DefaultDiagnosticsProfile();
      if (profile.empty()) return false;
    }
    InitializeRecentSessions(profile, version);
    // Migrate the former opt-in, then keep native dumps independent of text logging.
    const auto marker = profile / L"crash-dump.preference";
    if (std::filesystem::exists(marker)) {
      if (std::ifstream(marker).get() == '1' && PrepareDump()) InterlockedExchange(&capture_dump, 1);
    } else if (std::filesystem::is_regular_file(PreferencePath())) {
      SetCrashDumpsEnabled(true);
    }
    TrimReports(profile / L"diagnostics", L".dmp", 2);
    const auto opt_in = profile / L"telemetry-v1" / L"crash";
    if (opt_in.native().size() < std::size(telemetry_marker)) {
      std::copy_n(opt_in.c_str(), opt_in.native().size() + 1, telemetry_marker);
    }
    previous_filter = SetUnhandledExceptionFilter(RecordCrash);
    if (std::filesystem::is_regular_file(PreferencePath())) {
      if (!PrepareLog()) return false;
      StartRecording();
    }
    return true;
  } catch (...) {
    // Diagnostics must not make application startup fail.
    return false;
  }
}

bool SetRuntimeDiagnosticsEnabled(bool enabled) {
  try {
    if (profile.empty()) return false;
    if (enabled) {
      if (!std::filesystem::exists(profile / L"crash-dump.preference") &&
          !SetCrashDumpsEnabled(false)) return false;
      if (!PrepareLog()) return false;
      HANDLE marker = CreateFileW(PreferencePath().c_str(), GENERIC_WRITE,
                                  FILE_SHARE_READ, nullptr, OPEN_ALWAYS,
                                  FILE_ATTRIBUTE_NORMAL, nullptr);
      if (marker == INVALID_HANDLE_VALUE) return false;
      CloseHandle(marker);
      if (!RuntimeDiagnosticsEnabled()) StartRecording();
    } else {
      if (!DeleteFileW(PreferencePath().c_str())) {
        const DWORD error = GetLastError();
        if (error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND) return false;
      }
      if (RuntimeDiagnosticsEnabled()) RecordRuntimeEvent("recording-stopped");
      InterlockedExchange(&recording, 0);
    }
    return true;
  } catch (...) {
    return false;
  }
}

void RecordRuntimeEvent(const char* event, DWORD error) {
  RecordSessionEvent(event, error);
  if (!RuntimeDiagnosticsEnabled()) return;
  SYSTEMTIME now = {};
  GetSystemTime(&now);
  char line[512];
  std::snprintf(line, sizeof(line), "%02u:%02u:%02u.%03uZ %s error=%lu\r\n",
                now.wHour, now.wMinute, now.wSecond, now.wMilliseconds, event,
                error);
  WriteLog(line);
}
