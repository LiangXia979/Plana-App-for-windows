#include "explorer_reveal.h"

#include <filesystem>
#include <iostream>

int wmain(int argc, wchar_t** argv) {
  // Only an explicit integration run with a temporary fixture may open a window.
  if (argc == 3 && std::wstring(argv[1]) == L"--interactive") {
    const auto result = RevealExplorerFile(argv[2], false);
    std::cout << (result == RevealResult::kMadeVisible ? "selected and scrolled" :
                  result == RevealResult::kOpened ? "opened only" : "failed") << '\n';
    return result == RevealResult::kMadeVisible ? 0 : 1;
  }
  if (argc != 2) return 2;
  const std::filesystem::path image(argv[1]);
  if (!std::filesystem::is_regular_file(image)) return 3;
  if (RevealExplorerFile(image.wstring(), true) != RevealResult::kNotOpened ||
      RevealExplorerFile(image.parent_path().wstring(), false) != RevealResult::kNotOpened ||
      RevealExplorerFile(image.wstring() + L".missing", false) != RevealResult::kNotOpened ||
      RevealExplorerFile(L"", false) != RevealResult::kNotOpened) return 4;
  return 0;
}
