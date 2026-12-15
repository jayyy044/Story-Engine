// Runs the real `story` binary. Proves compile -> link -> run -> ctest all work.
#include "check.h"

#include <sys/wait.h>
#include <unistd.h>

#include <cstdlib>
#include <filesystem>
#include <string>

// Runs `story <args>` and returns its exit code (-1 if it crashed).
static int run(const std::string& args) {
  std::string cmd = std::string("'") + STORY_BIN + "' " + args + " >/dev/null 2>&1";
  int status = std::system(cmd.c_str());
  return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

int main() {
  CHECK_EQ(run(""), 1);                 // no folder: print usage, exit 1
  CHECK_EQ(run("/no/such/folder"), 1);  // folder doesn't exist: exit 1
  // A real folder with no photos: nothing to score, so story says so and exits 1.
  char dir[] = "/tmp/story_smoke_XXXXXX";
  CHECK(mkdtemp(dir) != nullptr);
  CHECK_EQ(run(dir), 1);
  std::filesystem::remove_all(dir);
  return 0;
}
