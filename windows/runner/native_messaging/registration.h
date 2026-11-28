#include <windows.h>
#include <filesystem>
#include <string>

// Register the manifests next to this build, including when a portable copy moves.
inline bool RegisterHanabiBrowserHost() {
  wchar_t executable[32768];
  const DWORD size = GetModuleFileNameW(nullptr, executable, 32768);
  if (!size || size >= 32768) return false;
  const auto directory = std::filesystem::path(executable).parent_path();
  struct Registration { const wchar_t* vendor; const wchar_t* manifest; };
  const Registration registrations[] = {
      {L"Mozilla", L"hanabi-firefox.json"},
      {L"Google\\Chrome", L"hanabi-chromium.json"},
      {L"Microsoft\\Edge", L"hanabi-chromium.json"},
  };
  bool success = true;
  for (const auto& entry : registrations) {
    const auto path = (directory / entry.manifest).wstring();
    const auto subkey = std::wstring(L"Software\\") + entry.vendor +
        L"\\NativeMessagingHosts\\dev.zzbuaoye.hanabi";
    if (RegSetKeyValueW(HKEY_CURRENT_USER, subkey.c_str(), nullptr, REG_SZ,
                        path.c_str(), static_cast<DWORD>((path.size() + 1) * sizeof(wchar_t))) != ERROR_SUCCESS)
      success = false;
  }
  return success;
}
