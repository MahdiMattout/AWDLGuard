#pragma once
// Minimal dependency-free test harness.
//   TEST(name) { CHECK(cond); REQUIRE(cond); SKIP("why"); }
//   int main(int argc, char** argv) { return t::run_all(argc, argv); }
// Pass a substring as the first argument to run only matching tests.

#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace t {

struct Case {
    const char* name;
    void (*fn)();
};

inline std::vector<Case>& registry() {
    static std::vector<Case> r;
    return r;
}
inline int& failures() {
    static int f = 0;
    return f;
}
inline bool& skipped() {
    static bool s = false;
    return s;
}

struct Reg {
    Reg(const char* n, void (*f)()) { registry().push_back({n, f}); }
};

inline int run_all(int argc, char** argv) {
    const char* filter = argc > 1 ? argv[1] : nullptr;
    int run = 0, failed = 0, skips = 0;
    for (const auto& c : registry()) {
        if (filter && !std::strstr(c.name, filter)) continue;
        const int before = failures();
        skipped() = false;
        c.fn();
        ++run;
        if (failures() != before) {
            ++failed;
            std::printf("[FAIL] %s\n", c.name);
        } else if (skipped()) {
            ++skips;
            std::printf("[SKIP] %s\n", c.name);
        } else {
            std::printf("[ OK ] %s\n", c.name);
        }
    }
    std::printf("\n%d tests, %d passed, %d failed, %d skipped\n", run, run - failed - skips, failed, skips);
    return failed ? 1 : 0;
}

}  // namespace t

#define TEST(name)                                       \
    static void name();                                  \
    static const t::Reg name##_registration(#name, name); \
    static void name()

#define CHECK(cond)                                                                     \
    do {                                                                                \
        if (!(cond)) {                                                                  \
            std::fprintf(stderr, "  %s:%d: CHECK(%s) failed\n", __FILE__, __LINE__, #cond); \
            ++t::failures();                                                            \
        }                                                                               \
    } while (0)

#define REQUIRE(cond)                                                                     \
    do {                                                                                  \
        if (!(cond)) {                                                                    \
            std::fprintf(stderr, "  %s:%d: REQUIRE(%s) failed\n", __FILE__, __LINE__, #cond); \
            ++t::failures();                                                              \
            return;                                                                       \
        }                                                                                 \
    } while (0)

#define SKIP(msg)                                  \
    do {                                           \
        std::printf("  skipped: %s\n", msg);       \
        t::skipped() = true;                       \
        return;                                    \
    } while (0)
