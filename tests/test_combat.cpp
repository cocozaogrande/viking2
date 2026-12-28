#include <cstring>

#include "test.h"
using namespace skj;

static const Move& moveBy(const char* id, WeaponId w = WeaponId::SwordShield) {
    for (const Move& m : data().moves)
        if (m.id == id && (m.weapon == w || std::strncmp(id, "ANY", 3) != 0)) return m;
    std::abort();
}

TEST(startup_active_recovery_last_as_listed) {
    Duel d(8);
    d.tick(BtnLight);
    CHECK(d.w.f[0].state == State::Startup);
    int n[3] = {1, 0, 0};
    while (d.w.f[0].state != State::Idle) {
        d.tick();
        if (d.w.f[0].state == State::Startup) n[0]++;
        if (d.w.f[0].state == State::Active) n[1]++;
        if (d.w.f[0].state == State::Recovery) n[2]++;
    }
    CHECK_EQ(n[0], 12);
    CHECK_EQ(n[1], 4);
    CHECK_EQ(n[2], 18);
}

// Plays the move for real and compares who can act first with the declared number.
static int measuredAdvantage(Slot slot, WeaponId weapon, bool block) {
    int a = weapon == WeaponId::SwordShield ? 0 : 1;
    Duel d(1.35f, a, 0);
    if (block) {
        d.hold[1] = BtnBlock;
        d.run(20);
    }
    Vec3 fwd{0, 0, 1};
    d.stick[0] = slot == Slot::FL   ? fwd
                 : slot == Slot::BL ? fwd * -1
                 : slot == Slot::SL ? Vec3{1, 0, 0}
                                    : Vec3{};
    d.tick(slot == Slot::NH ? BtnHeavy : BtnLight);
    d.stick[0] = {};
    State stunned = block ? State::Blockstun : State::Hitstun;
    if (!d.runUntil([&] { return d.w.f[1].state == stunned; }, 80)) return 999;
    int freeA = -1, freeV = -1;
    for (int t = 0; t < 120 && (freeA < 0 || freeV < 0); ++t) {
        d.tick();
        if (freeA < 0 && canAct(d.w.f[0])) freeA = t;
        if (freeV < 0 && canAct(d.w.f[1])) freeV = t;
    }
    return freeV - freeA;
}

TEST(advantage_measured_in_play_matches_the_table) {
    struct Row {
        const char* id;
        Slot slot;
        WeaponId w;
    };
    for (Row r :
         {Row{"SS_L1", Slot::L1, WeaponId::SwordShield}, Row{"SS_FL", Slot::FL, WeaponId::SwordShield},
          Row{"SS_SL", Slot::SL, WeaponId::SwordShield}, Row{"SS_NH", Slot::NH, WeaponId::SwordShield}}) {
        const Move& m = moveBy(r.id);
        CHECK_EQ(measuredAdvantage(r.slot, r.w, false), m.advHit);
        CHECK_EQ(measuredAdvantage(r.slot, r.w, true), m.advBlock);
    }
    CHECK_EQ(measuredAdvantage(Slot::L1, WeaponId::DaneAxe, true), moveBy("DA_L1").advBlock);
}

TEST(damage_uses_zone_and_armor) {
    Duel d(1.3f);
    d.tick(BtnLight);
    CHECK(d.runUntil([&] { return d.count(EventType::Hit) == 1; }));
    const Event* hit = nullptr;
    for (const Event& e : d.events)
        if (e.type == EventType::Hit) hit = &e;
    const Rules& r = data().rules;
    bool head = hit->zone == Zone::Head;
    float zone = head ? r.zoneHead : hit->zone == Zone::Torso ? r.zoneTorso : r.zoneLimb;
    float expect = 10 * zone * data().armor[static_cast<int>(head ? ArmorId::Helmet : ArmorId::Mail)][0];
    CHECK(std::fabs(d.w.f[1].hp - (100 - expect)) < 1e-3f);
}

TEST(block_only_covers_the_front) {
    Duel front(1.3f);
    front.hold[1] = BtnBlock;
    front.run(20);
    front.tick(BtnLight);
    front.run(20);
    CHECK_EQ(front.count(EventType::Block), 1);
    CHECK_EQ(front.w.f[1].hp, 100.0f);
    CHECK(front.w.f[1].posture > 0);

    Duel back(1.3f);
    back.hold[1] = BtnBlock;
    back.run(20);
    back.tick(BtnLight);
    for (int i = 0; i < 20; ++i) {
        back.w.f[1].yaw = 0;
        back.tick();
    }
    CHECK_EQ(back.count(EventType::Block), 0);
    CHECK_EQ(back.count(EventType::Hit), 1);
}

