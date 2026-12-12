#include "clip.h"
#include <iostream>
#include <array>
#include <cmath>
#include <algorithm>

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

std::optional<ClipOut> Clip::run(const Image& img){
    if (!ok()) { return std::nullopt; }
    if (img.w == 0 || img.h == 0) { return std::nullopt; }
    if (img.px.size() != (size_t(img.w) * img.h * 4)) {return std::nullopt;}
    constexpr int kSide = 768;
    int w, h;                                        // empty boxes
    auto model_input = to_model_input(img, kSide, w, h);
    if(model_input.empty()){return std::nullopt;}

    try{
        //creating the input tensor to the model
        std::array<int64_t, 4> input_shape = {1, 3, static_cast<int64_t>(h), static_cast<int64_t>(w)};

        // 2. Describe where the memory lives (standard CPU RAM)
        Ort::MemoryInfo memory_info = Ort::MemoryInfo::CreateCpu(
            OrtArenaAllocator, 
            OrtMemTypeDefault
        );
        // 3. Wrap the vector's raw pointer into an Ort::Value tensor (zero-copy!)
        Ort::Value input_tensor = Ort::Value::CreateTensor<float>(
            memory_info,
            model_input.data(),      // Pointer to your flat float array
            model_input.size(),      // Total number of floats (1 * 3 * h * w)
            input_shape.data(),      // Pointer to the shape array
            input_shape.size()       // Number of dimensions (4)
        );

        const char* input_label[]  = {"image"};            // "the tensor I'm handing you is the one called image"
        const char* output_label[] = {"score", "embed"};

        // 4. Call the model!
        std::vector<Ort::Value> output_tensors = session.Run(
            Ort::RunOptions{nullptr},
            input_label,
            &input_tensor, // Address of input tensor
            1,             // Number of inputs
            output_label,
            2              // Number of outputs
        );
        // 1. Grab the score value (copied as a regular float)
        const float* score_ptr = output_tensors[0].GetTensorData<float>();
        float score_val = score_ptr[0];

        // 2. Grab the embedding pointer & element count (1024)
        const float* embed_ptr = output_tensors[1].GetTensorData<float>();
        size_t embed_size = output_tensors[1].GetTensorTypeAndShapeInfo().GetElementCount();

        // 3. Instantiate ClipOut and copy the 1024 floats into the vector before output_tensors dies
        ClipOut result;
        result.score = score_val;
        result.embed.assign(embed_ptr, embed_ptr + embed_size);

        return result;

    }
    catch (const Ort::Exception& e){
        std::cerr << "There was an error running the model: " << e.what() << "\n";
        return std::nullopt;
    }

}

std::vector<float> to_model_input(const Image& img, int side, int& w, int& h) {
    int long_side = std::max(img.w, img.h);

    if (long_side <= side) {
        w = img.w;
        h = img.h;
    } else {
        double scale = static_cast<double>(side) / long_side;
        w = std::max(1, static_cast<int>(std::lround(img.w * scale)));
        h = std::max(1, static_cast<int>(std::lround(img.h * scale)));
    }

    // One float per OUTPUT pixel per colour: all R, then all G, then all B.
    size_t plane = size_t(w) * h;
    std::vector<float> model_input(plane * 3);
    float* r_plane = model_input.data();
    float* g_plane = model_input.data() + plane;
    float* b_plane = model_input.data() + plane * 2;

    constexpr float inv_255 = 1.0f / 255.0f;

    // Output pixel (x, y) = average of the block of input pixels it covers.
    // Not shrinking? Every block is exactly 1 pixel, so this just copies.
    for (int y = 0; y < h; ++y) {
        int y0 = int(size_t(y) * img.h / h);
        int y1 = std::max(y0 + 1, int(size_t(y + 1) * img.h / h));
        for (int x = 0; x < w; ++x) {
            int x0 = int(size_t(x) * img.w / w);
            int x1 = std::max(x0 + 1, int(size_t(x + 1) * img.w / w));

            uint32_t r = 0, g = 0, b = 0;
            for (int yy = y0; yy < y1; ++yy) {
                const uint8_t* p = img.px.data() + (size_t(yy) * img.w + x0) * 4;  // 4 bytes: R G B unused
                for (int xx = x0; xx < x1; ++xx, p += 4) { r += p[0]; g += p[1]; b += p[2]; }
            }

            float k = inv_255 / float((y1 - y0) * (x1 - x0));  // average, then 0-255 -> 0-1
            size_t o = size_t(y) * w + x;
            r_plane[o] = r * k;
            g_plane[o] = g * k;
            b_plane[o] = b * k;
        }
    }

    return model_input;
}
