#include <filesystem>
#include <iostream>
#include "judge/clip/clip.h"
#include "setup/setup.h"
#include "judge/review/review.h"
#include <cstdlib>
#include <string>

namespace fs = std::filesystem;

int main(int argc, char* argv[]) {
  if (argc < 2) {
      std::cerr << "Please provide a path\n";
      return 1;
  }
  float flag_ratio = 0.9f;
  if (argc == 4 ) {
    //arg[2] is the flag ratio command
    if (std::string(argv[2]) == "--flag-ratio"){
      char* end = nullptr;
      float ratio = std::strtof(argv[3], &end);
      // Make sure it actually read a number AND it's in the 0.5 to 1.5 range
      if (end != argv[3] && ratio >= 0.5f && ratio <= 1.5f) {
        flag_ratio = ratio;
      } else {
          std::cerr << "Error: Invalid ratio (must be 0.5 to 1.5)\n";
          return 1;
      }
    }
    else{
      std::cerr << "Unknown flag is provided " << argv[2] << " \n";
      return 1;
    }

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

  auto scored = process_images(*photos_file, *embeddings_file, target_path, clip);
  if (!scored) return 1;

  // Push the last rows to disk: grouping reads embeddings.f32 back.
  embeddings_file->close();
  if (!*embeddings_file) { std::cerr << "Error: could not finish writing embeddings.f32\n"; return 1; }

  Flagged flagged_imgs = flag_low(*scored, flag_ratio);
  if(flagged_imgs.median == 0) {
    std::cerr << "No image data was provided \n";
    return 1;
  }

  auto grouped_imgs = similar_imgs(embeddings_path);
  if (!grouped_imgs) return 1;

  fs::path review_path = story_path / "review.json";
  if (!store_review_data(review_path, *scored, flagged_imgs, *grouped_imgs, kScorer)) return 1;
  


  return 0;
}