TEST(parry_staggers_and_opens_a_riposte) {
    Duel d(1.3f);
    d.tick(BtnLight);
    d.run(8);
    d.tick(0, BtnBlock);
    CHECK(d.runUntil([&] { return d.count(EventType::Parry) == 1; }, 20));
    CHECK(d.w.f[0].state == State::Stagger);
    CHECK(std::fabs(d.w.f[0].posture - data().rules.parryPosture) < 1);
    CHECK_EQ(d.w.f[1].hp, 100.0f);
    d.tick(0, BtnLight);
    d.run(60);
    CHECK(d.w.f[0].hp < 100);
}

TEST(repeated_block_taps_shrink_the_parry_window) {
    Duel d(8);
    d.tick(BtnBlock);
    CHECK_EQ(d.w.f[0].parryWindow, 10);
    d.run(22);
    d.tick(BtnBlock);
    CHECK_EQ(d.w.f[0].parryWindow, 4);
    d.run(40);
    d.tick(BtnBlock);
    CHECK_EQ(d.w.f[0].parryWindow, 10);
}

TEST(kick_and_grab_beat_block) {
    Duel k(1.1f);
    k.hold[1] = BtnBlock;
    k.run(20);
    k.tick(BtnKick);
    k.run(24);
    CHECK_EQ(k.count(EventType::Block), 0);
    CHECK(k.w.f[1].state == State::Hitstun);

    Duel g(1.0f);
    g.hold[1] = BtnBlock;
    g.run(20);
    g.tick(BtnGrab);
    CHECK(g.runUntil([&] { return g.count(EventType::Throw) == 1; }));
    CHECK(g.w.f[1].hp < 100);
}

TEST(light_beats_grab_startup) {
    Duel d(1.0f, 0, 0);
    d.tick(BtnGrab, BtnLight);
    d.run(40);
    CHECK_EQ(d.count(EventType::GrabStart), 0);
    CHECK(d.w.f[0].hp < 100);
}

TEST(grab_can_be_broken_within_ten_frames) {
    Duel d(1.0f);
    d.tick(BtnGrab);
    CHECK(d.runUntil([&] { return d.w.f[1].state == State::Grabbed; }));
    d.run(5);
    d.tick(0, BtnGrab);
    d.run(3);
    CHECK_EQ(d.count(EventType::GrabBreak), 1);
    d.run(60);
    CHECK_EQ(d.w.f[1].hp, 100.0f);
}

TEST(perfect_dodge_spends_instinct_and_opens_punish) {
    Duel d(1.3f);
    d.tick(BtnLight);
    d.run(5);
    d.stick[1] = {1, 0, 0};
    d.tick(0, BtnDodge);
    d.run(20);
    CHECK_EQ(d.count(EventType::PerfectDodge), 1);
    CHECK_EQ(d.w.f[1].instinct, 2);
    CHECK_EQ(d.w.f[1].hp, 100.0f);
    CHECK_EQ(d.w.f[0].lenRecovery, 18 + 20);
}

TEST(feint_only_before_frame_14) {
    Duel early(8);
    early.tick(BtnHeavy);
    early.run(9);
    early.tick(BtnDodge);
    CHECK_EQ(early.count(EventType::Feint), 1);
    early.run(8);
    CHECK(canAct(early.w.f[0]));
    Duel late(8);
    late.tick(BtnHeavy);
    late.run(16);
    late.tick(BtnDodge);
    late.run(2);
    CHECK_EQ(late.count(EventType::Feint), 0);
    CHECK(late.w.f[0].state == State::Startup);
}

TEST(whiffs_flow_on_only_late) {
    Duel d(8);
    d.tick(BtnLight);
    CHECK(d.runUntil([&] { return d.w.f[0].state == State::Recovery; }));
    d.tick(BtnLight);
    d.run(4);
    CHECK(d.w.f[0].state == State::Recovery);
    CHECK_EQ(d.w.f[0].swing, 1);
    d.run(10);
    CHECK_EQ(d.w.f[0].swing, 2);
}

