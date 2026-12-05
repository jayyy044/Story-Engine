# story-engine M0–M2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A C++ `story` binary that takes a folder of photos (one event), drops duplicates/blurry shots, lays the rest out into 1080×1920 Story slides in the owner's style, renders them with a hand-written JPEG encoder, and measures itself — ending with the Twin Peaks slide reproduced and scored.

> **Owner decision 2026-12-04 (overrides the task text below):** the only command is `story <folder>`. No subcommands, flags or `--version`. Where a task says `story ingest|layout|render <folder>`, build that stage as a function that `main` calls in order for the one folder; its tests call the function directly. `story eval` becomes a test (`tests/test_twin_peaks.cpp`, `SKIP_UNLESS_ENV`); `story bench` is deferred. Options like `--max-per-collage` are deferred.


> **Owner decision 2026-12-04, later (overrides the task text below):** get a simple pipeline working first, optimise after. macOS/iOS only. Every format (JPEG, HEIC, PNG) is decoded with Apple ImageIO in `src/decode/decode.{h,cpp}` (`load_small(path, max_side=1500, Image&)`, upright via `kCGImageSourceCreateThumbnailWithTransform`); Apple types never leave `decode.cpp`. Deferred to the optimisation phase: Task 2 (arena, counting allocator, full STATS line) and Tasks 4-8 (own JPEG decoder). Kept now: a peak-memory print at the end of `main`. Measure it as peak memory footprint (`task_info` TASK_VM_INFO `ledger_phys_footprint_peak`, what Activity Monitor shows), not `getrusage` maxrss: on Twin-Peaks (53 photos, ImageIO at 1500 px) maxrss reported 270 MB while the footprint peak was 49 MB and memory in use between photos stayed 13-30 MB. Folder setup and the file-type scan live in `src/setup/setup.{h,cpp}`; `.story/photos.jsonl` lines are `{"file", "type"}` with type JPEG/PNG/HEIC/SKIP. Clean-up rules follow `docs/research/blur-and-duplicate-detection.md` (change list at its 'Ten changes' section), not the thresholds in Task 9.
**Architecture:** One binary, one subcommand per stage, each run as its own process so per-stage peak RSS is measurable. Pixel work is hand-written C++ with arena allocation (own JPEG decoder with DCT-domain downscaling, own encoder, strip renderer); HEIC/PNG/progressive JPEG go through Apple ImageIO. Layout is "generate many candidates, score with a small weighted sum, keep the top 3 diverse" — no pixels touched until render.

**Tech Stack:** C++20, Apple clang 21, CMake + Ninja (Homebrew), macOS ImageIO/CoreGraphics/CoreFoundation. Test-only tools: libjpeg-turbo `cjpeg`/`djpeg` (Homebrew), Python 3 stdlib. Benchmark baseline only: Python + Pillow + pillow-heif in `tools/.venv`.

**Spec:** `docs/superpowers/specs/2026-12-03-story-engine-design.md` (approved 2026-12-04).

## Global Constraints

