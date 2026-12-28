#define STRICT_TYPED_ITEMIDS
#include "explorer_reveal.h"

#include <windows.h>
#include <exdisp.h>
#include <shlobj.h>
#include <shlguid.h>
#include <wrl/client.h>

#include <memory>

namespace {
using Microsoft::WRL::ComPtr;
using Pidl = std::unique_ptr<ITEMIDLIST_ABSOLUTE, decltype(&CoTaskMemFree)>;

// Do not retarget the selection if the user has clicked another item, changed
// tabs or started a multi-selection during the Explorer layout pass.
bool StillSelected(IShellView* view, PCIDLIST_ABSOLUTE target) {
  HWND window = nullptr;
  if (FAILED(view->GetWindow(&window)) || !IsWindowVisible(window) ||
      IsIconic(GetAncestor(window, GA_ROOT))) return false;
  ComPtr<IFolderView2> folder;
  ComPtr<IPersistFolder2> current;
  PIDLIST_ABSOLUTE parent = nullptr;
  if (FAILED(view->QueryInterface(IID_PPV_ARGS(&folder))) ||
      FAILED(folder->GetFolder(IID_PPV_ARGS(&current))) ||
      FAILED(current->GetCurFolder(&parent))) return false;
  Pidl owner(parent, CoTaskMemFree);
  if (!parent || !ILIsParent(parent, target, TRUE)) return false;

  ComPtr<IShellItemArray> selection;
  ComPtr<IShellItem> item;
  DWORD count = 0;
  PIDLIST_ABSOLUTE selected = nullptr;
  if (folder->GetSelection(FALSE, &selection) != S_OK || !selection ||
      FAILED(selection->GetCount(&count)) || count != 1 ||
      FAILED(selection->GetItemAt(0, &item)) ||
      FAILED(SHGetIDListFromObject(item.Get(), &selected))) return false;
  Pidl selected_owner(selected, CoTaskMemFree);
  return selected && ILIsEqual(selected, target);
}

ComPtr<IShellView> FindActiveView(IShellWindows* windows,
                                  PCIDLIST_ABSOLUTE target) {
  long count = 0;
  if (FAILED(windows->get_Count(&count))) return {};
  for (long i = 0; i < count; ++i) {
    VARIANT index{};
    index.vt = VT_I4;
    index.lVal = i;
    ComPtr<IDispatch> dispatch;
    ComPtr<IServiceProvider> services;
    ComPtr<IShellBrowser> browser;
    ComPtr<IShellView> view;
    if (windows->Item(index, &dispatch) != S_OK || !dispatch ||
        FAILED(dispatch.As(&services)) ||
        FAILED(services->QueryService(SID_STopLevelBrowser,
                                      IID_PPV_ARGS(&browser))) ||
        FAILED(browser->QueryActiveShellView(&view)) || !view) continue;
    if (StillSelected(view.Get(), target)) return view;
  }
  return {};
}

RevealResult OpenAndScroll(const std::wstring& path,
                           const std::atomic<bool>& cancelled) {
  if (cancelled.load() || path.empty() || path.find(L'\0') != std::wstring::npos)
    return RevealResult::kNotOpened;
  const DWORD attributes = GetFileAttributesW(path.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES ||
      (attributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)))
    return RevealResult::kNotOpened;
  PIDLIST_ABSOLUTE raw = nullptr;
  if (FAILED(SHParseDisplayName(path.c_str(), nullptr, &raw, 0, nullptr)))
    return RevealResult::kNotOpened;
  Pidl target(raw, CoTaskMemFree);
  if (!target || cancelled.load() ||
      FAILED(SHOpenFolderAndSelectItems(target.get(), 0, nullptr, 0)))
    return RevealResult::kNotOpened;

  // A new window may restore its scroll offset *after* selecting the file.
  // Ask only the matching view to reveal the selection again after layout.
  // The shell may be unavailable in a third-party file manager. Never reopen.
  ComPtr<IShellWindows> windows;
  if (FAILED(CoCreateInstance(CLSID_ShellWindows, nullptr, CLSCTX_LOCAL_SERVER,
                              IID_PPV_ARGS(&windows)))) return RevealResult::kOpened;
  constexpr SVSIF flags = SVSI_SELECT | SVSI_ENSUREVISIBLE | SVSI_NOTAKEFOCUS;
  const auto child = ILFindLastID(target.get());
  const auto deadline = GetTickCount64() + 2200;
  for (DWORD delay : {60u, 100u, 160u, 240u, 360u, 480u, 600u}) {
    Sleep(delay);
    if (cancelled.load() || GetTickCount64() > deadline) break;
    auto view = FindActiveView(windows.Get(), target.get());
    if (!view) continue;
    if (cancelled.load()) break;
    bool scrolled = SUCCEEDED(view->SelectItem(child, flags));
    Sleep(300);
    if (!cancelled.load() && StillSelected(view.Get(), target.get())) {
      scrolled = SUCCEEDED(view->SelectItem(child, flags)) || scrolled;
    }
    return scrolled ? RevealResult::kMadeVisible : RevealResult::kOpened;
  }
  return RevealResult::kOpened;
}
}  // namespace

RevealResult RevealExplorerFile(const std::wstring& path,
                                const std::atomic<bool>& cancelled) {
  if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED |
                                        COINIT_DISABLE_OLE1DDE)))
    return RevealResult::kNotOpened;
  const auto result = OpenAndScroll(path, cancelled);
  CoUninitialize();
  return result;
}
