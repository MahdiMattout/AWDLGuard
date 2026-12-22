// awdlguardd: root daemon that keeps awdl0 down and serves status to the
// menu bar app over a Unix socket. This file is its command line.

#include "awdl.hpp"
#include "daemon.hpp"
#include "pinger.hpp"

#include <chrono>
#include <csignal>
#include <iomanip>
#include <iostream>
#include <string>
#include <thread>

namespace {

std::atomic<bool> g_running{true};
void on_signal(int) { g_running = false; }

void stop_on_signals() {
    struct sigaction sa{};
    sa.sa_handler = on_signal;
    ::sigaction(SIGTERM, &sa, nullptr);
    ::sigaction(SIGINT, &sa, nullptr);
    ::signal(SIGPIPE, SIG_IGN);
}

int probe(const std::string& host) {
    const int up = awdl::is_up(awdl::kInterface);
    std::cout << "awdl0: " << (up == 1 ? "up" : up == 0 ? "down" : "missing") << "\n";
    Pinger p;
    std::string err;
    if (!p.set_target(host, &err)) {
        std::cout << "cannot resolve " << host << ": " << err << "\n";
        return 1;
    }
    for (int i = 0; i < 5; ++i) {
        const double rtt = p.ping_once(1000);
        if (rtt < 0) std::cout << host << ": timeout\n";
        else std::cout << host << ": " << std::fixed << std::setprecision(2) << rtt << " ms\n";
        std::this_thread::sleep_for(std::chrono::milliseconds(200));
    }
    return 0;
}

void usage() {
    std::cout << "usage: awdlguardd [--socket PATH] [--config PATH]\n"
                 "       awdlguardd --probe [HOST]   show awdl0 state and ping HOST 5 times\n"
                 "       awdlguardd --version\n";
}

}  // namespace

int main(int argc, char** argv) {
    Options opt;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        if (a == "--socket" && i + 1 < argc) opt.socket = argv[++i];
        else if (a == "--config" && i + 1 < argc) opt.config = argv[++i];
        else if (a == "--version") { std::cout << "awdlguardd " << AWDLGUARD_VERSION << "\n"; return 0; }
        else if (a == "--probe") return probe(i + 1 < argc ? argv[i + 1] : "1.1.1.1");
        else { usage(); return a == "-h" || a == "--help" ? 0 : 2; }
    }
    stop_on_signals();
    return Daemon(std::move(opt), g_running).run();
}