TEST(light_string_combos_and_scales) {
    Duel d(1.2f);
    for (int i = 0; i < 130; ++i) d.tick(i % 6 == 0 ? BtnLight : 0);
    int hits = 0;
    int top = 0;
    for (const Event& e : d.events) hits += e.type == EventType::Hit;
    Duel again(1.2f);
    for (int i = 0; i < 130; ++i) {
        again.tick(i % 6 == 0 ? BtnLight : 0);
        top = std::max(top, again.w.f[1].combo);
    }
    CHECK(hits >= 3);
    CHECK(top >= 3);
    CHECK(top <= 5);
}

TEST(posture_break_gives_ninety_frames) {
    Duel d(1.3f);
    d.hold[1] = BtnBlock;
    d.run(20);
    d.w.f[1].posture = 95;
    d.tick(BtnLight);
    CHECK(d.runUntil([&] { return d.count(EventType::PostureBreak) == 1; }));
    CHECK(d.w.f[1].state == State::Stagger);
    CHECK_EQ(d.w.f[1].stun, 90);
}

TEST(hold_turns_heavy_into_charged_heavy) {
    Duel d(8);
    d.hold[0] = BtnHeavy;
    d.run(20);
    CHECK(data().moves[d.w.f[0].move].slot == Slot::HH);
    CHECK_EQ(d.w.f[0].lenStartup, 44);
}

TEST(dane_axe_armor_absorbs_lights) {
    Duel d(1.4f);
    d.tick(0, BtnHeavy);
    d.run(4);
    d.tick(BtnLight);
    d.run(45);
    CHECK_EQ(d.count(EventType::Absorb), 1);
    CHECK(d.w.f[1].hp < 100);
    CHECK(d.w.f[0].hp < 100);
}

TEST(dane_axe_is_weak_point_blank) {
    auto dealt = [](float distance) {
        Duel d(distance, 1, 0);
        d.stick[0] = {1, 0, 0};
        d.tick(BtnLight);
        d.stick[0] = {};
        d.run(45);
        return 100 - d.w.f[1].hp;
    };
    CHECK(dealt(0.7f) > 0);
    CHECK(dealt(0.7f) < dealt(1.7f));
}

TEST(sword_counter_stance_answers_melee) {
    Duel d(1.3f);
    d.stick[0] = {0, 0, -1};
    d.tick(BtnHeavy);
    d.stick[0] = {};
    d.tick(0, BtnLight);
    d.run(50);
    CHECK_EQ(d.count(EventType::Counter), 1);
    CHECK_EQ(d.w.f[0].hp, 100.0f);
    CHECK(d.w.f[1].hp < 100);
}

TEST(mirror_match_trades_on_the_same_tick) {
    Duel d(1.3f, 0, 0);
    d.tick(BtnLight, BtnLight);
    d.run(60);
    CHECK_EQ(d.w.f[0].hp, d.w.f[1].hp);
    CHECK(d.w.f[0].hp < 100);
    d.w.f[0].hp = d.w.f[1].hp = 1;
    d.runUntil([&] { return canAct(d.w.f[0]) && canAct(d.w.f[1]); });
    d.stick[0] = {0, 0, 1};
    d.stick[1] = {0, 0, -1};
    d.tick(BtnLight, BtnLight);
    d.run(60);
    CHECK_EQ(d.w.winner, 2);
}

TEST(stamina_empty_means_winded) {
    Duel d(8);
    d.w.f[0].stamina = 5;
    d.tick(BtnLight);
    CHECK_EQ(d.w.f[0].winded, 1);
    d.run(60);
    CHECK_EQ(d.w.f[0].winded, 1);
    d.tick(BtnDodge);
    CHECK(d.w.f[0].state != State::Dodge);
    d.run(120);
    CHECK_EQ(d.w.f[0].winded, 0);
}

TEST(execution_needs_fury_and_an_opening) {
    Duel d(1.4f);
    d.w.f[0].fury = 100;
    d.w.f[1].hp = 20;
    d.tick(BtnExec);
    CHECK(d.w.f[0].state == State::Execution);
    CHECK(d.w.f[1].state == State::Execution);
    d.run(200);
    CHECK_EQ(d.w.winner, 0);

    Duel b(1.4f);
    b.w.f[0].fury = 100;
    b.tick(BtnExec);
    CHECK(b.w.f[0].berserk > 0);
    CHECK(b.w.f[0].state != State::Execution);
}

