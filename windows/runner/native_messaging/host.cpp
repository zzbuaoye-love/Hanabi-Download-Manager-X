#include "registration.h"
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <fcntl.h>
#include <iostream>
#include <io.h>

int wmain(int argc, wchar_t** argv) {
  if (argc == 2 && std::wstring(argv[1]) == L"--register")
    return RegisterHanabiBrowserHost() ? 0 : 1;

  _setmode(_fileno(stdin), _O_BINARY);
  _setmode(_fileno(stdout), _O_BINARY);
  uint32_t length = 0;
  if (!std::cin.read(reinterpret_cast<char*>(&length), sizeof(length)) ||
      length != sizeof("{}") - 1) return 1;
  std::string request(length, '\0');
  if (!std::cin.read(request.data(), length) || request != "{}") return 1;

  wchar_t profile[32768];
  const DWORD size = GetEnvironmentVariableW(L"USERPROFILE", profile, 32768);
  if (!size || size >= 32768) return 1;
  std::ifstream file(std::filesystem::path(profile) / L".hdmx" / L"browser-pairing.key");
  std::string key;
  if (!(file >> key) || key.size() != 44 || key.back() != '=' ||
      key.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/") != 43)
    return 1;
  const std::string reply = "\"" + key + "\"";
  length = static_cast<uint32_t>(reply.size());
  std::cout.write(reinterpret_cast<const char*>(&length), sizeof(length));
  std::cout.write(reply.data(), length);
  return std::cout.flush() ? 0 : 1;
}