- Repo: `~/Projects/personal/story-engine`. Git identity comes from `includeIf gitdir:~/Projects/personal/` → `~/.gitconfig-personal`. Never run `git config --global user.*`. If `git config user.email` is empty inside the repo after `git init`, stop and ask the owner.
- No OpenCV, PyTorch, ONNX Runtime, FFmpeg, or third-party image/JPEG libraries linked into `story`. System frameworks ImageIO, CoreGraphics, CoreFoundation are allowed.
- Canvas: 1080×1920. Slide geometry is stored as fractions of the canvas (0–1).
- A folder is one event. No day/moment grouping.
- v1 layouts: solo, bands, two-column masonry ("columns"), row masonry ("rows"). All 0 gutter, 0 border, cover-crop, never letterbox. No text, stickers or captions.
- Private photos and anything derived from them (targets, renders, benchmark folders) never go in the repo. Owner data is reached only through env vars: `STORY_TWIN_PEAKS_DIR=/Users/maanassaxena/Downloads/Twin-Peaks` and `STORY_TARGETS_DIR=/Users/maanassaxena/Downloads/story-tests`. Tests needing them exit 77 (CTest skip) when unset.
- Our JPEG path never decodes a photo at full size when a DCT-scaled decode is large enough.
- Every subcommand prints, as its last stderr line: `STATS maxrss=<bytes> peak_heap=<bytes> allocs=<n> arena_hw=<bytes> wall_ms=<n>`.
- Videos, Live Photo `.MOV` companions, `.AAE` sidecars, hidden files and subfolders (including `.story/`) are skipped, never errors.
- State lives in `<folder>/.story/`: `photos.jsonl`, `plan.json`, `out/slide_NN.jpg`, `out/contact.jpg`. (Simplification of the spec's `.story/<run>/`: one run per folder until a second run is needed.)
- Namespace `story`. Headers sit next to their `.cpp`. No exceptions thrown across module boundaries: functions return `Err`.

## Review Focus

1. **Sideways photos.** Sony DSC-T100 shots rely on the EXIF orientation flag; a reasonable person expects them upright in analysis, crops and renders. Pinned by `test_orient` (Task 6) and the Twin Peaks check that `DSC04040.JPG` is portrait (Task 10).
2. **JPEGs our decoder does not handle** (progressive, CMYK, arithmetic, 12-bit). Expected: silently decoded through ImageIO, never skipped. Pinned by `test_route` progressive case (Task 8).
3. **Junk in the folder** (`.MOV`, `.AAE`, `.DS_Store`, a nested folder, our own `.story/`). Expected: skipped and counted, run continues. Pinned by `test_ingest` junk-folder case (Task 10).
4. **A truncated or corrupt file** (half-copied AirDrop). Expected: one line in `photos.jsonl` with `"skip":"corrupt"`, run continues, no crash. Pinned by `test_ingest` corrupt case (Task 10) and the fuzzer (Task 7).
5. **Tiny or degenerate folders** (1 photo, 2 photos, all duplicates, zero usable photos). Expected: a solo or bands slide, or a clear "no usable photos" message and exit code 2. Pinned by `test_layout_cmd` (Task 14).

---

## File Structure

```
CMakeLists.txt, CMakePresets.json, .gitignore, BENCHMARKS.md, EVAL.md
src/main.cpp                      subcommand dispatch, --version
src/util/err.h                    enum class Err
src/util/arena.{h,cpp}            mmap-reserved bump allocator
src/util/alloc_stats.{h,cpp}      counting global operator new/delete
src/util/stats.{h,cpp}            STATS line (getrusage + alloc stats + arena hw + wall)
src/util/json.{h,cpp}             minimal JSON writer + reader
src/util/mapped_file.{h,cpp}      read-only mmap of a file
src/img/image.h                   struct Image, struct ImageMeta
src/img/ops.{h,cpp}               orient, crop, resize_bilinear, luma
src/jpeg/decode.{h,cpp}           baseline JPEG decoder (markers, Huffman, MCU rows)
src/jpeg/idct.{h,cpp}             8x8 IDCT + reduced 4x4/2x2/1x1
src/jpeg/exif.{h,cpp}             APP1 Exif: orientation, model, DateTimeOriginal
src/jpeg/encode.{h,cpp}           baseline 4:2:0 JPEG encoder, strip input
src/decode/imageio.{h,cpp}        ImageIO decode at max side
src/decode/route.{h,cpp}          sniff + route + analysis/cell decode helpers
src/ingest/analyze.{h,cpp}        sharpness, clipping, dHash, histogram, energy profiles
src/ingest/ingest.{h,cpp}         `story ingest`
src/layout/plan.{h,cpp}           Rect/Cell/Slide/Plan + JSON I/O, PhotoInfo loader
src/layout/crop.{h,cpp}           crop chooser from energy profiles
src/layout/generate.{h,cpp}       rows + columns candidate generators
src/layout/score.{h,cpp}          features, weights, top-k diverse
src/layout/group.{h,cpp}          multi-slide grouping
src/layout/layout_cmd.cpp         `story layout`
src/render/render.{h,cpp}         strip compositor, `story render`
src/eval/eval.{h,cpp}             `story eval`
src/bench/bench.{h,cpp}           `story bench`
tests/check.h                     CHECK / CHECK_NEAR / SKIP macros
tests/test_*.cpp                  one executable per test file
tests/fixtures/                   synthetic JPEG/PPM/PNG/HEIC fixtures (generated, committed)
tools/make_synth.py               writes synthetic PPMs (stdlib only)
tools/make_fixtures.sh            cjpeg/djpeg/sips → tests/fixtures
tools/baseline_ingest.py          Python baseline for ingest
tools/baseline_render.py          Python baseline for render
tools/twin_peaks_stage1.sh        builds the 7-photo stage-1 folder outside the repo
```

## Shared Interfaces (defined in Tasks 1–6, used everywhere)

```cpp
namespace story {
enum class Err { Ok, NotImage, Unsupported, Truncated, Corrupt, TooLarge, Io };
const char* err_name(Err);                               // "ok","not_image",...

class Arena {                                            // src/util/arena.h
 public:
  explicit Arena(size_t reserve_bytes);                  // mmap(PROT_READ|WRITE, MAP_ANON|MAP_PRIVATE)
  ~Arena();
  void* alloc(size_t bytes, size_t align = 16);          // nullptr when reserve exhausted
  template <class T> T* alloc_array(size_t n);           // uninitialized
  void reset();                                          // pointer back to start; pages stay mapped
  size_t used() const; size_t high_water() const;        // high_water across resets
};

struct Image { int w = 0, h = 0; uint8_t* px = nullptr; };  // RGB8, stride 3*w, arena-owned
struct ImageMeta {
  std::string format;        // "jpeg" | "heic" | "png" | "other"
  std::string camera;        // EXIF model or ""
  int orientation = 1;       // EXIF 1..8
  int64_t time = -1;         // DateTimeOriginal as seconds since epoch (local time, no TZ) or -1
  int full_w = 0, full_h = 0;// full-resolution size AFTER orientation
  bool decoded_by_imageio = false;
};
}
```

---

### Task 1: Repo, build, test harness, `story <folder>` argument check

> Superseded detail: the smoke test now checks `story` → exit 1, `story /no/such/folder` → exit 1, `story /tmp` → exit 0. No `--version`, no dispatch table.

**Files:**
- Create: `CMakeLists.txt`, `CMakePresets.json`, `.gitignore`, `src/main.cpp`, `src/util/err.h`, `tests/check.h`, `tests/test_smoke.cpp`

**Interfaces:**
- Produces: target `story` (executable) and `story_lib` (static library with everything except `main.cpp`); CMake function `story_test(name)` that builds `tests/test_<name>.cpp` against `story_lib` and registers it with CTest (`SKIP_RETURN_CODE 77`). Presets `debug` (ASan+UBSan, `-O1 -g`) and `release` (`-O2 -DNDEBUG`, LTO, `-Wl,-dead_strip`), both Ninja, `-Wall -Wextra`, C++20. `tests/check.h`: `CHECK(cond)`, `CHECK_EQ(a,b)`, `CHECK_NEAR(a,b,eps)` (print file:line and the values, `std::exit(1)`), `SKIP_UNLESS_ENV(name)` (prints `SKIP` and exits 77 when unset), `int main()` supplied by each test.

- [ ] **Step 1:** `brew install cmake ninja jpeg-turbo`, then `cd ~/Projects/personal/story-engine && git init && git config user.email` — expected: the personal address prints. Empty → stop, ask the owner.
- [ ] **Step 2: Write the failing test** `tests/test_smoke.cpp`: runs `$<TARGET_FILE:story> --version` via `popen` (path passed as a compile definition `STORY_BIN`), `CHECK_EQ(output, std::string("story 0.1.0\n"))`.
- [ ] **Step 3:** `cmake --preset debug && cmake --build --preset debug && ctest --preset debug -R smoke --output-on-failure` → FAIL (no output).
- [ ] **Step 4: Implement** `src/main.cpp` dispatch table `{name, int(*)(int argc, char** argv)}` with `--version` only; unknown subcommand prints usage, exits 64. `.gitignore`: `build/`, `.story/`, `tools/.venv/`, `*.dSYM`.
- [ ] **Step 5:** rerun Step 3 → PASS. `cmake --preset release && cmake --build --preset release` → builds.
- [ ] **Step 6: Commit** `git add -A && git commit -m "build: cmake presets, test harness, story --version"` (includes the existing spec and this plan).

### Task 2: Arena, counting allocator, STATS line

**Files:**
- Create: `src/util/arena.{h,cpp}`, `src/util/alloc_stats.{h,cpp}`, `src/util/stats.{h,cpp}`
- Test: `tests/test_arena.cpp`, `tests/test_alloc_stats.cpp`

**Interfaces:**
- Produces: `Arena` (above). `struct AllocStats { size_t current, peak, count, max_single; }; AllocStats alloc_stats();` — global `operator new/delete` replacements (plain, array, nothrow, `std::align_val_t`) counting via `malloc_size()`. `void print_stats_line(const Arena* arena /*nullable*/, int64_t start_ms);` emits the STATS line; `maxrss` from `getrusage(RUSAGE_SELF)` (bytes on macOS).

- [ ] **Step 1: Write the failing tests.**
```cpp
// test_arena.cpp
Arena a(1 << 20);
auto* p = (uint8_t*)a.alloc(10, 64); CHECK(p && (uintptr_t)p % 64 == 0);
CHECK(a.alloc(2 << 20) == nullptr);          // over reserve → nullptr, no crash
size_t used = a.used(); a.reset(); CHECK_EQ(a.used(), 0u);
CHECK(a.high_water() >= used);
// test_alloc_stats.cpp
auto s0 = alloc_stats(); auto* v = new std::vector<char>(1000);
auto s1 = alloc_stats(); CHECK(s1.count >= s0.count + 2); CHECK(s1.max_single >= 1000);
delete v; CHECK(alloc_stats().current <= s1.current - 1000);
```
- [ ] **Step 2:** `ctest --preset debug -R "arena|alloc_stats" --output-on-failure` → FAIL (undefined).
- [ ] **Step 3: Implement.** Arena reserve via `mmap`; only touched pages count in RSS — the point of reserving large. Counting allocator: atomics; `max_single` tracks largest single request. Note: ASan replaces malloc; the counting operators must still compile and run under the debug preset.
- [ ] **Step 4:** rerun → PASS.
- [ ] **Step 5: Commit** `feat(util): arena, counting allocator, STATS line`.

### Task 3: Minimal JSON

**Files:**
- Create: `src/util/json.{h,cpp}`; Test: `tests/test_json.cpp`

**Interfaces:**
- Produces: writer `class JsonWriter { explicit JsonWriter(std::string& out); void begin_object(); void end_object(); void begin_array(); void end_array(); void key(std::string_view); void str(std::string_view); void num(double); void integer(int64_t); void boolean(bool); void null(); };` (handles commas). Reader: `struct Json` (variant: null/bool/double/string/array/object as `std::vector<std::pair<std::string, Json>>`), `Err json_parse(std::string_view, Json& out)`, accessors `const Json* get(const Json&, std::string_view key)`, `double num_or(const Json*, double)`, `std::string_view str_or(const Json*, std::string_view)`.

- [ ] **Step 1: Write the failing test.**
```cpp
std::string s; JsonWriter w(s);
w.begin_object(); w.key("name"); w.str("Café \"x\"\n"); w.key("n"); w.integer(-3);
w.key("a"); w.begin_array(); w.num(0.25); w.boolean(true); w.null(); w.end_array(); w.end_object();
CHECK_EQ(s, std::string(R"({"name":"Café \"x\"\n","n":-3,"a":[0.25,true,null]})"));
Json j; CHECK(json_parse(s, j) == Err::Ok);
CHECK_EQ(str_or(get(j, "name"), ""), std::string_view("Café \"x\"\n"));
CHECK_NEAR(num_or(&std::get<std::vector<Json>>(get(j,"a")->v)[0], 0), 0.25, 1e-12);
CHECK(json_parse(R"({"a":[1,2})", j) == Err::Corrupt);
CHECK(json_parse("\"\\u00e9\"", j) == Err::Ok);   // \u escape → UTF-8 é
```
- [ ] **Step 2:** run → FAIL. **Step 3:** implement (recursive descent; depth limit 64 → `Err::Corrupt`). **Step 4:** run → PASS.
- [ ] **Step 5: Commit** `feat(util): minimal JSON writer and reader`.

### Task 4: JPEG decoder, full scale

**Files:**
- Create: `src/util/mapped_file.{h,cpp}`, `src/img/image.h`, `src/jpeg/decode.{h,cpp}`, `src/jpeg/idct.{h,cpp}`, `tools/make_synth.py`, `tools/make_fixtures.sh`, `tests/fixtures/*`
- Test: `tests/test_jpeg_decode.cpp`

**Interfaces:**
- Produces:
```cpp
struct MappedFile { static Err open(const char* path, MappedFile& out); std::span<const uint8_t> bytes() const; ~MappedFile(); };  // mmap + MADV_SEQUENTIAL
struct JpegInfo { int width, height, components; bool progressive; size_t exif_offset, exif_len; /* 0 if none */ };
struct RowSink { void* ctx; void (*fn)(void* ctx, int y, const uint8_t* rgb, int w); };  // no std::function
Err jpeg_read_info(std::span<const uint8_t> file, JpegInfo& out);
Err jpeg_decode(std::span<const uint8_t> file, int denom /*1,2,4,8*/, Arena& arena, RowSink sink);
//   rows in stored (un-oriented) order, RGB8, width = ceil(width/denom), y from 0; grayscale → R=G=B
```
- Supported: SOF0 and SOF1 (8-bit Huffman), 1 or 3 components, luma H,V ∈ {1,2} with chroma 1×1 (4:4:4, 4:2:2, 4:2:0, 4:4:0), DRI/RSTn, any APPn/COM skipped (APP1 "Exif\0\0" offset recorded). `Err::Unsupported`: SOF2 (progressive), other SOFs, 12-bit, 4 components, width or height > 16384. `Err::Truncated`: data ends before last MCU. `Err::Corrupt`: bad Huffman code, bad table ids, missing tables.
- Memory: arena holds tables, one MCU row per component, one RGB output row. Nothing proportional to image height.

- [ ] **Step 1: Fixtures.** `tools/make_synth.py <out.ppm> <w> <h>` writes a deterministic test card (gradients, saturated colour squares, a 1-px checker region, seeded noise). `tools/make_fixtures.sh` builds `card_64x48.ppm` and `card_61x37.ppm`, then with `cjpeg`: `q90_444.jpg` (`-quality 90 -sample 1x1`), `q90_422.jpg` (`-sample 2x1`), `q90_420.jpg` (`-sample 2x2`), `q75_420_rst.jpg` (`-restart 1`), `gray.jpg` (`-grayscale`), `odd_420.jpg` (61×37, `-sample 2x2`), `prog_420.jpg` (`-progressive`); and for every non-progressive one, references `<name>.s<k>.ppm` via `djpeg -dct int -nosmooth -scale <k>/8 -pnm` for k ∈ {8,4,2,1}. Run it; commit outputs.
- [ ] **Step 2: Write the failing test** (`test_jpeg_decode.cpp`; helper `psnr(a, b)` over RGB8; helper `read_ppm`). For each non-progressive fixture at denom 1: dims equal the `.s8.ppm` reference and `psnr >= 35.0`. `prog_420.jpg` → `Err::Unsupported`. First 200 bytes of `q90_420.jpg` → `Err::Truncated`. `q90_420.jpg` with one byte inside the first DHT changed to make a table id of 7 → `Err::Corrupt`. A PNG byte header → `Err::NotImage`.
- [ ] **Step 3:** run → FAIL.
- [ ] **Step 4: Implement** `jpeg_read_info`, `jpeg_decode` (denom 1 only for now; other denoms return `Err::Unsupported` until Task 5) and `idct8x8_float(const int16_t coeff[64], const uint16_t q[64], uint8_t out[64], int out_stride)`. Upsampling by replication (matches `djpeg -nosmooth`). Colour: JFIF YCbCr→RGB, clamped.
- [ ] **Step 5:** run → PASS.
- [ ] **Step 6: Commit** `feat(jpeg): baseline decoder with restart markers, fixtures from libjpeg-turbo`.

### Task 5: DCT-domain downscaling + zero allocations after warm-up

**Files:**
- Modify: `src/jpeg/decode.cpp`, `src/jpeg/idct.{h,cpp}`; Test: `tests/test_jpeg_scale.cpp`

**Interfaces:**
- Produces: `jpeg_decode` honours denom 2, 4, 8. Output width/height = `ceil(w/denom)`, `ceil(h/denom)`.

- [ ] **Step 1: Write the failing test.** For each non-progressive fixture and k ∈ {4,2,1} (denom 2,4,8): dims equal `.s<k>.ppm`; `psnr >= 32.0` for denom 2 and 4, `>= 30.0` for denom 8. Allocation test: decode `q90_420.jpg` once (warm-up) with one `Arena`; `a.reset()`; snapshot `alloc_stats().count`; decode again at denom 4; `CHECK_EQ(alloc_stats().count, snapshot)` — the decoder makes zero heap allocations.
- [ ] **Step 2:** run → FAIL.
- [ ] **Step 3: Implement** reduced IDCTs: denom 2 → 4-point IDCT on the top-left 4×4 coefficients, denom 4 → 2-point on top-left 2×2, denom 8 → DC only (`pixel = clamp(DC*q0/8 + 128)`), each scaled so a flat block keeps its value. Chroma upsampled at the scaled resolution. Only dequantize the coefficients the chosen IDCT reads.
- [ ] **Step 4:** run → PASS.
- [ ] **Step 5: Commit** `feat(jpeg): DCT-domain 1/2, 1/4, 1/8 decoding, zero allocations`.

### Task 6: EXIF + image ops

**Files:**
- Create: `src/jpeg/exif.{h,cpp}`, `src/img/ops.{h,cpp}`; Test: `tests/test_exif.cpp`, `tests/test_orient.cpp`

**Interfaces:**
- Produces:
```cpp
struct ExifData { int orientation = 1; std::string model; int64_t time = -1; };
Err exif_parse(std::span<const uint8_t> app1_payload, ExifData& out);   // payload after "Exif\0\0"; II and MM; IFD0 0x0112, 0x0110, ExifIFD 0x8769 → 0x9003 "YYYY:MM:DD HH:MM:SS"
Image orient(const Image& in, int orientation, Arena&);                 // EXIF 1..8 → upright copy (1 → returns in)
Image crop(const Image& in, int x, int y, int w, int h, Arena&);
Image resize_bilinear(const Image& in, int w, int h, Arena&);
void luma(const Image& in, uint8_t* out);                                // BT.601 integer
```

- [ ] **Step 1: Write the failing tests.** `test_exif`: build a big-endian and a little-endian TIFF block in the test (IFD0 with orientation 6 and model "DSC-T100", ExifIFD with DateTimeOriginal "2026:07:12 11:14:05") → fields equal; offsets pointing past the end → `Err::Corrupt`, no read out of bounds. `test_orient`: a 3×2 image with distinct pixels; for each orientation 1–8 the output size and every pixel match a hand-written expected table (orientation 6 = rotate 90° clockwise → 2×3). `resize_bilinear` of a constant image is constant; 4×4→2×2 of a 2×2-block checker gives the block colours.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement. **Step 4:** run → PASS.
- [ ] **Step 5: Commit** `feat: EXIF parser, orientation and resize ops`.

### Task 7: Fuzz the parsers

**Files:**
- Test: `tests/test_fuzz_jpeg.cpp` (debug preset only)

- [ ] **Step 1: Write the test.** For every `tests/fixtures/*.jpg`: 3000 iterations with `std::mt19937 rng(1)`; each iteration applies 1–4 random mutations (flip a byte, truncate at random length, duplicate a random 1–64-byte chunk, insert 0xFF bytes) and calls `jpeg_read_info`, then `jpeg_decode` at denom 1 and 8 with a fresh `Arena(64<<20)`, and `exif_parse` on random slices. The test passes if nothing crashes and every call returns an `Err`.
- [ ] **Step 2:** `ctest --preset debug -R fuzz_jpeg --output-on-failure` under ASan/UBSan. Any report is a bug in Tasks 4–6: fix there (add the crashing input as a regression fixture), rerun until clean.
- [ ] **Step 3: Commit** `test: mutation fuzzing for JPEG and EXIF parsers`.

### Task 8: ImageIO path + router

**Files:**
- Create: `src/decode/imageio.{h,cpp}`, `src/decode/route.{h,cpp}`; Modify: `tools/make_fixtures.sh` (add `card.png` and `card.heic` via `sips -s format png|heic` from `card_64x48.ppm` converted to PNG first); Test: `tests/test_route.cpp`

**Interfaces:**
- Produces:
```cpp
Err imageio_decode(const char* path, int max_side, Arena&, Image& out, ImageMeta& meta);
//   CGImageSourceCreateThumbnailAtIndex: FromImageAlways, WithTransform (applies orientation), ThumbnailMaxPixelSize=max_side;
//   draw into CGBitmapContext RGBA8, convert to RGB in arena. meta: camera, time from properties; full_w/h oriented.
Err sniff(std::span<const uint8_t> head, std::string& format);  // FFD8FF → jpeg; ftyp heic/heix/mif1/msf1 → heic; 89 50 4E 47 → png; ftyp qt/isom/mp4 → NotImage; else NotImage
Err decode_for_analysis(const char* path, int long_side /*512*/, Arena&, Image& out, ImageMeta& meta);
//   jpeg: info+EXIF → largest denom with ceil(longest/denom) >= long_side → jpeg_decode → orient → resize to long_side if larger.
//   jpeg Unsupported → imageio_decode fallback. heic/png → imageio_decode.
Err decode_for_cell(const char* path, const ImageMeta& meta, float cx, float cy, float cw, float ch /*crop, fractions of oriented image*/,
                    int out_w, int out_h, Arena&, Image& out);
//   picks the largest denom (JPEG) or smallest max_side (ImageIO) whose crop still covers out_w × out_h, then orient → crop → resize.
```

- [ ] **Step 1: Write the failing test.** `q90_420.jpg` → format "jpeg", not `decoded_by_imageio`, long side 64 (smaller than 512, no upscale). `prog_420.jpg` → Ok with `decoded_by_imageio == true` and size 64×48. `card.png`, `card.heic` → Ok, 64×48. A 32-byte buffer starting `\0\0\0\x18ftypqt  ` written to a temp `.MOV` → `Err::NotImage`. `decode_for_cell` on `q90_420.jpg` with crop (0.25,0,0.5,1) to 16×24 → 16×24 image whose centre pixel is within 12 of the matching pixel of the full decode.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement; link `-framework ImageIO -framework CoreGraphics -framework CoreFoundation`. **Step 4:** run → PASS.
- [ ] **Step 5: Commit** `feat(decode): ImageIO path, format sniffing, analysis and cell decode`.

### Task 9: Photo analysis

**Files:**
- Create: `src/ingest/analyze.{h,cpp}`; Test: `tests/test_analyze.cpp`

**Interfaces:**
- Produces:
```cpp
struct PhotoStats {
  float sharpness;               // variance of 3x3 Laplacian on luma of the 512-long-side image
  float clip_lo, clip_hi;        // fraction of luma <= 5, >= 250
  uint64_t dhash;                // 9x8 luma (resize_bilinear), bit = left < right, row-major
  std::array<float, 24> hist;    // 8 bins per R,G,B, each channel sums to 1
  std::array<float, 32> energy_x, energy_y;  // column/row sums of Sobel magnitude in 32 bins, each sums to 1
};
PhotoStats analyze(const Image& img, Arena&);
int hamming(uint64_t a, uint64_t b);
float hist_intersection(const std::array<float,24>&, const std::array<float,24>&);  // 0..3 → divided by 3 → 0..1
```

- [ ] **Step 1: Write the failing test.** A synthetic 512×384 checker (16-px cells) vs the same image box-blurred 7×7 three times: `sharp.sharpness > 4 * blurred.sharpness`. All-black image: `clip_lo == 1`. Same image twice → `hamming == 0`; image vs horizontally flipped copy → `hamming >= 20`. An image bright only in its right quarter → `energy_x` mass in bins 24–31 `> 0.6`. `hist_intersection(h, h) == 1`.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement. **Step 4:** run → PASS.
- [ ] **Step 5: Commit** `feat(ingest): sharpness, clipping, dHash, histogram, energy profiles`.

### Task 10: `story ingest`

**Files:**
- Create: `src/ingest/ingest.{h,cpp}`; Modify: `src/main.cpp`; Test: `tests/test_ingest.cpp`, `tests/test_twin_peaks_ingest.cpp`

**Interfaces:**
- Consumes: `decode_for_analysis`, `analyze`, `JsonWriter`, `Arena`, `print_stats_line`.
- Produces: `int cmd_ingest(int argc, char** argv)` — `story ingest <folder> [--no-filter]`. Writes `<folder>/.story/photos.jsonl`, one object per non-skipped-as-junk file, sorted by filename:
  `{"id":"DSC04040.JPG","path":"<abs>","format":"jpeg","camera":"DSC-T100","orientation":6,"time":1783854845,"w":2448,"h":3264,"imageio":false,"sharpness":…,"clip_lo":…,"clip_hi":…,"dhash":"<16 hex>","hist":[24],"ex":[32],"ey":[32],"keep":true,"skip":""}`
  `skip` ∈ `""`, `"duplicate:<id>"`, `"blurry"`, `"exposure"`, `"corrupt"` (decoder `Truncated` or `Corrupt`), `"unsupported"` (ImageIO also failed). Only `Err::Unsupported` from our JPEG decoder triggers the ImageIO fallback. Junk (videos, `.AAE`, hidden files, subfolders) is not listed; a summary line `ingest: 53 photos, 4 junk skipped, 9 dropped` goes to stdout.
- Rules: one `Arena(256<<20)`, `reset()` per file. Duplicates: union-find over pairs with `hamming <= 10` (O(n²): `// ponytail: O(n^2) pairs, fine to ~5k photos; bucket by dhash prefix beyond that`), keep the sharpest of each group. Blurry: `sharpness < 0.3 * median(sharpness of non-duplicate photos)`. Exposure: `clip_lo > 0.5 || clip_hi > 0.5`. `--no-filter`: compute everything, keep all decodable photos.

- [ ] **Step 1: Write the failing tests.** `test_ingest` builds a temp folder: `a.jpg` (= `q90_420.jpg`), `b.jpg` (identical copy), `c.jpg` (= `blur_420.jpg`: add `make_synth.py --blur` — three 7×7 box-blur passes over the card — and a `cjpeg -sample 2x2` step to `make_fixtures.sh` in this task), `p.png` (`card.png`), `bad.jpg` (first 300 bytes of `q90_420.jpg`), `IMG_1.MOV`, `IMG_1.AAE`, `.DS_Store`, subfolder `sub/x.jpg`, and a pre-existing `.story/` dir. Run `story ingest`. Assert: exit 0; `photos.jsonl` has exactly 5 lines (a, b, bad, c, p); `b` (or `a`) has `skip` starting `duplicate:`; `c` has `skip:"blurry"`; `bad` has `skip:"corrupt"`; `p` has `"imageio":true`; stdout summary mentions `4 junk skipped` (`.MOV`, `.AAE`, `.DS_Store`, `sub/`; our own `.story/` is ignored, not counted). With `--no-filter`, every decodable line has `keep:true`. `test_twin_peaks_ingest` (`SKIP_UNLESS_ENV(STORY_TWIN_PEAKS_DIR)`): run on the folder itself (writing `.story/` there is allowed by the spec): 53 lines; all seven of `IMG_6979.JPG, DSC04040.JPG, DSC04047.JPG, DSC04033.JPG, DSC04045.JPG, DSC04055.JPG, DSC04037.JPG` have `keep:true`; at most 3 of `IMG_4401`–`IMG_4407` are kept; `DSC04040.JPG` has `h > w`.
- [ ] **Step 2:** run → FAIL.
- [ ] **Step 3:** implement. If the Twin Peaks thresholds fail, tune only `hamming <= 10` within 8–14 and the `0.3` blur factor within 0.2–0.4, and record the chosen values in the commit message.
- [ ] **Step 4:** run both → PASS (Twin Peaks with `STORY_TWIN_PEAKS_DIR` set).
- [ ] **Step 5: Commit** `feat: story ingest with dedup, blur and exposure filters`.

### Task 11: Benchmark harness + Python baseline (M1 exit)

**Files:**
- Create: `src/bench/bench.{h,cpp}`, `tools/baseline_ingest.py`, `tools/requirements.txt` (`Pillow`, `pillow-heif`), `BENCHMARKS.md`; Modify: `src/main.cpp`; Test: `tests/test_bench.cpp`

**Interfaces:**
- Produces: `story bench <folder> [--baseline]` — runs each available stage as a child (`posix_spawn` of its own binary, `wait4` for child `rusage`), parses the child's `STATS` line, prints one row per stage: `stage impl maxrss_MB peak_heap_MB arena_hw_MB wall_s photos_per_s`, plus `binary_size_KB` (stripped size of the release binary: `strip -o` into a temp file, `stat`) and `cold_start_ms` (median of 10 `story --version` runs). `--baseline` adds `impl=python` rows by running `tools/.venv/bin/python tools/baseline_ingest.py <folder>` (does the same work: Pillow open, `exif_transpose`, thumbnail to 512, Laplacian variance via `ImageFilter.Kernel`, clipping, dHash, dedupe; writes `.story/photos_py.jsonl`; prints a `STATS` line with `maxrss` from `resource.getrusage`).

- [ ] **Step 1: Write the failing test.** Copy `q90_420.jpg`, `q90_444.jpg`, `card.png` into a temp dir; `story bench <tmp>` exits 0 and prints a row starting `ingest cpp` whose `maxrss_MB` parses as a number > 0.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement; `python3 -m venv tools/.venv && tools/.venv/bin/pip install -r tools/requirements.txt`. **Step 4:** run → PASS.
- [ ] **Step 5: Measure.** Release build. `story bench "$STORY_TWIN_PEAKS_DIR" --baseline` and the same on a 7-photo folder from `tools/twin_peaks_stage1.sh` (create this script now: makes `$STORY_TARGETS_DIR/twin-peaks/stage1/` with symlinks to the seven posted photos). Add both tables to `BENCHMARKS.md` with date, commit SHA, photo counts. Check the spec's claim "peak RSS flat in folder size": compare the 7-photo and 53-photo `ingest cpp` rows and write the result, whatever it is, in one line.
- [ ] **Step 6: Commit** `feat: story bench, Python baseline, first measurements`.

### Task 12: JPEG encoder with strip input

**Files:**
- Create: `src/jpeg/encode.{h,cpp}`; Test: `tests/test_jpeg_encode.cpp`

**Interfaces:**
- Produces:
```cpp
class JpegEncoder {
 public:
  JpegEncoder(FILE* out, int width, int height, int quality /*1..100*/, Arena&);  // writes SOI, APP0 JFIF, DQT, SOF0 4:2:0, DHT (Annex K standard tables), SOS
  Err write_rows(const uint8_t* rgb, int nrows);   // nrows == 16 except the final call; buffers nothing beyond one MCU row
  Err finish();                                     // pads the last MCU row by edge replication, writes EOI
};
```
- Quantization: Annex K tables scaled with the IJG quality formula. Forward DCT: separable float.

- [ ] **Step 1: Write the failing test.** Encode `card_64x48.ppm` and `card_61x37.ppm` at quality 90 in 16-row strips (last strip shorter). Decode each with `djpeg -dct int -nosmooth -pnm` (via `popen`) → same dims, `psnr >= 35`. Decode with our `jpeg_decode` → `psnr >= 34` against the source. Quality 50 output is smaller than quality 90 output.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement. **Step 4:** run → PASS.
- [ ] **Step 5: Commit** `feat(jpeg): baseline 4:2:0 encoder with strip input`.

### Task 13: Layout model, crop chooser, candidate generators

**Files:**
- Create: `src/layout/plan.{h,cpp}`, `src/layout/crop.{h,cpp}`, `src/layout/generate.{h,cpp}`; Test: `tests/test_generate.cpp`, `tests/test_crop.cpp`

**Interfaces:**
- Consumes: `photos.jsonl` fields from Task 10.
- Produces:
```cpp
struct Rect { float x, y, w, h; };                        // canvas fractions
enum class Tmpl { Solo, Bands, Rows, Columns };            // JSON: "solo","bands","rows","columns"
struct Cell { Rect r; int photo; Rect crop; };              // photo = index into PhotoInfo list; crop = fractions of oriented photo
struct Slide { Tmpl tmpl; std::vector<Cell> cells; float col_ratio = 0; };
struct PhotoInfo { std::string id, path; ImageMeta meta; PhotoStats stats; bool keep; int seq; };  // seq = filename order
Err load_photos(const char* jsonl_path, std::vector<PhotoInfo>& out);
float cell_aspect(const Rect& r);                           // (r.w*1080)/(r.h*1920)
float crop_loss(float photo_aspect, float cell_aspect);     // 1 - min/max
Rect choose_crop(const PhotoInfo&, float cell_aspect);      // window over energy_x or energy_y maximizing enclosed energy
struct Limits { int max_per_collage = 10; bool allow_solo = true; };
std::vector<Slide> generate_slide(const std::vector<PhotoInfo>& photos, const std::vector<int>& ids, const Limits&);
```
- **Rows generator** (Rows; Bands when every row holds one photo; N = 2–10, capped by `max_per_collage`): every composition of N into row sizes 1–3; for each composition, photo orders = all permutations if N! ≤ 5040, else 5000 permutations drawn with `std::mt19937(1)`; each row is justified (cell width ∝ photo aspect, row fills 1080 px), rows are then scaled uniformly to fill 1920 px; discard if any row is shorter than 0.10 of canvas height.
- **Columns generator** (N = 4–10): column ratio r ∈ {0.40, 0.45, 0.50, 0.55, 0.60}; left count k ∈ [max(1, ⌊N/2⌋−1), min(N−1, ⌈N/2⌉+1)]; for each (r, k) every split of photos into left/right with every order inside each column, sampled down to 50,000 with `std::mt19937(1)` when larger; each column justified vertically (cell height ∝ 1/photo aspect) then scaled to fill 1920 px; discard if any cell is shorter than 0.12 of canvas height.
- **Solo**: N = 1, full canvas.
- Every candidate's crops come from `choose_crop` with that cell's aspect.

- [ ] **Step 1: Write the failing tests.** `test_generate`: with 7 synthetic `PhotoInfo`s (aspects 4/3 ×4 and 3/4 ×3, flat energy profiles), every candidate's cells lie in [0,1], areas sum to 1 ± 1e-4, no two cells overlap by more than 1e-4; at least one `Columns` candidate has `col_ratio == 0.45f` with 3 left / 4 right; N=1 → exactly one `Solo`; N=2 → contains a `Bands` candidate. Every `Cell.crop` has `cell_aspect(cell.r)` equal to `(crop.w*photo_w)/(crop.h*photo_h)` within 1%. `test_crop`: a landscape photo with all energy in its right third, cropped to a square cell → `crop.x > 0.3`.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement. **Step 4:** run → PASS.
- [ ] **Step 5: Commit** `feat(layout): plan model, crop chooser, rows and columns generators`.

### Task 14: Scorer, diversity, grouping, `story layout`

**Files:**
- Create: `src/layout/score.{h,cpp}`, `src/layout/group.{h,cpp}`, `src/layout/layout_cmd.cpp`; Modify: `src/layout/plan.cpp` (plan JSON I/O), `src/main.cpp`; Test: `tests/test_score.cpp`, `tests/test_group.cpp`, `tests/test_layout_cmd.cpp`

**Interfaces:**
- Produces:
```cpp
struct Features { float crop_mean, crop_max, extreme_cells, aligned_seams, chrono_inversions, adj_similarity, col_ratio_dev; };
struct Weights { float crop_mean = -4.0f, crop_max = -2.0f, extreme_cells = -1.5f, aligned_seams = -0.75f,
                 chrono_inversions = -0.25f, adj_similarity = 0.25f, col_ratio_dev = -1.0f; };
Features featurize(const Slide&, const std::vector<PhotoInfo>&);
float score(const Features&, const Weights&);
std::vector<Slide> top_diverse(std::vector<Slide> candidates, const std::vector<PhotoInfo>&, const Weights&, int k);
std::vector<std::vector<int>> group_into_slides(const std::vector<PhotoInfo>& kept);
Err write_plan(const char* path, const std::vector<std::vector<Slide>>& slides_with_alternatives, const std::vector<PhotoInfo>&);
Err read_plan(const char* path, const std::vector<PhotoInfo>&, std::vector<std::vector<Slide>>& out);
Err read_slide(const Json& j, const std::vector<PhotoInfo>&, Slide& out);   // shared by read_plan and story eval; "crop" optional
```
- Feature definitions: `crop_mean`/`crop_max` over cells of `crop_loss`; `extreme_cells` = count of cells with `cell_aspect < 0.3 || > 3.0`; `aligned_seams` (Columns only) = count of left/right internal seams whose y differ by < 0.03; `chrono_inversions` = inversions of `seq` in reading order (sort cells by `(r.y, r.x)`) divided by N(N−1)/2; `adj_similarity` = mean `hist_intersection` over cell pairs sharing an edge; `col_ratio_dev` = `max(0, |col_ratio − 0.5| − 0.05)` (Columns only, else 0).
- Diversity: walk candidates by score; accept one if its template differs from every accepted one, or if at least 2 photos have a different set of same-row/same-column partners than in every accepted one.
- Grouping: order kept photos by `time` if ≥ 80% have one (timeless ones appended in `seq` order), else by `seq` (`// ponytail: mixed-time ordering heuristic`). A photo is solo-eligible if oriented `h/w >= 1.25` and its sharpness is in the top 25% of kept photos; emit it as a solo slide when eligible and at least 3 slides have passed since the last solo. Other photos fill a group that is flushed at 6; a final group smaller than 3 merges into the previous group when the result has ≤ 10 photos.
- `story layout <folder> [--single] [--alternatives N (default 2)] [--max-per-collage M]`: reads `photos.jsonl`; `--single` puts all kept photos on one slide (stage-1 mode). Writes `.story/plan.json`: `{"slides":[{"layout":<slide>,"alternatives":[<slide>…]}]}`, slide = `{"tmpl":"columns","col_ratio":0.45,"cells":[{"photo":"DSC04040.JPG","r":[x,y,w,h],"crop":[x,y,w,h]}]}`. Zero kept photos → message `no usable photos` and exit 2.

- [ ] **Step 1: Write the failing tests.** `test_score`: two slides identical except one cell's crop loss 0.05 vs 0.4 → the first scores higher; a Columns slide with seams at y=0.30 left and 0.31 right has `aligned_seams == 1`, with 0.30 vs 0.40 has 0. `top_diverse` over 50 near-identical candidates plus one with a different template returns the different-template one within k=3. `test_group`: 13 landscape photos with times → slide sizes `[6, 7]`; one tall top-sharpness photo first among 12 → first slide is Solo; never two solos within 3 slides. `test_layout_cmd`: on the Task 10 temp folder → valid `plan.json` that `read_plan` round-trips; a folder with one image → one Solo slide; a folder of only duplicates of one image → one Solo slide; a folder with only `bad.jpg` → exit 2.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement. **Step 4:** run → PASS.
- [ ] **Step 5: Commit** `feat(layout): scorer, diversity, grouping, story layout`.

### Task 15: Strip renderer + `story render`

**Files:**
- Create: `src/render/render.{h,cpp}`; Modify: `src/main.cpp`; Test: `tests/test_render.cpp`

**Interfaces:**
- Consumes: `read_plan`, `decode_for_cell`, `JpegEncoder`.
- Produces:
```cpp
struct RenderStats { size_t peak_cell_bytes; };   // max over strips of bytes held by active cell buffers
Err render_slide(const Slide&, const std::vector<PhotoInfo>&, int width /*1080*/, int height /*1920*/, FILE* out, int quality, RenderStats&);
```
  Output is produced 16 rows at a time into `JpegEncoder::write_rows`. A cell's buffer (exactly `cell_w × cell_h` RGB, from `decode_for_cell`) is created when the strip first reaches the cell's top and released after the strip passes its bottom; cell pixel bounds are rounded so neighbouring cells share edges with no gap. `// ponytail: per-cell buffers; a solo slide's cell is frame-sized. Upright JPEG cells can later stream decoder rows → resampler → strip (M7).`
- `story render <folder> [--quality 90]`: writes `.story/out/slide_01.jpg…` (the `layout` of each slide) and `.story/out/contact.jpg` (every slide's layout and alternatives at 270×480, side by side, one row per slide).

- [ ] **Step 1: Write the failing test.** Two solid-colour JPEG fixtures (red 400×300, blue 300×400, added to `make_fixtures.sh`) in a hand-written 2-cell Columns slide (left 0.45 red, right 0.55 blue). Render at 1080×1920; decode the output with our decoder: pixel (200, 960) within 20 of pure red per channel, pixel (800, 960) within 20 of pure blue; output is 1080×1920. `stats.peak_cell_bytes < 1080*1920*3`. A 7-cell Columns slide built from fixtures renders without error and its `peak_cell_bytes` is below the sum of all its cell buffers.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement. **Step 4:** run → PASS.
- [ ] **Step 5: Commit** `feat(render): strip compositor and story render`.

### Task 16: Eval harness + Twin Peaks stage 1 (M2 exit)

**Files:**
- Create: `src/eval/eval.{h,cpp}`, `tools/baseline_render.py`, `EVAL.md`; Modify: `src/main.cpp`, `src/bench/bench.cpp` (add `layout` and `render` stages, and the Python render baseline); Test: `tests/test_eval.cpp`
- Outside the repo (owner data, not committed): `$STORY_TARGETS_DIR/twin-peaks/target.json`

**Interfaces:**
- Produces: `struct EvalResult { float top1_mean_iou; bool top1_template_match; int best_rank; /* 1-based, 0 = none within K */ };`
  `EvalResult evaluate(const Slide& target, const std::vector<Slide>& ranked, const std::vector<PhotoInfo>&, int K = 10);` — per photo, IoU of its cell rect in target vs candidate (0 if absent); mean over target photos; a candidate is a hit when mean IoU ≥ 0.6. `story eval <folder> <target.json>` prints the result as one JSON line.
- `target.json` (same slide schema as `plan.json`, crops omitted):
```json
{"tmpl":"columns","col_ratio":0.45,"cells":[
 {"photo":"IMG_6979.JPG","r":[0,0,0.45,0.25]},{"photo":"DSC04040.JPG","r":[0,0.25,0.45,0.35]},{"photo":"DSC04047.JPG","r":[0,0.60,0.45,0.40]},
 {"photo":"DSC04033.JPG","r":[0.45,0,0.55,0.25]},{"photo":"DSC04045.JPG","r":[0.45,0.25,0.55,0.27]},
 {"photo":"DSC04055.JPG","r":[0.45,0.52,0.55,0.26]},{"photo":"DSC04037.JPG","r":[0.45,0.78,0.55,0.22]}]}
```

- [ ] **Step 1: Write the failing test.** `evaluate(target, {target})` → `top1_mean_iou == 1`, `best_rank == 1`. Swapping two photos of equal-size cells in the candidate lowers mean IoU below 1 and keeps `top1_template_match`. A candidate missing a target photo scores IoU 0 for it.
- [ ] **Step 2:** run → FAIL. **Step 3:** implement `evaluate` and `story eval`. **Step 4:** run → PASS.
- [ ] **Step 5: Stage 1 run.** Write `target.json` above. `tools/twin_peaks_stage1.sh`; then on `$STORY_TARGETS_DIR/twin-peaks/stage1`: `story ingest --no-filter`, `story layout --single --alternatives 9`, `story render`, `story eval . "$STORY_TARGETS_DIR/twin-peaks/target.json"`. Expected: all commands exit 0; eval prints a JSON line. Record `top1_mean_iou`, `top1_template_match`, `best_rank` in `EVAL.md` with date and commit. No pass threshold: this is the first measurement.
- [ ] **Step 6: Look at it.** Open `.story/out/slide_01.jpg` and `contact.jpg` next to `$STORY_TARGETS_DIR/twin-peaks/posted.png`. Confirm `IMG_6979.JPG` is the trail-stairs photo in the posted top-left cell (it was matched only at thumbnail size); if not, fix `target.json` and rerun Step 5. Note in `EVAL.md` anything visibly wrong (sideways photo, face or subject cut, seam gaps).
- [ ] **Step 7: Full-folder run + bench.** `story ingest`, `story layout`, `story render` on `$STORY_TWIN_PEAKS_DIR` (all exit 0; slides exist). `story bench "$STORY_TWIN_PEAKS_DIR" --baseline` with layout and render rows; `tools/baseline_render.py` composites the same `plan.json` with Pillow at full 1080×1920 and saves JPEG. Add the table to `BENCHMARKS.md`.
- [ ] **Step 8: Commit** `feat: eval harness, Twin Peaks stage-1 measurement, render benchmark` (commits `EVAL.md`/`BENCHMARKS.md` numbers only, never owner images or target files).

---

## Later milestones (each gets its own plan when reached)

- **M3 Faces I — YuNet.** ONNX → own flat weight file (offline converter in `tools/`), mmap'd; hand-written conv/depthwise/BN-fused inference with ping-pong activation buffers; face boxes in `photos.jsonl`; scenery/people category; `face_cut` scorer feature (hard penalty); crops avoid faces. Correctness vs OpenCV's reference output on test images.
- **M4 Faces II — SFace + enrollment.** 112×112 alignment from landmarks; int8 per-channel inference; per-run clustering; `story enroll`; `you`/`friends` categories; `story ingest --type` filter.
- **M5 Songs.** libcurl + Claude Messages API (`claude-opus-5-5`, structured outputs, effort set explicitly), downscaled slides (≈540×960) + `--about` text; Apple search verification.
- **M6 Review.** Terminal review over `contact.jpg`, `feedback.jsonl`, `--auto`.
- **M7 Learning + memory.** Scorer weights trained on posted Stories and review picks (pairwise logistic regression, hand-written SGD); stage-2/3 evals; streaming cells for upright JPEGs (removes the frame-sized solo buffer); NEON IDCT; 4-bit/int8 work as needed.
