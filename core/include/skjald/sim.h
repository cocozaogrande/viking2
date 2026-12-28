#pragma once
#include <vector>

#include "skjald/data.h"
#include "skjald/math.h"

namespace skj {

enum Button : uint16_t {
    BtnLight = 1 << 0,
    BtnHeavy = 1 << 1,
    BtnDodge = 1 << 2,
    BtnBlock = 1 << 3,
    BtnCharge = 1 << 4,
    BtnGrab = 1 << 5,
    BtnKick = 1 << 6,
    BtnExec = 1 << 7,
    BtnJump = 1 << 8,
    BtnBreath = 1 << 9,
    BtnSprint = 1 << 10,
    BtnThrow = 1 << 11,
};
inline constexpr int kButtonCount = 12;

// The stick is in world space, so replays do not depend on the camera.
struct InputFrame {
    int8_t mx = 0, mz = 0;
    uint16_t buttons = 0;
    bool operator==(const InputFrame&) const = default;
};
InputFrame makeInput(Vec3 worldStick, uint16_t buttons);

enum class State : int32_t {
    Idle,
    Move,
    Jump,
    Startup,
    Active,
    Recovery,
    Charge,
    Block,
    Parry,
    Dodge,
    Breath,
    Hitstun,
    Blockstun,
    Stagger,
    Knockdown,
    Getup,
    Grab,
    Grabbed,
    Execution,
    Dead,
    Launched,
    COUNT
};
const char* stateName(State s);
bool transitionAllowed(State from, State to);

enum class Contact : int32_t { None, Blocked, Hit, Parried, Evaded };
enum class Intent : int32_t { Neutral, Forward, Back, Side };

// Every member is 4 bytes wide: the state hash covers raw memory and must not see padding.
struct Fighter {
    int32_t warrior = 0;
    WeaponId weapon = WeaponId::SwordShield;
    State state = State::Idle;
    int32_t frame = 0;
    int32_t move = -1;
    int32_t swing = 0;  // increments per attack
    Contact contact = Contact::None;
    int32_t lenStartup = 0, lenActive = 0, lenRecovery = 0;
    int32_t stun = 0;
    int32_t broken = 0;  // current stagger comes from a posture break
    Vec3 pos, vel, push;
    float yaw = 0;
    float warp = 0;
    float hp = 0, stamina = 0, posture = 0, fury = 0, shield = 0;
    float legDamage = 0, armDamage = 0;
    int32_t regenDelay = 0, postureDelay = 0;
    int32_t winded = 0;
    int32_t instinct = 0, instinctTimer = 0;
    int32_t berserk = 0, exhaust = 0;
    int32_t combo = 0;  // hits taken since last being able to act
    int32_t groundHit = 0, wallSplat = 0;
    int32_t parryWindow = 0, sinceBlockTap = 0;
    int32_t riposte = 0;
    Vec3 dodgeDir;
    float dodgeDist = 0;
    int32_t dodgeChain = 0;
    int32_t performer = 0;  // executing or grabbing, as opposed to the victim
    int32_t bufAge[kButtonCount] = {};
    float bufX[kButtonCount] = {}, bufZ[kButtonCount] = {};
    int32_t jumps = 0;    // 0 on the ground, 1 after a jump, 2 after the second one
    int32_t airDash = 0;  // spent until landing
    int32_t hover = 0;    // ticks of slow falling left while trading blows in the air
    int32_t held = 0;
    int32_t spears = 0, spearTimer = 0;  // throwing spears at hand
    float stickX = 0, stickZ = 0;
};

// Rocks inside the ring that a fighter can stand on. Their sides are solid.
struct Platform {
    float x, z, radius, height;
};
inline constexpr Platform kPlatforms[] = {{7.0f, 3.6f, 1.7f, 1.4f},
                                          {-7.0f, -3.6f, 1.7f, 1.4f},
                                          {-6.6f, 4.4f, 1.4f, 2.3f},
                                          {6.6f, -4.4f, 1.4f, 2.3f}};
// Height of the ground under a point, for someone whose feet are at y.
float floorAt(Vec3 p);
inline bool aloft(const Fighter& f) { return f.pos.y > floorAt(f.pos) + 0.01f; }

// A spear in flight.
struct Shot {
    int32_t live = 0;  // ticks left, 0 when unused
    int32_t owner = 0;
    int32_t move = 0;
    int32_t id = 0;
    int32_t dodged = 0;
    Vec3 pos, vel;
};
inline constexpr int kShots = 6;

struct World {
    int32_t tick = 0;
    int32_t hitStop = 0;
    int32_t over = 0;
    int32_t winner = -1;  // 0 or 1, 2 = both fell on the same tick
    int32_t illegalTransitions = 0;
    int32_t stateTimeouts = 0;
    int32_t thrown = 0;
    Fighter f[2];
    Shot shots[kShots];
};

enum class EventType : int32_t {
    Swing,
    Hit,
    Block,
    Parry,
    Counter,
    PerfectDodge,
    PostureBreak,
    ShieldBreak,
    WallBounce,
    WallSplat,
    Charge,
    Dodge,
    Feint,
    Jump,
    Land,
    GrabStart,
    GrabBreak,
    Throw,
    Execution,
    ExecutionContact,
    Berserk,
    Exhausted,
    Winded,
    Absorb,
    Unblockable,
    Death,
    StepRun,
    Launch,
    Slam,
    AirTech,
    Hurl,
    Stick
};
struct Event {
    EventType type;
    int actor;  // who caused it
    int move = -1;
    Vec3 pos;
    Vec3 dir;
    Zone zone = Zone::Torso;
    float amount = 0;
};
using Events = std::vector<Event>;

World makeDuel(const GameData& gd, int warriorA, int warriorB, float distance = 5.0f);
void step(const GameData& gd, World& w, const InputFrame in[2], Events* events = nullptr);
uint64_t hashWorld(const World& w);

struct Hurtbox {
    Capsule c;
    Zone zone;
};
int hurtboxes(const Fighter& f, Hurtbox out[8]);
// u runs 0..1 across the active frames.
Capsule bladeAt(const GameData& gd, const Fighter& f, const Move& m, float u);
Intent stickIntent(const Fighter& f, Vec3 target, float x, float z);
bool canAct(const Fighter& f);
bool hasShield(const GameData& gd, const Fighter& f);

// Turns variable render time into fixed ticks.
class FixedStepper {
  public:
    int advance(double dt) {
        acc_ = std::min(acc_ + dt, 0.25);
        int n = 0;
        while (acc_ >= 1.0 / kTickRate - 1e-9) {
            acc_ -= 1.0 / kTickRate;
            ++n;
        }
        return n;
    }
    float alpha() const { return clamp01(static_cast<float>(acc_ * kTickRate)); }

  private:
    double acc_ = 0;
};

}  // namespace skj
