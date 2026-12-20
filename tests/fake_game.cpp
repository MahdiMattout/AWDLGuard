// Stand-in for a game process. Built with the output name "RobloxPlayer" so the
// daemon's game detection sees it. Usage: RobloxPlayer [seconds]
#include <cstdlib>
#include <unistd.h>

int main(int argc, char** argv) {
    const int secs = argc > 1 ? std::atoi(argv[1]) : 60;
    ::sleep(static_cast<unsigned>(secs > 0 ? secs : 60));
    return 0;
}
