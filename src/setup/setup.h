#pragma once
// Everything that happens before the real work: make <folder>/.story/,
// open .story/photos.jsonl, and list every file in the folder with its type.

#include <cstddef>
#include <filesystem>
#include <fstream>
#include <optional>

// Creates dir_path if it's missing. Returns false (and says why on stderr) if
// it can't, or if a file that isn't a folder already has that name.
bool create_story_folder(const std::filesystem::path& dir_path);

// Opens file_path for writing, replacing any old contents. nullopt on failure.
std::optional<std::ofstream> create_photo_tracker(const std::filesystem::path& file_path);

// Writes one line per file in dir_path to photos_file:
//   {"file": "<name>", "type": "JPEG" | "PNG" | "HEIC", "w": <int>, "h": <int>,
//    "time": <seconds since 1970, 3 decimals; -1 if unknown>, "make": "<text>", "model": "<text>",
//    "dhash": "<16 hex digits>", "sharpness": <number, 1 decimal>,
//    "aesthetic": <-1..1, Apple's score>, "utility": true | false, "clip": <0..1, CLIP-IQA+>}
//   {"file": "<name>", "type": "SKIP"}
// w and h are the upright size after shrinking to a long side of 1500.
// make/model are "" when the photo has no camera info. aesthetic/utility/clip are
// null when that scorer fails on the photo; clip is null for every photo (with a
// warning on stderr) if the CLIP-IQA+ model file is missing.
// Folders are not listed. Files that can't be read or decoded are SKIP.
bool process_images(std::ofstream& photos_file, const std::filesystem::path& dir_path);

// Image type from a file's first bytes: "JPEG", "PNG", "HEIC" or "SKIP".
// Needs at least 12 bytes; fewer is always "SKIP".
const char* sniff_type(const unsigned char* bytes, std::size_t n);
