#pragma once
#include <array>
#include <cstdint>
#include <functional>
#include <map>
#include <string>
#include <vector>

namespace skj {

using CsvRow = std::map<std::string, std::string>;
// First non-comment line is the header. Lines starting with '#' are ignored.
bool parseCsv(const std::string& text, std::vector<CsvRow>& out, std::string& error);
// Engines supply their own reader, because packaged data is not on the file system.
using FileReader = std::function<bool(const std::string& path, std::string& out)>;
bool readFile(const std::string& path, std::string& out);

enum class WeaponId : int32_t { SwordShield, DaneAxe, Spear, COUNT };
enum class DamageType : int32_t { Cut, Pierce, Blunt, COUNT };
enum class ArmorId : int32_t { Cloth, Leather, Mail, Helmet, COUNT };
enum class Zone : int32_t { Head, Torso, Arms, Legs, COUNT };
enum class MoveClass : int32_t { Light, Heavy, Kick, Grab, Counter, Riposte, Throw };
enum class Reaction : int32_t { Flinch, Knockback, Stagger, Knockdown, Launch };

enum class Slot : int32_t {
    L1,
    L2,
    L3,
    FL,
    BL,
    SL,
    NH,
    HH,
    FH,
    BH,
    RL,
    RH,
    JL,
    JH,
    Riposte,
    Kick,
    Grab,
    Rise,
    L4,
    Launch,
    JL2,
    JL3,
    Throw,
    COUNT,
    None = -1
};

// The path both drives the hit sweep and is what the presentation layer must animate.
struct BladePath {
    float yaw0, yaw1;      // degrees, relative to facing
    float pitch0, pitch1;  // degrees, positive is up
    float ext0, ext1;      // fraction of reach
    float pivot;           // hand height, metres
};

struct Move {
    std::string id;
    WeaponId weapon;
    Slot slot;
    MoveClass cls;
    DamageType type;
    Reaction reaction;
    int startup, active, recovery;
    float damage, posture, stamina;
    int hitstun, blockstun;
    int advHit, advBlock, tipAdv;  // advHit only binds when reaction is Flinch
    float reach, minReach, lunge;
    float pushHit, pushBlock;
    int cancelFrom;  // recovery frame from which cancelTo opens after contact
    std::vector<Slot> cancelTo;
    int armorFrom, armorTo;  // startup frames that ignore flinch from lights
    float shieldDamage, chip;
    BladePath path;
    int hitStop;
    float shake;

    float maxRange() const { return reach + lunge + 0.2f; }
    int total() const { return startup + active + recovery; }
};

struct Weapon {
    std::string id;
    bool shield;
    float blockArc;  // degrees
    int parryWindow;
    float blockStaminaMul, blockPostureMul;
    float bladeRadius;
};

struct Warrior {
    std::string id;
    WeaponId weapon;
    ArmorId body, head;
    float moveSpeedMul;
    float aggression, patience, defense, spacing, grabRate, chargeRate;
};

struct Difficulty {
    std::string id;
    float reactionMs, reactionVarMs;
    float parry, feint, punish, adapt;
    int tokens;
    float decisionGap;  // mean ticks between neutral decisions
    float comboSkill;
};

// clang-format off
#define SKJ_RULES(X)                                                                                        \
    X(hpMax)                                                                                                \
    X(staminaMax)                                                                                           \
    X(staminaRegen) X(staminaRegenDelay) X(breathRegen) X(breathWindup) X(dodgeCost) X(chargeCost) X(       \
        sprintCost) X(jumpCost) X(blockCostMin) X(blockCostMax) X(windedUntil) X(windedSlow) X(postureMax)  \
        X(postureDecay) X(postureDecayDelay) X(postureHitMul) X(parryPosture) X(breakStagger) X(            \
            parriedStagger) X(instinctMax) X(instinctTicks) X(perfectWindow) X(perfectPunish) X(furyMax)    \
            X(furyDealt) X(furyTaken) X(furyParry) X(berserkTicks) X(exhaustTicks) X(berserkSpeed)          \
                X(parrySpamTicks) X(parrySpamWindow) X(parryMiss) X(riposteWindow) X(bufferTicks) X(        \
                    coyoteTicks) X(jumpBuffer) X(dodgeStartup) X(dodgeInvuln) X(dodgeRecovery) X(dodgeDist) \
                    X(rollDist) X(dodgeCancelFrac) X(feintBefore) X(feintTicks) X(holdConvert)              \
                        X(chargeStartup) X(chargeTravel) X(chargeRecovery) X(chargeDist) X(walkSpeed)       \
                            X(strafeSpeed) X(jogSpeed) X(sprintSpeed) X(accelTime) X(stopTime) X(jumpApex)  \
                                X(jumpRise) X(jumpSquat) X(fallMul) X(airSpeed) X(airAccel) X(landTicks) X(knockdownTicks) X(getupTicks) X(getupInvuln) X( \
                                    groundHitWindow) X(groundHitMul) X(maxCombo) X(comboDecay) X(scale2)    \
                                    X(scale3) X(scale4) X(scale5) X(zoneHead) X(zoneTorso) X(zoneLimb)      \
                                        X(haftDamageMul) X(haftPostureMul) X(shieldMax) X(shieldPerPosture) \
                                            X(grabBreak) X(grabThrow) X(grabEnd) X(grabRange) X(execTicks)  \
                                                X(execContact) X(execDamage) X(execHp) X(execRange)         \
                                                    X(warpMax) X(bodyRadius) X(arenaRadius) X(turnIdle)     \
                                                        X(turnLight) X(turnHeavy) X(limpAt) X(limpSpeed)    \
                                                            X(hurtArmSlow) X(wallSplat) X(wallBounce)       \
                                                                X(breathHurtMul) X(hitStopParry)            \
                                                                    X(hitStopBreak) X(hitStopLight)         \
                                                                        X(hitStopHeavy) X(guardOpen) X(launchApex) X(launchGravity) X(airLift) X(slamSpeed) X(airTech) X(comboFade) X(whiffCancel) X(spearMax) X(spearTicks) X(spearSpeed) X(spearGravity) X(hurlSpeed) X(hurlRise)
// clang-format on

struct Rules {
#define X(n) float n = 0;
    SKJ_RULES(X)
#undef X
};

struct GameData {
    Rules rules;
    std::vector<Move> moves;
    std::array<Weapon, static_cast<int>(WeaponId::COUNT)> weapons;
    std::vector<Warrior> warriors;
    std::vector<Difficulty> difficulties;
    float armor[static_cast<int>(ArmorId::COUNT)][static_cast<int>(DamageType::COUNT)] = {};
    int moveIndex[static_cast<int>(WeaponId::COUNT)][static_cast<int>(Slot::COUNT)] = {};

    int find(WeaponId w, Slot s) const {
        return s == Slot::None ? -1 : moveIndex[static_cast<int>(w)][static_cast<int>(s)];
    }
    const Warrior* warrior(const std::string& id) const;
};

// On failure `out` is left untouched, so a bad hot reload keeps the running tables.
bool loadGameData(const std::string& dir, GameData& out, std::string& error,
                  const FileReader& read = readFile);
bool validateMoves(const GameData& gd, std::string& error);

}  // namespace skj
