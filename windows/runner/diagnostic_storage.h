#ifndef RUNNER_DIAGNOSTIC_STORAGE_H_
#define RUNNER_DIAGNOSTIC_STORAGE_H_

#include <cstdint>
#include <filesystem>

struct DiagnosticStorage {
  int64_t total = 0;
  int64_t cleanable = 0;
  int64_t failed = 0;
};

DiagnosticStorage ScanDiagnosticStorage(const std::filesystem::path& profile, bool clean);

#endif
