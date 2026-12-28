#include <cstring>

#include "test.h"

int gFailures = 0;
std::vector<TestCase>& testCases() {
    static std::vector<TestCase> all;
    return all;
}
const skj::GameData& data() {
    static const skj::GameData gd = [] {
        skj::GameData d;
        std::string error;
        if (!skj::loadGameData(SKJ_DATA_DIR, d, error)) {
            std::printf("data error: %s\n", error.c_str());
            std::exit(2);
        }
        return d;
    }();
    return gd;
}

int main(int argc, char** argv) {
    int failed = 0, ran = 0;
    for (const auto& t : testCases()) {
        if (argc > 1 && !std::strstr(t.name, argv[1])) continue;
        int before = gFailures;
        t.run();
        ++ran;
        if (gFailures != before) {
            ++failed;
            std::printf("FAILED %s\n", t.name);
        }
    }
    std::printf("%d tests, %d failed\n", ran, failed);
    return failed ? 1 : 0;
}
