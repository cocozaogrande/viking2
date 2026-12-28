#pragma once
#include <cstdio>
#include <functional>
#include <string>
#include <vector>

#include "skjald/ai.h"
#include "skjald/camera.h"
#include "skjald/input.h"
#include "skjald/sim.h"

struct TestCase {
    const char* name;
    std::function<void()> run;
};
std::vector<TestCase>& testCases();
extern int gFailures;
const skj::GameData& data();

struct Register {
    Register(const char* n, std::function<void()> f) { testCases().push_back({n, std::move(f)}); }
};
#define TEST(name)                                 \
    static void name();                            \
    static const Register reg_##name{#name, name}; \
    static void name()
#define CHECK(cond)                                                       \
    do {                                                                  \
        if (!(cond)) {                                                    \
            ++gFailures;                                                  \
            std::printf("  FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond); \
        }                                                                 \
    } while (0)
#define CHECK_EQ(a, b)                                                                                  \
    do {                                                                                                \
        auto va = (a);                                                                                  \
        auto vb = (b);                                                                                  \
        if (!(va == vb)) {                                                                              \
            ++gFailures;                                                                                \
            std::printf("  FAIL %s:%d  %s == %s  (%g vs %g)\n", __FILE__, __LINE__, #a, #b, double(va), \
                        double(vb));                                                                    \
        }                                                                                               \
    } while (0)

// Drives a duel by hand. P0 faces +Z toward P1.
struct Duel {
    skj::World w;
    skj::Events events;
    uint16_t hold[2] = {0, 0};
    skj::Vec3 stick[2];
    explicit Duel(float distance, int a = 0, int b = 1) : w(skj::makeDuel(data(), a, b, distance)) {}
    void tick(uint16_t tap0 = 0, uint16_t tap1 = 0) {
        skj::InputFrame in[2] = {skj::makeInput(stick[0], static_cast<uint16_t>(hold[0] | tap0)),
                                 skj::makeInput(stick[1], static_cast<uint16_t>(hold[1] | tap1))};
        skj::step(data(), w, in, &events);
    }
    void run(int n) {
        while (n-- > 0) tick();
    }
    int count(skj::EventType t) const {
        int n = 0;
        for (const auto& e : events) n += e.type == t;
        return n;
    }
    bool runUntil(const std::function<bool()>& done, int limit = 300) {
        for (int i = 0; i < limit; ++i) {
            if (done()) return true;
            tick();
        }
        return done();
    }
};