TEST(simultaneous_executions_cancel_out) {
    Duel d(1.4f, 0, 0);
    for (Fighter& f : d.w.f) f.fury = 100, f.hp = 20;
    d.tick(BtnExec, BtnExec);
    CHECK(d.w.f[0].state == State::Recovery && d.w.f[1].state == State::Recovery);
    CHECK(d.w.f[0].fury < 100 && d.w.f[1].fury < 100);
    d.run(40);
    CHECK(canAct(d.w.f[0]) && canAct(d.w.f[1]));
}

TEST(buffer_survives_hit_stop) {
    Duel d(1.2f);
    d.tick(BtnLight);
    d.runUntil([&] { return d.w.hitStop > 0; });
    d.tick(BtnLight);
    d.run(16);
    CHECK_EQ(d.w.f[0].swing, 2);
}

TEST(charge_crosses_five_metres_and_blocks_out) {
    Duel d(14);
    float z = d.w.f[0].pos.z;
    d.tick(BtnCharge);
    d.run(24);
    CHECK(std::fabs(d.w.f[0].pos.z - z - 9.0f) < 0.6f);
    Duel b(9);
    b.tick(BtnCharge);
    b.run(12);
    b.tick(BtnBlock);
    CHECK(b.w.f[0].state == State::Parry);
}

TEST(jump_apex_and_landing) {
    Duel d(8);
    float top = 0;
    for (int i = 0; i < 70; ++i) {
        d.tick(i < 30 ? BtnJump : 0);
        top = std::max(top, d.w.f[0].pos.y);
    }
    CHECK(top > 2.35f && top < 2.8f);
    CHECK_EQ(d.w.f[0].pos.y, 0.0f);
    CHECK(canAct(d.w.f[0]));
}

TEST(short_press_jumps_lower) {
    Duel d(8);
    d.tick(BtnJump);
    float top = 0;
    for (int i = 0; i < 70; ++i) {
        d.tick();
        top = std::max(top, d.w.f[0].pos.y);
    }
    CHECK(top > 0.6f && top < 1.8f);
}

TEST(second_jump_goes_higher_and_a_third_is_refused) {
    Duel d(8);
    float top = 0;
    int jumps = 0;
    for (int i = 0; i < 110; ++i) {
        d.tick((i < 18 || (i >= 20 && i < 45) || (i >= 48 && i < 60)) ? BtnJump : 0);
        top = std::max(top, d.w.f[0].pos.y);
        jumps = std::max(jumps, d.w.f[0].jumps);
    }
    CHECK(top > 3.3f);
    CHECK_EQ(jumps, 2);
    CHECK_EQ(d.w.f[0].pos.y, 0.0f);
}

TEST(air_dash_flies_level_once) {
    Duel d(8);
    for (int i = 0; i < 20; ++i) d.tick(BtnJump);
    float y = d.w.f[0].pos.y;
    d.tick(BtnDodge);
    CHECK(d.w.f[0].state == State::Dodge);
    d.run(6);
    CHECK(std::fabs(d.w.f[0].pos.y - y) < 0.05f);
    d.run(12);
    CHECK(d.w.f[0].state == State::Jump);
    d.tick(BtnDodge);
    CHECK(d.w.f[0].state == State::Jump);
}

TEST(rocks_hold_a_fighter_and_block_the_sides) {
    CHECK_EQ(floorAt({7.0f, 1.4f, 3.6f}), 1.4f);
    CHECK_EQ(floorAt({7.0f, 0.0f, 3.6f}), 0.0f);
    Duel d(8);
    d.w.f[0].pos = {7.0f, 3.0f, 3.6f};
    d.run(60);
    CHECK_EQ(d.w.f[0].pos.y, 1.4f);
    d.w.f[0].pos = {7.0f, 0.0f, 3.6f};
    d.tick();
    CHECK(length(flat(d.w.f[0].pos - Vec3{7.0f, 0, 3.6f})) > 1.7f);
}

