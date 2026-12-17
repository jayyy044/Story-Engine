cmake_minimum_required(VERSION 3.25)
project(story VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)   # build/<preset>/compile_commands.json, for clangd/VS Code

add_compile_options(-Wall -Wextra)
include_directories(src)                 # so code writes #include "util/arena.h"

# story_lib = every .cpp under src/ except main.cpp. New files are picked up on
# the next build (CONFIGURE_DEPENDS), no need to list them here.
file(GLOB_RECURSE STORY_LIB_SOURCES CONFIGURE_DEPENDS src/*.cpp)
list(REMOVE_ITEM STORY_LIB_SOURCES ${PROJECT_SOURCE_DIR}/src/main.cpp)
if(STORY_LIB_SOURCES)
  add_library(story_lib STATIC ${STORY_LIB_SOURCES})
  # Apple's image libraries, used only by src/decode/decode.cpp (macOS/iOS only).
  target_link_libraries(story_lib PUBLIC "-framework ImageIO" "-framework CoreGraphics" "-framework CoreFoundation")
  # Apple's maths library: cblas_sgemm for all-pairs similarity (src/judge/review/review.cpp).
  target_link_libraries(story_lib PUBLIC "-framework Accelerate")
  # ONNX Runtime runs the CLIP model (src/judge/clip/clip.cpp). Official release build, ~2.3x faster
  # than Homebrew's (it has the KleidiAI CPU kernels). Unpack onnxruntime-osx-arm64-1.32.0.tgz from
  # github.com/microsoft/onnxruntime/releases into third_party/ (git-ignored). Not find_package: the
  # release's own CMake config points at include/onnxruntime, which the tarball doesn't have.
  set(ORT_DIR "${PROJECT_SOURCE_DIR}/third_party/onnxruntime-osx-arm64-1.32.0" CACHE PATH "Official ONNX Runtime release")
  add_library(onnxruntime SHARED IMPORTED)
  set_target_properties(onnxruntime PROPERTIES
    IMPORTED_LOCATION "${ORT_DIR}/lib/libonnxruntime.1.32.0.dylib"
    INTERFACE_INCLUDE_DIRECTORIES "${ORT_DIR}/include")
  target_link_libraries(story_lib PUBLIC onnxruntime)
  # The model file: git-ignored, fetched by tools/get_model.sh.
  target_compile_definitions(story_lib PUBLIC STORY_CLIP_MODEL="${PROJECT_SOURCE_DIR}/models/clipiqa_img.onnx")
else()
  # Task 1 has no library code yet and CMake refuses an empty static library.
  # This branch stops mattering once Task 2 adds src/util/arena.cpp.
  add_library(story_lib INTERFACE)
endif()

add_executable(story src/main.cpp)
target_link_libraries(story PRIVATE story_lib)

# ---- tests ------------------------------------------------------------------
# story_test(foo) builds tests/test_foo.cpp against story_lib and registers it as
# test "foo". Run one with: ctest --preset debug -R foo
# A test that exits 77 is reported as skipped (see SKIP_UNLESS_ENV in tests/check.h).
enable_testing()
function(story_test name)
  add_executable(test_${name} tests/test_${name}.cpp)
  target_link_libraries(test_${name} PRIVATE story_lib)
  add_test(NAME ${name} COMMAND test_${name})
  set_tests_properties(${name} PROPERTIES SKIP_RETURN_CODE 77)
endfunction()

story_test(smoke)
target_compile_definitions(test_smoke PRIVATE STORY_BIN="$<TARGET_FILE:story>")
add_dependencies(test_smoke story)

story_test(setup)
story_test(decode)   # real-photo checks need STORY_TWIN_PEAKS_DIR, otherwise skipped
story_test(clip)     # the real-model check needs models/clipiqa_img.onnx, otherwise skipped
story_test(review)   # flag_low + similar_imgs on made-up scores and embeddings
