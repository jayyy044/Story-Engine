// Runs the real `story` binary. Proves compile -> link -> run -> ctest all work.
#include "check.h"

#include <sys/wait.h>

#include <cstdlib>
#include <string>

// Runs `story <args>` and returns its exit code (-1 if it crashed).
static int run(const std::string& args) {
  std::string cmd = std::string("'") + STORY_BIN + "' " + args + " >/dev/null 2>&1";
  int status = std::system(cmd.c_str());
  return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

int main() {
  CHECK_EQ(run(""), 64);                // no folder: print usage, exit 64
  CHECK_EQ(run("/no/such/folder"), 1);  // folder doesn't exist: exit 1
  CHECK_EQ(run("/tmp"), 0);             // a real folder: exit 0 (changes once the pipeline lands)
  return 0;
}
