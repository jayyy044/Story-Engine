#include "clip.h"
#include <iostream>

namespace fs = std::filesystem;

Clip::Clip(const fs::path& model_path) {
    try{
        session = Ort::Session(env, model_path.c_str(), Ort::SessionOptions{});
    }
    catch (const Ort::Exception& e){
        std::cerr << "ONNX Runtime failed to initialize: " << e.what() << "\n";
        session = Ort::Session{nullptr};
    }
}

bool Clip::ok() const {
    if (static_cast<OrtSession*>(session) == nullptr) {
        return false;
    }
    return true;
}