TEST(getup_options) {
    for (int option = 0; option < 3; ++option) {
        Duel d(1.0f);
        d.tick(BtnGrab);
        d.runUntil([&] { return d.w.f[1].state == State::Knockdown; });
        if (option == 1) d.hold[1] = BtnLight;
        if (option == 2) d.stick[1] = {1, 0, 0};
        CHECK(d.runUntil([&] { return d.w.f[1].state != State::Knockdown; }));
        State s = d.w.f[1].state;
        CHECK(s == (option == 0 ? State::Getup : option == 1 ? State::Startup : State::Dodge));
        CHECK_EQ(d.w.illegalTransitions, 0);
    }
}

TEST(transition_table_rejects_nonsense) {
    CHECK(!transitionAllowed(State::Dead, State::Idle));
    CHECK(!transitionAllowed(State::Active, State::Dodge));
    CHECK(!transitionAllowed(State::Hitstun, State::Startup));
    CHECK(!transitionAllowed(State::Stagger, State::Block));
    CHECK(transitionAllowed(State::Startup, State::Dodge));
    for (int s = 0; s < static_cast<int>(State::COUNT); ++s)
        if (static_cast<State>(s) != State::Dead && static_cast<State>(s) != State::Getup)
            CHECK(transitionAllowed(static_cast<State>(s), State::Dead));
}

TEST(blade_sweep_does_not_tunnel) {
    for (const Move& m : data().moves) {
        if (m.cls == MoveClass::Counter || m.cls == MoveClass::Grab) continue;
        int warrior = m.weapon == WeaponId::SwordShield ? 0 : 1;
        World w = makeDuel(data(), warrior, 0, 1);
        float widest = 0;
        for (int i = 0; i < m.active * 8; ++i) {
            Capsule a = bladeAt(data(), w.f[0], m, static_cast<float>(i) / static_cast<float>(m.active * 8));
            Capsule b =
                bladeAt(data(), w.f[0], m, static_cast<float>(i + 1) / static_cast<float>(m.active * 8));
            widest = std::max(widest, length(a.b - b.b));
        }
        CHECK(widest < 0.42f);
    }
}

namespace {
// Presses a button in the first tick in which the attacker can still use it.
bool airString(Duel& d, int lights) {
    d.tick(BtnLight);
    auto touched = [&] { return d.w.f[0].state == State::Recovery && d.w.f[0].contact == Contact::Hit; };
    auto next = [&](uint16_t b) {
        if (!d.runUntil(touched, 80)) return false;
        int before = d.w.f[0].swing;
        return d.runUntil(
            [&] {
                if (d.w.f[0].swing != before || d.w.f[0].state == State::Jump) return true;
                d.tick(b);
                return d.w.f[0].swing != before || d.w.f[0].state == State::Jump;
            },
            40);
    };
    if (!next(BtnLight) || !next(BtnHeavy)) return false;
    if (!d.runUntil([&] { return d.w.f[1].state == State::Launched; }, 60)) return false;
    if (!next(BtnJump)) return false;
    d.tick();
    d.tick(BtnLight);
    for (int i = 1; i < lights; ++i)
        if (!next(BtnLight)) return false;
    return next(BtnHeavy) && d.runUntil([&] { return d.w.f[1].state == State::Knockdown; }, 60);
}
}  // namespace

TEST(launcher_leads_into_an_air_string_and_a_slam) {
    for (int who : {0, 1}) {
        Duel d(1.3f, who, 1 - who);
        d.w.f[1].hp = 1000;
        CHECK(airString(d, 3));
        CHECK_EQ(d.w.f[1].combo, 7);
        CHECK_EQ(d.count(EventType::Launch), 1);
        d.run(40);
        CHECK_EQ(d.count(EventType::Slam), 1);
        CHECK_EQ(d.w.f[0].pos.y, 0.0f);
        CHECK_EQ(d.w.illegalTransitions, 0);
        CHECK(1000 - d.w.f[1].hp < 75);
    }
}

TEST(launched_fighter_can_escape_when_left_alone) {
    Duel d(1.3f);
    d.hold[0] = BtnBlock;
    d.run(20);
    d.tick(BtnHeavy);
    CHECK(d.runUntil([&] { return d.w.f[1].state == State::Launched; }, 60));
    d.hold[0] = 0;
    d.run(static_cast<int>(data().rules.airTech) + 20);
    d.tick(0, BtnDodge);
    d.run(2);
    CHECK_EQ(d.count(EventType::AirTech), 1);
    CHECK(d.w.f[1].state == State::Dodge);
    d.run(120);
    CHECK_EQ(d.w.f[1].pos.y, 0.0f);
    CHECK_EQ(d.w.illegalTransitions, 0);
}

