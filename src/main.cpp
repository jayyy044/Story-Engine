#include <iostream>
#include <filesystem>

namespace fs = std::filesystem;

int main(int argc, char* argv[]) {
  if (argc < 2) {
      std::cerr << "Please provide a path\n";
      return 64;
    }

  fs::path targetPath = argv[1];

  if (fs::is_directory(targetPath)) {
    std::cout << "Path exists\n";
  } 
  else {
    std::cerr << "Valid path was not provided\n";
    return 1;
  }

  return 0;
}
