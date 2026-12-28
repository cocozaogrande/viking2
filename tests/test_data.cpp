#include "test.h"
using namespace skj;

static FileReader patched(const std::string& file, const std::string& from, const std::string& to) {
    return [=](const std::string& path, std::string& out) {
        if (!readFile(path, out)) return false;
        if (path.ends_with(file)) {
            size_t at = out.find(from);
            CHECK(at != std::string::npos);
            if (at != std::string::npos) out.replace(at, from.size(), to);
        }
        return true;
    };
}

TEST(data_has_every_slot_for_every_weapon) {
    for (int w = 0; w < static_cast<int>(WeaponId::COUNT); ++w)
        for (int s = 0; s < static_cast<int>(Slot::COUNT); ++s)
            CHECK(static_cast<Slot>(s) == Slot::L3 || static_cast<Slot>(s) == Slot::L4 ||
                  data().find(static_cast<WeaponId>(w), static_cast<Slot>(s)) >= 0);
}

TEST(data_rejects_wrong_declared_advantage) {
    GameData gd;
    std::string error;
    CHECK(!loadGameData(SKJ_DATA_DIR, gd, error,
                        patched("moves.csv", "12,4,18,10,12,8,26", "12,4,18,10,12,8,27")));
    CHECK(error.find("SS_L1") != std::string::npos);
}

TEST(data_rejects_cancel_loops) {
    GameData gd;
    std::string error;
    CHECK(!loadGameData(SKJ_DATA_DIR, gd, error, patched("moves.csv", "L3 LAUNCH FH", "L1 LAUNCH FH")));
    CHECK(error.find("cancel loop") != std::string::npos);
}

TEST(data_failed_reload_keeps_old_tables) {
    GameData gd = data();
    std::string error;
    CHECK(!loadGameData(SKJ_DATA_DIR, gd, error, patched("rules.csv", "hpMax,100", "hpMax,abc")));
    CHECK_EQ(gd.rules.hpMax, 100.0f);
    CHECK_EQ(gd.moves.size(), data().moves.size());
    CHECK(!loadGameData(SKJ_DATA_DIR, gd, error, patched("rules.csv", "hpMax,100", "hpMaxx,100")));
}

TEST(math_trig_matches_libm) {
    for (float a = -7; a < 7; a += 0.013f) {
        CHECK(std::fabs(detSin(a) - std::sin(a)) < 2e-4f);
        CHECK(std::fabs(detCos(a) - std::cos(a)) < 2e-4f);
        float y = std::sin(a) * 3, x = std::cos(a) * 3;
        CHECK(std::fabs(wrapAngle(detAtan2(y, x) - std::atan2(y, x))) < 1e-4f);
    }
}
