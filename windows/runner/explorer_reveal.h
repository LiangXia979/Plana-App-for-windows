#ifndef RUNNER_EXPLORER_REVEAL_H_
#define RUNNER_EXPLORER_REVEAL_H_

#include <atomic>
#include <string>

// Only kNotOpened permits a second attempt with Explorer's command line.
enum class RevealResult { kNotOpened, kOpened, kMadeVisible };

// Run on a worker thread. The caller already checked this managed image path.
RevealResult RevealExplorerFile(const std::wstring& path,
                                const std::atomic<bool>& cancelled);

#endif
