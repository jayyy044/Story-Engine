#include "setup/setup.h"
#include "decode/decode.h"
#include <chrono>
#include <cstdio>
#include <cstring>
#include <iostream>

namespace fs = std::filesystem;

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

std::optional<std::ofstream> create_photo_tracker(const fs::path& file_path) {
  std::ofstream file(file_path);
  if (!file.is_open()) {
      std::cerr << "Error: Could not create file at " << file_path << "\n";
      return std::nullopt;
  }

  // Hand ownership of the open file to the caller
  return file;
}

std::optional<std::ofstream> create_embedding_file(const fs::path& file_path){
  std::ofstream file(file_path, std::ios::binary);
  if (!file.is_open()) {
    std::cerr << "Error: Could not create file at " << file_path << "\n";
    return std::nullopt;
  }

  return file;
}

// Text made safe to put between quotes in JSON: escapes " and \ and control
// characters. File names and camera names come from outside, so never trust them.
static std::string json_escape(const std::string& s) {
  std::string out;
  for (unsigned char c : s) {
    if (c == '"' || c == '\\') { out += '\\'; out += static_cast<char>(c); }
    else if (c < 0x20) { char buf[8]; std::snprintf(buf, sizeof buf, "\\u%04x", c); out += buf; }
    else out += static_cast<char>(c);
  }
  return out;
}

bool process_images(std::ofstream& photos_file, std::ofstream& embedding_file, const fs::path& dir_path, Clip& model) {
  using Clock = std::chrono::steady_clock;
  int emb_row = 0;   // next free row in embeddings.f32 = photos with a score so far
  int no_score = 0;  // decoded photos the model failed on
  Clock::duration decode_time{}, clip_time{};
  for (const auto& entry : fs::directory_iterator(dir_path)) {
    if (!entry.is_regular_file()) continue;

    // A file we can't open stays SKIP.
    const char* type = "SKIP";
    std::ifstream file(entry.path(), std::ios::binary);
    if (file) {
      unsigned char bytes[12] = {0};
      file.read(reinterpret_cast<char*>(bytes), 12);
      type = sniff_type(bytes, static_cast<std::size_t>(file.gcount()));
    }

    // Images only: decode a small upright copy. If that fails, it's SKIP too.
    std::optional<Image> img;
    if (std::strcmp(type, "SKIP") != 0) {
      auto t0 = Clock::now();
      img = load_small(entry.path(), 1500);
      decode_time += Clock::now() - t0;
      if (!img) type = "SKIP";
    }

    photos_file << R"({"file": ")" << json_escape(entry.path().filename().string())
                << R"(", "type": ")" << type << R"(")";
    if (img) {
      auto t0 = Clock::now();
      std::optional<ClipOut> out = model.run(*img);
      clip_time += Clock::now() - t0;
      if(!out){
        // No score / emb for this photo; the run keeps going.
        std::cerr << "No score for " << entry.path().filename().string() << "\n";
        ++no_score;
      }
      else {
        char score[16];
        std::snprintf(score, sizeof score, "%.4f", out->score);
        photos_file << R"(, "score": )" << score << R"(, "emb": )" << emb_row;
        // Row emb_row of embeddings.f32 = this photo's 1024 floats.
        embedding_file.write(reinterpret_cast<const char*>(out->embed.data()),
                             out->embed.size() * sizeof(float));
        if (!embedding_file) { std::cerr << "Error: could not write embeddings.f32\n"; return false; }
        ++emb_row;
      }
      char time[32];
      std::snprintf(time, sizeof time, "%.3f", img->time);  // -1.000 if unknown
      photos_file << R"(, "w": )" << img->w << R"(, "h": )" << img->h
                  << R"(, "time": )" << time
                  << R"(, "make": ")" << json_escape(img->make)
                  << R"(", "model": ")" << json_escape(img->model) << R"(")";
    }
    photos_file << "}\n";
    // img (and its pixels) is freed here, before the next photo.
  }
  auto secs = [](Clock::duration d) { return std::chrono::duration<double>(d).count(); };
  std::printf("%d photos: decode %.2f s, clip %.2f s, %d without score\n",
              emb_row + no_score, secs(decode_time), secs(clip_time), no_score);
  return true;
}

const char* sniff_type(const unsigned char* bytes, std::size_t n) {
  if (n < 12) return "SKIP";
  if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return "JPEG";
  if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) return "PNG";
  if (std::memcmp(bytes + 4, "ftypheic", 8) == 0 || std::memcmp(bytes + 4, "ftypheix", 8) == 0) return "HEIC";
  return "SKIP";
}
