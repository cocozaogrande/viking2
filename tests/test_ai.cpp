#include "test.h"
using namespace skj;

TEST(ai_does_not_react_before_its_delay) {
    for (int level = 0; level < 4; ++level) {
        // Same seed, one world where the opponent attacks: inputs must match until the delay has passed.
        Brain a(level, 11), b(level, 11);
        World quiet = makeDuel(data(), 0, 1, 1.8f), busy = quiet;
        for (int t = 0; t < 40; ++t) {
            InputFrame idle{}, swing = makeInput({}, t == 5 ? BtnHeavy : 0);
            InputFrame ia = a.think(data(), quiet, 0), ib = b.think(data(), busy, 0);
            if (t <= 5 + 6) CHECK(ia == ib);
            InputFrame qa[2] = {idle, idle}, qb[2] = {idle, swing};
            step(data(), quiet, qa);
            step(data(), busy, qb);
        }
        int listed = static_cast<int>(data().difficulties[level].reactionMs * 0.06f);
        CHECK(b.reactionTicks() >= listed - 4);
    }
}

TEST(harder_ai_beats_easier_ai) {
    int wins = 0;
    for (int i = 0; i < 60; ++i) {
        World w = makeDuel(data(), 0, 0);
        int hard = i % 2;
        Brain brain[2] = {Brain(hard == 0 ? 3 : 0, i * 2 + 1), Brain(hard == 1 ? 3 : 0, i * 2 + 2)};
        for (int t = 0; t < 60 * 300 && !w.over; ++t) {
            InputFrame in[2] = {brain[0].think(data(), w, 0), brain[1].think(data(), w, 1)};
            step(data(), w, in);
        }
        wins += w.winner == hard;
    }
    std::printf("  lendario beats aprendiz %d/60\n", wins);
    CHECK(wins >= 48);
}

TEST(simple_controls_only_rewrite_inputs) {
    World w = makeDuel(data(), 0, 1, 5);
    InputFrame far = simpleAssist(data(), w, 0, makeInput({}, BtnLight));
    CHECK(far.buttons == BtnCharge);
    w = makeDuel(data(), 0, 1, 1.2f);
    CHECK(simpleAssist(data(), w, 0, makeInput({0, 0, 1}, BtnLight)) == makeInput({}, BtnLight));
    CHECK(simpleAssist(data(), w, 0, makeInput({1, 0, 0}, BtnBlock)) == makeInput({1, 0, 0}, BtnBlock));
}
