# CLIP checkpoints

You write the code. After each checkpoint, run its "Done when" check, then tell me
"CP<n> done" and I review the diff. One checkpoint at a time. The list does not change.

```
CP0  clean slate          commit the model-setup files
CP1  link ONNX Runtime    CMake only, nothing uses it yet
CP2  load the model       clip.h / clip.cpp, a class that opens the .onnx
CP3  prepare the photo    pixels -> the floats the model wants        <- "configure the data"
CP4  run the model        floats in -> score + 1024 numbers out
CP5  real-photo check     your folder: DSC04036 is the blurriest
CP6  wire into story      photos.jsonl gets the score, embeddings.f32 gets the numbers
CP7  (me) grouping check  compare against the answer key, read the timing
```

Words used below:
- `Image` is the struct in `src/decode/decode.h`: `w`, `h`, and `px`, the pixels as bytes
  0-255, four per pixel, row by row: R, G, B, unused.
- The model file is `models/clipiqa_img.onnx`. Input `"image"`: 1 x 3 x h x w floats, 0-1.
  Outputs `"score"` (1 float) and `"embed"` (1024 floats).

---

## CP0: clean slate

Your last commit only took the old export script. Commit the rest of the model setup:

```
git add .gitignore tools/export_clipiqa.py tools/get_model.sh
git commit -m "build: fetch CLIP model from release; export adds embed output"
```

**Done when:** `git status` shows nothing but `docs/clip-checkpoints.md`.

---

## CP1: link ONNX Runtime

**Why:** ONNX Runtime (already installed: `brew list --versions onnxruntime` gives 1.32.0)
is the library that runs the `.onnx` file. CMake has to tell the compiler where its
headers and library are, and tell our code where the model file is.

**Do:** in `CMakeLists.txt`, inside the `if(STORY_LIB_SOURCES)` block, after the
ImageIO line, add:

```cmake
find_package(onnxruntime REQUIRED)
target_link_libraries(story_lib PUBLIC onnxruntime::onnxruntime)
target_compile_definitions(story_lib PUBLIC STORY_CLIP_MODEL="${PROJECT_SOURCE_DIR}/models/clipiqa_img.onnx")
```

The last line makes `STORY_CLIP_MODEL` a string every file can use, the model's full path.

**Done when:** `cmake --preset debug && cmake --build --preset debug` finishes with no errors.

---

## CP2: load the model

**Why:** loading reads 153 MB into about 250 MB of memory (0.06-0.12 s measured), so load once and reuse for
every photo.

**Do:** create `src/judge/clip.h` and `src/judge/clip.cpp`.

- A class `Clip` with:
  - a constructor `explicit Clip(const std::filesystem::path& model_path);`
  - `bool ok() const;`, false if the model did not load.
- In the class (private): `Ort::Env env{ORT_LOGGING_LEVEL_WARNING, "story"};` and
  `Ort::Session session{nullptr};` (the header then needs `#include <onnxruntime_cxx_api.h>`).
- In the constructor: `session = Ort::Session(env, model_path.c_str(), Ort::SessionOptions{});`
  It throws `Ort::Exception` if the file is missing or broken. Catch it, print
  `could not load the CLIP model at <path> (run tools/get_model.sh)` to `std::cerr`, and
  remember that it failed so `ok()` returns false.

**Test:** create `tests/test_clip.cpp` and add `story_test(clip)` at the bottom of
`CMakeLists.txt`. Look at `tests/test_decode.cpp` for the pattern; the macros
(`CHECK`, `CHECK_EQ`, `CHECK_NEAR`, `SKIP_UNLESS_ENV`) are in `tests/check.h`.
- `Clip("/no/such/model.onnx")` is not `ok()`.
- `Clip(STORY_CLIP_MODEL)` is `ok()`.

**Done when:** `cmake --build --preset debug && ctest --preset debug -R clip` passes.

---

## CP3: prepare the photo ("configure the data")

**Why:** the model wants the photo in a different shape than we decode it.

```
we have:    bytes 0-255, pixels side by side    R G B x R G B x R G B x ...
model wants: floats 0-1, one plane per colour    R R R ... G G G ... B B B ...
             long side 768 pixels
```

**Do:** in `clip.cpp`, a function, declared in `clip.h` so the test can call it:

```cpp
// Shrinks img so its long side is at most `side`, and returns 3 planes of floats 0-1:
// all R, then all G, then all B. Sets w and h to the shrunk size.
std::vector<float> to_model_input(const Image& img, int side, int& w, int& h);
```

1. **Size.** If the long side is already `side` or less, keep `w = img.w`, `h = img.h`
   (never enlarge). Otherwise `scale = side / long side`, `w = round(img.w * scale)`,
   `h = round(img.h * scale)`.
2. **Shrink by averaging.** Each output pixel `(x, y)` covers a block of input pixels:
   columns `x * img.w / w` up to (not including) `(x + 1) * img.w / w`, and rows the same
   way with `h`. Make each block at least 1 pixel wide and tall. The output value is the
   average of R (and of G, and of B) over that block.
3. **Lay it out.** The input byte for pixel `(x, y)`, colour `c` (0 = R, 1 = G, 2 = B) is
   `img.px[(y * img.w + x) * 4 + c]`. The output float goes to
   `out[c * w * h + y * w + x]`. Divide by 255.

Use `long` or `size_t` for the multiplications: `y * img.w * 4` overflows `int` on big photos.

