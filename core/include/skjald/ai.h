#pragma once
#include "skjald/sim.h"

namespace skj {

// Plays through the same InputFrame as a human and sees the opponent only after its reaction delay.
class Brain {
  public:
    Brain(int difficulty, uint64_t seed) : difficulty_(difficulty), rng_(seed) {}
    InputFrame think(const GameData& gd, const World& w, int self);
    const char* decision() const { return decision_; }
    int reactionTicks() const { return delay_; }

  private:
    struct Percept {
        State state = State::Idle;
        int move = -1, frame = 0, swing = 0;
        Contact contact = Contact::None;
        Vec3 pos;
        float hp = 100;
        int broken = 0;
    };
    enum class Mode { Hold, Approach, StrafeLeft, StrafeRight, Retreat, Guard, Breathe };

    Percept perceive(const GameData& gd, const World& w, int self);
    void press(uint16_t button, Vec3 stick, const char* why);
    void react(const GameData& gd, const World& w, int self, const Percept& p, float dist, Vec3 to);
    void followUp(const GameData& gd, const Fighter& me);
    void choose(const GameData& gd, const Fighter& me, const Percept& p, float dist, Vec3 to);
    Vec3 modeStick(const GameData& gd, const Fighter& me, Vec3 to, float dist) const;

    static constexpr int kMemory = 64;
    int difficulty_;
    Rng rng_;
    Percept history_[kMemory];
    int delay_ = 20;
    Mode mode_ = Mode::Hold;
    int modeTicks_ = 30;
    int seenSwing_ = 0, punishedSwing_ = 0, ownSwing_ = 0, chargeSeen_ = 0, grabbedSeen_ = 0, shotSeen_ = 0;
    int parryAt_ = -1, dodgeAt_ = -1, feintAt_ = -1;
    Vec3 dodgeStick_;
    int guardUntil_ = -1, heavyUntil_ = -1;
    int getupChoice_ = -1;
    float seenAttacks_[static_cast<int>(Slot::COUNT)] = {};
    float seenTotal_ = 0, seenGuard_ = 0, seenTicks_ = 1;
    uint16_t buttons_ = 0;
    Vec3 stick_;
    const char* decision_ = "observe";
};

}  // namespace skj
