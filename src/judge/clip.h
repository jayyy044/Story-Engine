#pragma once
// CLIP model: one blur score and 1024 numbers per photo. Load once, use for every photo.

#include <filesystem>
#include <onnxruntime_cxx_api.h>


class Clip {

private:
    //this is how ONNX run time is started 
    Ort::Env env{ORT_LOGGING_LEVEL_WARNING, "story"};
    //session is the model loaded into memory read to be used 
    Ort::Session session{nullptr};

public:
 // Loads the model file. If it's missing or broken, prints why and ok() is false.
  explicit Clip(const std::filesystem::path& model_path);

  // True if the model loaded.
  bool ok() const;


};