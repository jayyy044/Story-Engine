#include <filesystem>
#include <iostream>

#include "setup/setup.h"
#include "judge/clip.h"

namespace fs = std::filesystem;

int main(int argc, char* argv[]) {
  if (argc < 2) {
      std::cerr << "Please provide a path\n";
      return 1;
  }

  fs::path target_path = argv[1];
  if (!fs::is_directory(target_path)) { std::cerr << "Valid path was not provided\n"; return 1; }

  //initializing the CLIP model 
  Clip clip(STORY_CLIP_MODEL);
  if(!clip.ok()) {return 1;}

  fs::path story_path = target_path / ".story";
  if (!create_story_folder(story_path)) return 1;

  fs::path photos_path = story_path / "photos.jsonl";
  auto photos_file = create_photo_tracker(photos_path);
  if (!photos_file) return 1;

  fs::path embeddings_path = story_path / "embeddings.f32";
  auto embeddings_file = create_embedding_file(embeddings_path);
  if (!embeddings_file) return 1;

 
  if (!process_images(*photos_file, *embeddings_file, target_path, clip)) return 1;

  return 0;
}
