// Stand-in for a game process, built as "awdlguard-test-game". Only a helper started
// with AWDLGUARD_TEST_GAME=awdlguard-test-game counts it as a game (named "Test Game").
// Usage: awdlguard-test-game [seconds]
#include <cstdlib>
#include <unistd.h>

int main(int argc, char** argv) {
    const int secs = argc > 1 ? std::atoi(argv[1]) : 60;
    ::sleep(static_cast<unsigned>(secs > 0 ? secs : 60));
    return 0;
}
