#include "test.h"
using namespace skj;

static std::vector<InputFrame> recordDuel(uint64_t seed, uint64_t& finalHash, int ticks) {
    World w = makeDuel(data(), 0, 1);
    Brain a(2, seed), b(2, seed + 99);
    std::vector<InputFrame> tape;
    for (int t = 0; t < ticks; ++t) {
        InputFrame in[2] = {a.think(data(), w, 0), b.think(data(), w, 1)};
        tape.push_back(in[0]);
        tape.push_back(in[1]);
        step(data(), w, in);
    }
    finalHash = hashWorld(w);
    return tape;
}

TEST(replay_is_identical_at_30_60_and_240_render_fps) {
    uint64_t reference;
    auto tape = recordDuel(7, reference, 1800);
    for (double fps : {30.0, 60.0, 240.0, 143.7}) {
        World w = makeDuel(data(), 0, 1);
        FixedStepper stepper;
        size_t at = 0;
        while (at < tape.size())
            for (int n = stepper.advance(1.0 / fps); n > 0 && at < tape.size(); --n, at += 2)
                step(data(), w, &tape[at]);
        CHECK(hashWorld(w) == reference);
    }
}

TEST(events_do_not_influence_the_simulation) {
    uint64_t reference;
    auto tape = recordDuel(21, reference, 1200);
    World w = makeDuel(data(), 0, 1);
    Events events;
    for (size_t i = 0; i < tape.size(); i += 2) step(data(), w, &tape[i], &events);
    CHECK(hashWorld(w) == reference);
    CHECK(!events.empty());
}

TEST(swapping_seats_mirrors_the_outcome) {
    uint64_t ignored;
    auto tape = recordDuel(33, ignored, 2400);
    World w = makeDuel(data(), 0, 1), m = makeDuel(data(), 1, 0);
    for (size_t i = 0; i < tape.size(); i += 2) {
        InputFrame flipped[2] = {tape[i + 1], tape[i]};
        for (InputFrame& f : flipped) {
            f.mx = static_cast<int8_t>(-f.mx);
            f.mz = static_cast<int8_t>(-f.mz);
        }
        step(data(), w, &tape[i]);
        step(data(), m, flipped);
        // Angles round differently half a turn apart, so compare what the player would notice.
        if (w.over) break;
    }
    CHECK_EQ(w.over, m.over);
    CHECK(std::fabs(w.f[0].hp - m.f[1].hp) < 0.01f);
    CHECK(std::fabs(w.f[1].hp - m.f[0].hp) < 0.01f);
}

TEST(stepper_never_spirals) {
    FixedStepper s;
    CHECK(s.advance(10.0) <= 15);
    int n = 0;
    for (int i = 0; i < 240; ++i) n += s.advance(1.0 / 240);
    CHECK(n >= 59 && n <= 61);
}
