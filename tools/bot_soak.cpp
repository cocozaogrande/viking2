// Accelerated bot duels. Reports softlocks, illegal states, over-long combos and win rates.
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <thread>

#include "skjald/ai.h"

using namespace skj;

struct Tally {
    int duels = 0, wins[2] = {0, 0}, draws = 0, timeouts = 0, illegal = 0, stuck = 0, outside = 0,
        maxCombo = 0;
    long ticks = 0;
    int hits[2] = {}, blocks = 0, parries = 0, perfects = 0, breaks = 0, executions = 0, throws = 0,
        counters = 0;
    long swings = 0;
    std::vector<long> used;
    void add(const Tally& o) {
        duels += o.duels;
        draws += o.draws;
        timeouts += o.timeouts;
        illegal += o.illegal;
        stuck += o.stuck;
        outside += o.outside;
        ticks += o.ticks;
        blocks += o.blocks;
        parries += o.parries;
        perfects += o.perfects;
        breaks += o.breaks;
        executions += o.executions;
        throws += o.throws;
        counters += o.counters;
        swings += o.swings;
        for (int i = 0; i < 2; ++i) wins[i] += o.wins[i], hits[i] += o.hits[i];
        maxCombo = std::max(maxCombo, o.maxCombo);
        used.resize(std::max(used.size(), o.used.size()));
        for (size_t i = 0; i < o.used.size(); ++i) used[i] += o.used[i];
    }
};

static Tally duel(const GameData& gd, int a, int b, int level, uint64_t seed) {
    Tally t;
    t.used.resize(gd.moves.size());
    World w = makeDuel(gd, a, b);
    Brain brain[2] = {Brain(level, seed * 2 + 1), Brain(level, seed * 2 + 2)};
    Events ev;
    const int limit = kTickRate * 300;
    while (!w.over && w.tick < limit) {
        InputFrame in[2] = {brain[0].think(gd, w, 0), brain[1].think(gd, w, 1)};
        ev.clear();
        step(gd, w, in, &ev);
        for (const Event& e : ev) switch (e.type) {
                case EventType::Swing:
                    t.swings++;
                    t.used[e.move]++;
                    break;
                case EventType::Hit:
                    t.hits[e.actor]++;
                    break;
                case EventType::Block:
                    t.blocks++;
                    break;
                case EventType::Parry:
                    t.parries++;
                    break;
                case EventType::PerfectDodge:
                    t.perfects++;
                    break;
                case EventType::PostureBreak:
                    t.breaks++;
                    break;
                case EventType::Execution:
                    t.executions++;
                    break;
                case EventType::Throw:
                    t.throws++;
                    break;
                case EventType::Counter:
                    t.counters++;
                    break;
                default:
                    break;
            }
        for (const Fighter& f : w.f) {
            t.maxCombo = std::max(t.maxCombo, f.combo);
            bool bad =
                !(length(flat(f.pos)) <= gd.rules.arenaRadius + 0.01f) || !(f.pos.y >= 0 && f.pos.y < 8);
            t.outside += bad;
        }
    }
    t.duels = 1;
    t.ticks = w.tick;
    t.timeouts = !w.over;
    t.illegal = w.illegalTransitions;
    t.stuck = w.stateTimeouts;
    if (w.winner == 2)
        t.draws = 1;
    else if (w.winner >= 0)
        t.wins[w.winner] = 1;
    return t;
}

int main(int argc, char** argv) {
    int duels = 10000;
    bool check = false, moves = false;
    for (int i = 1; i < argc; ++i) {
        if (!std::strcmp(argv[i], "--duels") && i + 1 < argc) duels = std::atoi(argv[++i]);
        if (!std::strcmp(argv[i], "--check")) check = true;
        if (!std::strcmp(argv[i], "--moves")) moves = true;
    }
    GameData gd;
    std::string error;
    if (!loadGameData(SKJ_DATA_DIR, gd, error)) {
        std::printf("data error: %s\n", error.c_str());
        return 2;
    }
    struct Pair {
        int a, b, level;
    };
    std::vector<Pair> pairs;
    int n = static_cast<int>(gd.warriors.size());
    for (int level = 0; level < static_cast<int>(gd.difficulties.size()); ++level)
        for (int a = 0; a < n; ++a)
            for (int b = a; b < n; ++b) pairs.push_back({a, b, level});
    std::vector<Tally> results(pairs.size());
    std::mutex m;
    std::atomic<int> next{0};
    auto start = std::chrono::steady_clock::now();
    auto worker = [&] {
        for (int i; (i = next++) < duels;) {
            size_t p = static_cast<size_t>(i) % pairs.size();
            // Seats alternate so that a side bias cannot pass for a weapon advantage.
            bool swap = (static_cast<size_t>(i) / pairs.size()) % 2;
            Pair q = pairs[p];
            Tally t = duel(gd, swap ? q.b : q.a, swap ? q.a : q.b, q.level, static_cast<uint64_t>(i) + 1);
            if (swap) std::swap(t.wins[0], t.wins[1]), std::swap(t.hits[0], t.hits[1]);
            std::lock_guard lock(m);
            results[p].add(t);
        }
    };
    std::vector<std::thread> pool;
    for (unsigned i = 0; i < std::max(1u, std::thread::hardware_concurrency()); ++i)
        pool.emplace_back(worker);
    for (auto& t : pool) t.join();
    double secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();

    Tally all;
    bool balanced = true;
    std::printf("%-22s %-10s %6s %7s %6s %6s %6s %6s %6s %6s %6s\n", "pair", "level", "duels", "win A%",
                "secs", "block", "parry", "break", "exec", "throw", "combo");
    for (size_t i = 0; i < pairs.size(); ++i) {
        const Tally& t = results[i];
        if (!t.duels) continue;
        const Pair& p = pairs[i];
        double rate = 100.0 * (t.wins[0] + 0.5 * t.draws) / t.duels, k = 1.0 / t.duels;
        if (p.a != p.b && t.duels >= 200 && (rate > 60 || rate < 40)) balanced = false;
        std::printf("%-22s %-10s %6d %7.1f %6.1f %6.1f %6.1f %6.2f %6.2f %6.2f %6d\n",
                    (gd.warriors[p.a].id + "/" + gd.warriors[p.b].id).c_str(),
                    gd.difficulties[p.level].id.c_str(), t.duels, rate, t.ticks * k / kTickRate, t.blocks * k,
                    t.parries * k, t.breaks * k, t.executions * k, t.throws * k, t.maxCombo);
        all.add(t);
    }
    std::printf(
        "total %d duels in %.1fs | softlocks %d | illegal transitions %d | state timeouts %d | out of "
        "bounds %d | longest combo %d\n",
        all.duels, secs, all.timeouts, all.illegal, all.stuck, all.outside, all.maxCombo);
    if (moves)
        for (size_t i = 0; i < gd.moves.size(); ++i)
            std::printf("  %-12s %d %6.2f per duel\n", gd.moves[i].id.c_str(),
                        static_cast<int>(gd.moves[i].weapon), static_cast<double>(all.used[i]) / all.duels);
    bool ok = !all.timeouts && !all.illegal && !all.stuck && !all.outside &&
              all.maxCombo <= static_cast<int>(gd.rules.maxCombo) && balanced;
    if (!balanced) std::printf("BALANCE: a pair is outside 40/60\n");
    return check && !ok ? 1 : 0;
}
