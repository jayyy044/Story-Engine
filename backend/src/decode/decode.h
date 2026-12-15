#pragma once
// Turns a photo file (JPEG, HEIC or PNG) into small, upright pixels.
// macOS/iOS only: uses Apple ImageIO. Apple types never leave decode.cpp.

#include <cstdint>
#include <filesystem>
#include <optional>
#include <vector>
#include <string>

struct Image {
  int w = 0, h = 0;
  std::vector<uint8_t> px;  // w * h * 4 bytes, row by row: R, G, B, unused
  double time = -1;         // capture time, seconds since 1970 with fraction; -1 if unknown
  std::string model = "";   // "DSC-T100", "" if unknown
  std::string make = "";    // "SONY", "" if unknown
};

// Loads the photo at `path`, shrunk so its long side is at most `max_side`
// pixels and turned upright. Returns nullopt if the file can't be decoded.
std::optional<Image> load_small(const std::filesystem::path& path, int max_side);
