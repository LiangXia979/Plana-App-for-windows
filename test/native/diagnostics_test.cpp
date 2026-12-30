#include "runtime_diagnostics.h"
#include "recent_sessions.h"
#include "diagnostic_storage.h"
#include "exit_observer.h"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>

namespace fs = std::filesystem;

namespace {
void Require(bool condition, const char* message) {
  if (!condition) throw std::runtime_error(message);
}

std::string Read(const fs::path& path) {
  std::ifstream input(path, std::ios::binary);
  return std::string(std::istreambuf_iterator<char>(input), {});
}

LONG WINAPI PreviousFilter(EXCEPTION_POINTERS*) {
  RecordRuntimeEvent("previous-filter");
  return EXCEPTION_EXECUTE_HANDLER;
}

DWORD RunChild(const fs::path& executable, const fs::path& directory,
               const wchar_t* mode) {
  std::wstring command = L"\"" + executable.wstring() + L"\" " + mode +
                         L" \"" + directory.wstring() + L"\"";
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process = {};
  Require(CreateProcessW(nullptr, command.data(), nullptr, nullptr, FALSE, 0,
                         nullptr, nullptr, &startup, &process) != FALSE,
          "start isolated diagnostics fixture");
  const DWORD wait = WaitForSingleObject(process.hProcess, 15000);
  if (wait != WAIT_OBJECT_0) TerminateProcess(process.hProcess, 1);
  DWORD exit_code = 1;
  GetExitCodeProcess(process.hProcess, &exit_code);
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  Require(wait == WAIT_OBJECT_0, "diagnostics fixture exits without a dialog");
  return exit_code;
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
  if (argc == 2) {
    wchar_t profile[32768];
    const DWORD n = GetEnvironmentVariableW(L"PLANA_FIXTURE_OBSERVER_DIR", profile, 32768);
    if (n && n < 32768 && RunExitObserverIfRequested(argv[1], profile)) return 0;
  }
  if (argc == 3) {
    SetUnhandledExceptionFilter(PreviousFilter);
    const bool opened = InitializeRuntimeDiagnostics("fixture", argv[2]);
    const std::wstring mode = argv[1];
    if (mode == L"telemetry-only") {
      if (RuntimeDiagnosticsEnabled() || CrashDumpsEnabled() || RecentSessionsEnabled()) return 1;
      RaiseException(0xE000504C, EXCEPTION_NONCONTINUABLE, 0, nullptr);
      return 1;
    }
    if (mode == L"blocked") return opened && SetRuntimeDiagnosticsEnabled(true) ? 1 : 0;
    if (!opened) return 1;
    if (mode == L"observed-exit") {
      if (!SetEnvironmentVariableW(L"PLANA_FIXTURE_OBSERVER_DIR", argv[2]) ||
          !SetRuntimeDiagnosticsEnabled(true)) return 1;
      EnsureExitObserver();
      std::cout << CurrentSessionId() << std::endl;
      return 73;
    }
    if (mode == L"older-window-stops-last") {
      for (int i = 0; i < 6; ++i) {
        if (RunChild(argv[0], argv[2], L"finish-younger-window") != 0) return 1;
      }
      RecordRuntimeEvent("first-frame");
      TerminateProcess(GetCurrentProcess(), 73);
      return 1;
    }
    if (mode == L"finish-younger-window") {
      RecordRuntimeEvent("runner-exit");
      return 0;
    }
    if (mode == L"overlap") {
      if (RunChild(argv[0], argv[2], L"overlap-probe") != 0) return 1;
      if (PreviousSessionId().empty()) return 1;
      RecordRuntimeEvent("runner-exit");
      return 0;
    }
    if (mode == L"claim") {
      if (ClaimInterruptedSession().empty() || !ClaimInterruptedSession().empty()) return 1;
      RecordRuntimeEvent("runner-exit");
      return 0;
    }
    if (mode == L"claimed") {
      if (!ClaimInterruptedSession().empty()) return 1;
      RecordRuntimeEvent("runner-exit");
      return 0;
    }
    if (mode == L"dump-only") {
      if (RuntimeDiagnosticsEnabled() || !SetCrashDumpsEnabled(true) || !CrashDumpsEnabled()) return 1;
      RaiseException(0xE000504C, EXCEPTION_NONCONTINUABLE, 0, nullptr);
      return 1;
    }
    if (mode == L"overlap-probe") {
      if (!PreviousSessions().empty()) return 1;
      const auto active = ScanDiagnosticStorage(argv[2], true);
      if (active.total <= 0 || active.cleanable != 0 || active.failed != 0) return 1;
      RecordRuntimeEvent("runner-exit");
      return 0;
    }
    if (mode == L"live-window") {
      RecordRuntimeEvent("first-frame");
      RecordWindowState(true, false, true);
      std::cout << CurrentSessionId() << std::endl;
      std::string command;
      std::getline(std::cin, command);
      RecordRuntimeEvent("runner-exit");
      return 0;
    }
    if (mode == L"hard-exit") {
      if (!RecentSessionsEnabled() || RuntimeDiagnosticsEnabled()) return 1;
      RecordRuntimeEvent("first-frame");
      RecordWindowState(true, false, true);
      RecordWindowState(true, false, true);
      RecordWindowState(true, true, false);
      RecordWindowState(false, true, false);
      RecordWindowState(true, false, true);
      TerminateProcess(GetCurrentProcess(), 73);
      return 1;
    }
    if (mode == L"minimal-fault") {
      RaiseException(0xE000504C, EXCEPTION_NONCONTINUABLE, 0, nullptr);
      return 1;
    }
    if (mode == L"read-previous") {
      const auto last = PreviousSessionId();
      if (last.empty() || last == CurrentSessionId()) return 1;
      const auto root = fs::path(argv[2]) / L"recent-sessions";
      const auto text = Read(root / (last + ".run"));
      if (text.find("first-frame") == std::string::npos ||
          text.find("runner-exit") != std::string::npos) return 1;
      RecordRuntimeEvent("runner-exit");
      return 0;
    }
    if (mode == L"minimal-off") return SetRecentSessionsEnabled(false) ? 0 : 1;
    if (mode == L"minimal-stays-off") return RecentSessionsEnabled() ? 1 : 0;
    if (mode == L"minimal-on") {
      if (!SetRecentSessionsEnabled(true)) return 1;
      RecordRuntimeEvent("runner-exit");
      return 0;
    }
    if (mode == L"off") {
      RecordRuntimeEvent("before-opt-in");
      return RuntimeDiagnosticsEnabled() ? 1 : 0;
    }
    if (mode == L"toggle") {
      if (RuntimeDiagnosticsEnabled() || !SetRuntimeDiagnosticsEnabled(true)) return 1;
      RecordRuntimeEvent("while-enabled");
      if (!SetRuntimeDiagnosticsEnabled(false)) return 1;
      RecordRuntimeEvent("while-disabled");
      return 0;
    }
    if (mode == L"enable" && (!SetRuntimeDiagnosticsEnabled(true) || CrashDumpsEnabled() || !SetCrashDumpsEnabled(true))) return 1;
    if (!RuntimeDiagnosticsEnabled()) return 1;
    RecordRuntimeEvent("fixture-event");
    if (mode == L"crash") {
      RaiseException(0xE000504C, EXCEPTION_NONCONTINUABLE, 0, nullptr);
      return 1;
    }
    RecordRuntimeEvent("runner-exit");
    return 0;
  }
  fs::path directory;
  try {
    wchar_t temp[MAX_PATH] = {};
    Require(GetTempPathW(MAX_PATH, temp) > 0, "temporary directory");
    directory = fs::path(temp) /
        (L"plana-diagnostics-test-" + std::to_wstring(GetCurrentProcessId()) +
         L"-" + std::to_wstring(GetTickCount64()));
    Require(fs::create_directory(directory), "fresh temporary profile");
    const auto unrelated = directory / L"user-file.txt";
    std::ofstream(unrelated) << "keep";
    wchar_t executable[32768] = {};
    Require(GetModuleFileNameW(nullptr, executable, 32768) > 0, "fixture executable");
    const auto isolated = directory / "opt-in";
    const auto marker = isolated / "telemetry-v1" / "crash";
    fs::create_directories(isolated);
    std::ofstream(isolated / "session-history.disabled") << "off";
    Require(RunChild(executable, isolated, L"telemetry-only") == 0xE000504C &&
            !fs::exists(marker.parent_path()), "no telemetry before opt-in");
    fs::create_directories(marker.parent_path());
    std::ofstream(marker) << "1:v1:92";
    Require(RunChild(executable, isolated, L"telemetry-only") == 0xE000504C &&
            Read(marker) == "O:v1:92" && !fs::exists(isolated / "logs"),
            "only a fixed category survives a native crash without local logging");
    Require(RunChild(executable, directory / L"overlap", L"overlap") == 0,
            "two live instances never report one another as incomplete");
    const auto incidents = directory / L"incidents";
    Require(RunChild(executable, incidents, L"hard-exit") == 73, "interrupted launch");
    for (int i = 0; i < 6; ++i) {
      Require(RunChild(executable, incidents, L"finish-younger-window") == 0, "restart");
    }
    Require(RunChild(executable, incidents, L"claim") == 0 &&
            RunChild(executable, incidents, L"claimed") == 0, "retained incident prompts only once");
    std::ofstream(incidents / "session-history.disabled") << "off";
    Require(RunChild(executable, incidents, L"dump-only") == 0xE000504C &&
            !fs::exists(incidents / "logs"), "private dump works independently of text logs");
    bool dump_only_journal = false;
    for (const auto& file : fs::directory_iterator(incidents / "recent-sessions")) {
      if (file.path().extension() == ".run") dump_only_journal |= Read(file.path()).find("native-crash code=") != std::string::npos;
    }
    Require(dump_only_journal, "dump-only crash still has an exportable identity");
    fs::create_directories(incidents / "logs");
    auto foreign = incidents / "logs" / "my-report.zip";
    std::ofstream(foreign) << "untouched";
    const auto before = ScanDiagnosticStorage(incidents, false);
    const auto cleaned = ScanDiagnosticStorage(incidents, true);
    Require(before.cleanable > 0 && before.cleanable == cleaned.cleanable && cleaned.failed == 0 &&
            ScanDiagnosticStorage(incidents, false).total == 0 &&
            fs::exists(foreign) && fs::exists(incidents / "crash-dump.preference"),
            "cleanup removes owned, inactive diagnostics only");
    const auto staggered = directory / L"staggered";
    Require(RunChild(executable, staggered, L"older-window-stops-last") == 73 &&
            RunChild(executable, staggered, L"read-previous") == 0,
            "an older instance that stops last survives newer clean sessions");
    Require(RunChild(executable, directory, L"off") == 0, "untouched profile defaults off");
    Require(!fs::exists(directory / L"logs"), "off writes no log files");
    Require(RunChild(executable, directory, L"hard-exit") == 73, "self-terminated fixture");
    bool window_trace = false;
    for (const auto& entry : fs::directory_iterator(directory / L"recent-sessions")) {
      if (entry.path().extension() != L".window") continue;
      const auto states = Read(entry.path());
      window_trace |= std::count(states.begin(), states.end(), '\n') == 4 &&
          states.find("visible=0 minimized=1 active=0") != std::string::npos;
    }
    Require(window_trace, "visibility, minimize and restore survive termination without duplicate states");
    Require(RunChild(executable, directory, L"read-previous") == 0,
            "next launch finds the interrupted session, excluding itself");
    Require(RunChild(executable, directory, L"minimal-fault") == 0xE000504C,
            "minimal recording preserves the original fault");
    bool minimal_fault = false;
    for (const auto& f : fs::directory_iterator(directory / L"recent-sessions")) {
      if (f.path().extension() == ".run") minimal_fault |= Read(f.path()).find(
          "native-crash code=0xE000504C") != std::string::npos;
    }
    Require(minimal_fault && !fs::exists(directory / L"diagnostics"),
            "without detailed logging a native exception leaves only safe text");
    Require(RunChild(executable, directory, L"minimal-off") == 0, "turn off local history");
    Require(RunChild(executable, directory, L"minimal-stays-off") == 0, "opt-out survives restart");
    Require(RunChild(executable, directory, L"minimal-on") == 0, "resume local history");
    Require(RunChild(executable, directory, L"toggle") == 0, "toggle during a session");
    const auto first = Read(fs::directory_iterator(directory / L"logs")->path());
    Require(first.find("while-enabled") != std::string::npos &&
            first.find("while-disabled") == std::string::npos, "writes stop immediately");
    Require(RunChild(executable, directory, L"off") == 0, "disabled preference persists");
    Require(RunChild(executable, directory, L"enable") == 0, "enable for next launch");
    for (int i = 0; i < 12; ++i) {
      Require(RunChild(executable, directory, L"write") == 0, "normal log session");
    }
    Require(RunChild(executable, unrelated, L"blocked") == 0,
            "unwritable diagnostics never prevents startup");
    Require(RunChild(executable, directory, L"crash") == 0xE000504C,
            "crash retains its exception exit code");
    size_t logs = 0, dumps = 0;
    bool found_exit = false, found_crash = false;
    for (const auto& entry : fs::directory_iterator(directory / L"logs")) {
      Require(entry.path().extension() == L".log", "shareable folder contains text only");
      ++logs;
      const auto text = Read(entry.path());
      found_exit |= text.find("runner-exit") != std::string::npos;
      found_crash |= text.find("native-crash code=0xE000504C") != std::string::npos;
      Require(text.find("fixture-event") != std::string::npos, "session events persist");
      if (text.find("native-crash") != std::string::npos) {
        Require(text.find("previous-filter") != std::string::npos,
                "previous exception filter is preserved");
      }
    }
    for (const auto& entry : fs::directory_iterator(directory / L"diagnostics")) {
      if (entry.path().extension() == L".dmp") {
        ++dumps;
        Require(Read(entry.path()).substr(0, 4) == "MDMP", "valid Windows minidump signature");
      }
    }
    Require(logs == 10, "bounded retention of ten native sessions");
    size_t histories = 0;
    for (const auto& file : fs::directory_iterator(directory / L"recent-sessions")) {
      if (file.path().extension() == L".run") ++histories;
    }
    Require(histories <= 5, "bounded history with room for the current process");
    Require(dumps == 1 && found_crash, "crash log and minidump survive child exit");
    Require(found_exit, "normal exits are distinguishable from crashes");
    Require(Read(unrelated) == "keep", "unrelated files are preserved");
    fs::remove_all(directory);
    std::cout << "Native diagnostics persistence, retention and crash tests passed.\n";
    return 0;
  } catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    if (!directory.empty()) {
      std::wcerr << L"Evidence kept at " << directory.wstring() << L'\n';
    }
    return 1;
  }
}
