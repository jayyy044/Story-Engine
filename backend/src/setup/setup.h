#pragma once
// Everything that happens before the real work: make <folder>/.story/,
// open .story/photos.jsonl, and list every file in the folder with its type.

#include <cstddef>
#include <filesystem>
#include <fstream>
#include <optional>
#include <string>
#include <vector>
#include "judge/clip/clip.h"

// Creates dir_path if it's missing. Returns false (and says why on stderr) if
// it can't, or if a file that isn't a folder already has that name.
bool create_story_folder(const std::filesystem::path& dir_path);

// Opens file_path for writing, replacing any old contents. nullopt on failure.
std::optional<std::ofstream> create_photo_tracker(const std::filesystem::path& file_path);

//Open the binary file that wills store the embeddings for the image
std::optional<std::ofstream> create_embedding_file(const std::filesystem::path& file_path);

// Writes one line per file in dir_path to photos_file:
//   {"file": "<name>", "type": "JPEG" | "PNG" | "HEIC", "score": <0-1, 4 decimals>, "emb": <row>,
//    "w": <int>, "h": <int>, "time": <seconds since 1970, 3 decimals; -1 if unknown>,
//    "make": "<text>", "model": "<text>"}
//   {"file": "<name>", "type": "SKIP"}
// score is CLIP-IQA+ quality. emb is the photo's row in embedding_file: 1024 float32s
// (4096 bytes) starting at byte emb * 4096. score and emb are left out when the model
// fails on a photo (its name goes to stderr); the run keeps going.
// w and h are the upright size after shrinking to a long side of 1500.
// make/model are "" when the photo has no camera info.
// Folders are not listed. Files that can't be read or decoded are SKIP.
// Prints "N photos: decode X s, clip Y s, Z without score" at the end.
// Returns every photo that got a score, in embeddings.f32 row order: list[i] is row i.
// nullopt only if embedding_file can't be written.
struct Scored {
  std::string file;  // file name, as in photos.jsonl
  float score;       // CLIP-IQA+ quality, 0-1
};
std::optional<std::vector<Scored>> process_images(std::ofstream& photos_file, std::ofstream& embedding_file, const std::filesystem::path& dir_path,  Clip& model);

// Text made safe to put between quotes in JSON: escapes " and backslash and control characters.
// Used for every name that came from outside (file names, camera names).
std::string json_escape(const std::string& s);

// Image type from a file's first bytes: "JPEG", "PNG", "HEIC" or "SKIP".
// Needs at least 12 bytes; fewer is always "SKIP".
const char* sniff_type(const unsigned char* bytes, std::size_t n);
