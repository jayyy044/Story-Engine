#include <iostream>
#include <filesystem>
#include <fstream>
#include <optional>
#include <cstring>

namespace fs = std::filesystem;

bool create_story_folder(const fs::path& dir_path);
std::optional<std::ofstream> create_photo_tracker(const fs::path& file_path);
bool process_images(std::ofstream& photos_file, const fs::path& dir_path);

int main(int argc, char* argv[]) {
  if (argc < 2) {
      std::cerr << "Please provide a path\n";
      return 1;
  }

  fs::path target_path = argv[1];
  if (!fs::is_directory(target_path)) { std::cerr << "Valid path was not provided\n"; return 1;} 

  fs::path story_path = target_path / ".story";
  if (!create_story_folder(story_path)) { return 1; }

  fs::path photos_path = story_path / "photos.jsonl";
  auto photos_file = create_photo_tracker(photos_path);
  if (!photos_file) { return 1;}

  if (!process_images(*photos_file, target_path)) return 1;




  
  
  return 0;
}

bool create_story_folder(const fs::path& dir_path) {
  std::error_code ec;

  bool created = fs::create_directory(dir_path, ec);

  if (ec) {
      std::cerr << "Error creating directory: " << ec.message()
                << " (Code: " << ec.value() << ")\n";
      return false;
  }

  if (!created && !fs::is_directory(dir_path, ec)) {
    std::cerr << "Error: A non-directory file already exists at " << dir_path << "\n";
    return false;
  }

  return true;
}

std::optional<std::ofstream> create_photo_tracker(const fs::path& file_path){

  std::ofstream file(file_path);
  if (!file.is_open()) {
      std::cerr << "Error: Could not create file at " << file_path << "\n";
      return std::nullopt;
  }

  // 3. Hand ownership of the open file to the caller
  return file; 

}

bool process_images(std::ofstream& photos_file, const fs::path& dir_path) {
  fs::directory_iterator it(dir_path);

  for (const auto& entry : it) {
    if (entry.is_regular_file()) {
      std::ifstream file(entry.path(), std::ios::binary);
      if (!file){
        photos_file << R"({"file": ")" << entry.path().filename().string()
                    << R"(", "type": "SKIP"})" << "\n";
        continue;
      }

      unsigned char bytes[12] = {0};
      file.read(reinterpret_cast<char*>(bytes), 12);
      std::string type = "SKIP";

      // Only check headers if we actually read at least 12 bytes
      if (file.gcount() >= 12) {
        if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
          type = "JPEG";
        } else if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) {
          type = "PNG";
        } else if (std::memcmp(bytes + 4, "ftypheic", 8) == 0 || std::memcmp(bytes + 4, "ftypheix", 8) == 0) {
          type = "HEIC";
        }
      }

      photos_file << R"({"file": ")" << entry.path().filename().string()
                  << R"(", "type": ")" << type << R"("})" << "\n";

    } 
  }
  return true;
}