**Test** (no model needed):
- A 10 x 10 pure red image: the first 100 floats are 1.0, the other 200 are 0.0.
- A 4 x 2 grey image with `side = 2` gives `w = 2`, `h = 1`. Pick 8 values, work out
  each 2 x 2 block's average by hand, and `CHECK_NEAR(out[i], average / 255.0f, 1e-6)`.
- A 300 x 200 image with `side = 768` stays 300 x 200.

**Done when:** `ctest --preset debug -R clip` passes.

---

## CP4: run the model

**Why:** this is the one call that gives both the blur score and the 1024 numbers.

**Do:**

```cpp
struct ClipOut {
  float score;               // 0 (bad, often blurry) to 1 (good)
  std::vector<float> embed;  // 1024 numbers, length 1; look-alike photos are close
};
std::optional<ClipOut> run(const Image& img);   // a member of Clip
```

1. Return `std::nullopt` if not `ok()`, if `img.w` or `img.h` is 0, or if `img.px.size()`
   is not `w * h * 4`.
2. `auto input = to_model_input(img, 768, w, h);` Keep 768 as a named constant
   (`kSide`) at the top of the file. It's the one number to change to try another size.
3. Wrap the floats in a tensor. This doesn't copy them, so `input` must stay alive until
   `Run` returns:
   ```cpp
   std::array<int64_t, 4> shape{1, 3, h, w};
   auto mem = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
   auto tensor = Ort::Value::CreateTensor<float>(mem, input.data(), input.size(), shape.data(), shape.size());
   ```
4. Run it, asking for both outputs by name:
   ```cpp
   const char* in_names[] = {"image"};
   const char* out_names[] = {"score", "embed"};
   auto out = session.Run(Ort::RunOptions{nullptr}, in_names, &tensor, 1, out_names, 2);
   ```
5. `out[0].GetTensorData<float>()[0]` is the score. For the embed, use
   `out[1].GetTensorData<float>()` and
   `out[1].GetTensorTypeAndShapeInfo().GetElementCount()` (1024), and copy them into
   the vector.
6. Wrap 3 to 5 in `try { } catch (const Ort::Exception&) { return std::nullopt; }`.

**Test** (skip with `return 77` if `STORY_CLIP_MODEL` doesn't exist):
- `run` on an empty `Image` gives nullopt.
- A 900 x 600 checkerboard: the score is between 0 and 1, `embed.size() == 1024`, and the
  sum of squares is 1 (`CHECK_NEAR(sum, 1.0, 1e-4)`).
- Running the same image twice gives exactly the same embed (`CHECK(a->embed == b->embed)`).

**Done when:** `ctest --preset debug -R clip` passes.

---

## CP5: real-photo check

**Why:** proves your code matches what we measured: the one truly blurry photo scored
0.436 in the Python tests, and the next lowest was 0.513.

**Do:** in `test_clip.cpp`, after the CP4 checks:
`std::string dir = SKIP_UNLESS_ENV("STORY_TWIN_PEAKS_DIR");`. Loop over the folder,
`load_small(path, 1500)`, `run`, and keep the lowest score and its file name.
- 53 photos scored.
- The lowest is `DSC04036.JPG`, `CHECK_NEAR(score, 0.436, 0.02)`.
- Print the lowest name and score.

**Done when:**
`STORY_TWIN_PEAKS_DIR=/Users/maanassaxena/Downloads/Twin-Peaks ctest --preset debug -R clip --verbose`
passes and prints DSC04036.JPG.

---

## CP6: wire into story

**Why:** so `story <folder>` writes the score and the numbers for every photo.

**Do:**
- `src/main.cpp`: before `process_images`, `Clip clip(STORY_CLIP_MODEL);` and
  `if (!clip.ok()) return 1;`. Open `.story/embeddings.f32` with
  `std::ofstream(path, std::ios::binary)`.
- `process_images` (`src/setup/setup.cpp` and `.h`) gets two more parameters:
  `Clip& clip` and `std::ofstream& embeds`.
- Per photo, after `load_small` succeeds: `auto out = clip.run(*img);` If it worked:
  - add `"score": 0.4361, "emb": k` to that photo's line (score with 4 decimals; `k` is a
    counter starting at 0, the row number in embeddings.f32),
  - append the 1024 floats:
    `embeds.write(reinterpret_cast<const char*>(out->embed.data()), out->embed.size() * sizeof(float));`,
  - `++k`.
- Timing: wrap `load_small` and `clip.run` with `std::chrono::steady_clock::now()` and add
  each up separately. At the end, print one line: `53 photos: decode 2.9 s, clip 4.4 s`.

**Done when** (use the release build, since the debug build's checks make timing meaningless):
```
cmake --build --preset release && ./build/release/story /Users/maanassaxena/Downloads/Twin-Peaks
grep -c '"score"' /Users/maanassaxena/Downloads/Twin-Peaks/.story/photos.jsonl     # 53
stat -f %z /Users/maanassaxena/Downloads/Twin-Peaks/.story/embeddings.f32           # 217088 = 53 x 1024 x 4
ctest --preset debug                                                                 # all pass
```

---

## CP7: my part

I read your `embeddings.f32` and check:
- the grouping score against the answer key (expect about 0.94-0.97),
- that it matches the Python numbers,
- where the time goes (decode vs CLIP), which is what the speed work starts from.
