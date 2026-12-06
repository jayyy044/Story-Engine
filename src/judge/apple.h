#pragma once
// Apple's built-in photo scorer (Vision framework, macOS 15+). Plain C++ here;
// the Objective-C stays inside apple.mm.

#include <filesystem>
#include <optional>

struct AppleScore {
  float score = 0;       // how good the photo looks, -1 (bad) to 1 (good). Picks the best frame of a burst.
  bool utility = false;  // true for "utility" shots: receipts, screenshots, documents, empty frames
};

// Takes the file, not our decoded pixels: Vision decodes it its own way, and
// all our tests (and the blur weights) used scores from files. Given our
// pixels instead, the scores shift (2 burst frames swapped places).
// nullopt if the file can't be read or Vision fails (or macOS is older than 15).
std::optional<AppleScore> apple_score(const std::filesystem::path& path);
