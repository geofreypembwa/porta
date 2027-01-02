#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>
// Needs windows.h first.
#include <shellapi.h>

#include <string>

#include "utils.h"

// One PORTA at a time: two would write the same saved lists. A later start
// hands its files to the one running, which passes them to Dart on the
// porta/launch channel, and leaves.

// PORTA's own window class, so that no other Flutter app is mistaken for it.
constexpr const wchar_t kPortaWindowClass[] = L"PORTA_WINDOW";

// Marks a WM_COPYDATA message as a list of files to open.
constexpr ULONG_PTR kOpenFilesMessage = 0x504F5254;

// Any program of the same user can send the message, so its size is limited.
constexpr DWORD kMaxOpenFilesBytes = 64 * 1024;

// The command line as NUL-ended UTF-8 strings. A path that exists is made
// absolute: the running copy is in another folder.
inline std::string FilesToHandOver() {
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  std::string files;
  if (argv == nullptr) {
    return files;
  }
  for (int i = 1; i < argc; ++i) {
    std::wstring path = argv[i];
    if (::GetFileAttributesW(argv[i]) != INVALID_FILE_ATTRIBUTES) {
      std::wstring full(32768, L'\0');
      const DWORD length = ::GetFullPathNameW(
          argv[i], static_cast<DWORD>(full.size()), full.data(), nullptr);
      if (length > 0 && length < full.size()) {
        full.resize(length);
        path = full;
      }
    }
    files += Utf8FromUtf16(path.c_str());
    files.push_back('\0');
  }
  ::LocalFree(argv);
  return files;
}

// Brings the running PORTA forward and gives it this start's files. False when
// it has no window, so that this start goes on as usual.
inline bool HandToRunningInstance() {
  HWND window = nullptr;
  // The first PORTA may still be starting.
  for (int tries = 0; tries < 50 && window == nullptr; ++tries) {
    window = ::FindWindowW(kPortaWindowClass, nullptr);
    if (window == nullptr) {
      ::Sleep(100);
    }
  }
  if (window == nullptr) {
    return false;
  }
  // Only the program the user just started may bring a window forward.
  DWORD process = 0;
  ::GetWindowThreadProcessId(window, &process);
  ::AllowSetForegroundWindow(process);
  if (::IsIconic(window)) {
    ::ShowWindow(window, SW_RESTORE);
  }
  ::SetForegroundWindow(window);

  std::string files = FilesToHandOver();
  if (!files.empty() && files.size() <= kMaxOpenFilesBytes) {
    COPYDATASTRUCT data = {};
    data.dwData = kOpenFilesMessage;
    data.cbData = static_cast<DWORD>(files.size());
    data.lpData = files.data();
    DWORD_PTR result = 0;
    ::SendMessageTimeoutW(window, WM_COPYDATA, 0,
                          reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG,
                          5000, &result);
  }
  return true;
}

#endif  // RUNNER_SINGLE_INSTANCE_H_