TEST(four_lights_connect_with_the_sword) {
    Duel d(1.3f);
    d.w.f[1].hp = 1000;
    for (int i = 0; i < 160; ++i) d.tick(i % 6 == 0 ? BtnLight : 0);
    int most = 0;
    for (const auto& e : d.events) most += e.type == EventType::Hit;
    CHECK(most >= 4);
    CHECK_EQ(d.count(EventType::Slam), 0);
}

// Players hold the stick toward the foe and mash. That must give a string for every warrior.
TEST(mashing_light_while_walking_forward_makes_a_string) {
    for (int who = 0; who < 3; ++who)
        for (int rhythm : {5, 8, 11, 15, 19}) {
            Duel d(3.0f, who, 1);
            d.stick[0] = {0, 0, 1};
            int best = 0;
            for (int i = 0; i < 170; ++i) {
                d.tick(i > 12 && i % rhythm == 0 ? BtnLight : 0);
                best = std::max(best, d.w.f[1].combo);
            }
            if (best < 3) std::printf("  warrior %d rhythm %d best %d\n", who, rhythm, best);
            CHECK(best >= 3);
        }
}

TEST(forward_light_light_heavy_launches) {
    for (int who = 0; who < 3; ++who) {
        Duel d(2.0f, who, 1);
        d.stick[0] = {0, 0, 1};
        for (int k = 0; k < 2; ++k) {
            int before = d.w.f[1].combo;
            d.tick(BtnLight);
            CHECK(d.runUntil([&] { return d.w.f[1].combo > before; }, 60));
        }
        d.tick(BtnHeavy);
        CHECK(d.runUntil([&] { return d.w.f[1].state == State::Launched; }, 60));
    }
}

TEST(a_thrown_spear_hits_from_afar_and_runs_out) {
    Duel d(10);
    d.tick(BtnThrow);
    CHECK(d.runUntil([&] { return d.count(EventType::Hit) == 1; }, 80));
    CHECK(d.w.f[1].hp < 100);
    CHECK_EQ(d.w.f[0].spears, 2);
    for (int k = 0; k < 4; ++k) {
        d.runUntil([&] { return canAct(d.w.f[0]); });
        d.tick(BtnThrow);
        d.run(30);
    }
    CHECK_EQ(d.w.f[0].spears, 0);
    CHECK_EQ(d.count(EventType::Hurl), 3);
    d.run(static_cast<int>(data().rules.spearTicks) + 5);
    CHECK(d.w.f[0].spears >= 1);
}

TEST(a_thrown_spear_can_be_blocked_and_sidestepped) {
    Duel guard(10);
    guard.hold[1] = BtnBlock;
    guard.run(20);
    guard.tick(BtnThrow);
    guard.run(70);
    CHECK_EQ(guard.count(EventType::Block), 1);
    CHECK_EQ(guard.count(EventType::Hit), 0);
    CHECK(guard.w.f[1].hp == 100);

    Duel side(10);
    side.tick(BtnThrow);
    CHECK(side.runUntil([&] { return side.count(EventType::Hurl) == 1; }));
    side.stick[1] = {1, 0, 0};
    side.tick(0, BtnDodge);
    side.run(70);
    CHECK_EQ(side.count(EventType::Hit), 0);
    CHECK_EQ(side.count(EventType::Stick), 1);
}

TEST(a_grab_hoists_the_victim_and_throws_it_where_the_stick_points) {
    Duel d(1.0f);
    d.tick(BtnGrab);
    CHECK(d.runUntil([&] { return d.w.f[1].state == State::Grabbed; }));
    d.stick[0] = {1, 0, 0};
    float top = 0;
    CHECK(d.runUntil([&] {
        top = std::max(top, d.w.f[1].pos.y);
        return d.count(EventType::Throw) == 1;
    }));
    CHECK(top > 0.9f);
    Vec3 from = d.w.f[1].pos;
    CHECK(d.runUntil([&] { return d.w.f[1].state == State::Knockdown; }));
    CHECK(d.w.f[1].pos.x - from.x > 3.0f);
    CHECK_EQ(d.w.illegalTransitions, 0);
}
