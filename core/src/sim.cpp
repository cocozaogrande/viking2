#include "skjald/sim.h"

#include <cmath>
#include <cstring>

namespace skj {
namespace {

static_assert(sizeof(Fighter) % 4 == 0 && alignof(Fighter) == 4);

constexpr uint32_t bit(State s) { return 1u << static_cast<int>(s); }
constexpr uint32_t kStruck = bit(State::Hitstun) | bit(State::Stagger) | bit(State::Knockdown) |
                             bit(State::Grabbed) | bit(State::Execution) | bit(State::Dead) |
                             bit(State::Launched);
constexpr uint32_t kActions = bit(State::Idle) | bit(State::Move) | bit(State::Jump) | bit(State::Startup) |
                              bit(State::Charge) | bit(State::Block) | bit(State::Parry) | bit(State::Dodge) |
                              bit(State::Breath);

constexpr uint32_t allowedFrom(State s) {
    switch (s) {
        case State::Idle:
        case State::Move:
        case State::Breath:
            return kActions | kStruck | bit(State::Recovery);
        case State::Block:
            return kActions | kStruck | bit(State::Recovery) | bit(State::Blockstun);
        case State::Parry:
            return kStruck | bit(State::Idle) | bit(State::Block) | bit(State::Recovery) |
                   bit(State::Blockstun);
        case State::Jump:
            return kStruck | bit(State::Startup) | bit(State::Recovery) | bit(State::Jump) |
                   bit(State::Dodge) | bit(State::Charge);
        case State::Startup:
            return kStruck | bit(State::Active) | bit(State::Dodge) | bit(State::Recovery);
        case State::Active:
            return kStruck | bit(State::Recovery) | bit(State::Grab);
        case State::Recovery:
            return kActions | kStruck;
        case State::Charge:
            return kStruck | bit(State::Startup) | bit(State::Recovery) | bit(State::Parry);
        case State::Dodge:
            return kStruck | bit(State::Idle) | bit(State::Dodge) | bit(State::Jump) | bit(State::Startup) |
                   bit(State::Charge) | bit(State::Parry);
        case State::Hitstun:
            return kStruck | bit(State::Idle);
        case State::Blockstun:
            return kStruck | bit(State::Block) | bit(State::Idle) | bit(State::Blockstun);
        case State::Stagger:
            return kStruck | bit(State::Idle);
        case State::Launched:
            return kStruck | bit(State::Dodge);
        case State::Knockdown:
            return bit(State::Getup) | bit(State::Startup) | bit(State::Dodge) | bit(State::Dead) |
                   bit(State::Knockdown);
        case State::Getup:
            return kStruck | bit(State::Idle);
        case State::Grab:
            return bit(State::Idle) | bit(State::Recovery) | bit(State::Dead);
        case State::Grabbed:
            return bit(State::Recovery) | bit(State::Knockdown) | bit(State::Launched) | bit(State::Dead);
        case State::Execution:
            return bit(State::Idle) | bit(State::Knockdown) | bit(State::Dead);
        default:
            return 0;
    }
}

constexpr float kLedge = 0.35f;  // how far below the top a foot still catches the edge

int ticks(float v) { return static_cast<int>(v + 0.5f); }

struct Candidate {
    bool hit = false;
    Zone zone = Zone::Torso;
    float radius = 0;  // horizontal distance from the attacker's hands to the contact
    Vec3 point;
};

enum class Verdict { None, Hit, Blocked, Parried, Countered, PerfectDodge };

struct Sim {
    const GameData& gd;
    const Rules& r;
    World& w;
    Events* ev;

    void emit(EventType t, int actor, int move = -1, Vec3 pos = {}, Vec3 dir = {}, Zone zone = Zone::Torso,
              float amount = 0) {
        if (ev) ev->push_back({t, actor, move, pos, dir, zone, amount});
    }

    void enter(Fighter& f, State s) {
        if (!transitionAllowed(f.state, s)) w.illegalTransitions++;
        bool attacking =
            s == State::Startup || s == State::Active || s == State::Recovery || s == State::Grab;
        if (!attacking) f.move = -1;
        if (s == State::Idle || s == State::Getup) f.combo = f.groundHit = f.wallSplat = f.broken = 0;
        f.state = s;
        f.frame = 0;
    }

    const Move* moveOf(const Fighter& f) const { return f.move < 0 ? nullptr : &gd.moves[f.move]; }

    // ---- input buffer

    void readInput(Fighter& f, const InputFrame& in, bool frozen) {
        int pressed = in.buttons & ~f.held;
        f.held = in.buttons;
        f.stickX = in.mx / 127.0f;
        f.stickZ = in.mz / 127.0f;
        for (int b = 0; b < kButtonCount; ++b) {
            if (pressed & (1 << b)) {
                f.bufAge[b] = 0;
                f.bufX[b] = f.stickX;
                f.bufZ[b] = f.stickZ;
            } else if (!frozen && f.bufAge[b] < 1000) {
                f.bufAge[b]++;
            }
        }
    }
    static int index(Button b) {
        int i = 0;
        while (!((b >> i) & 1)) ++i;
        return i;
    }
    bool wants(const Fighter& f, Button b) const { return f.bufAge[index(b)] <= ticks(r.bufferTicks); }
    void consume(Fighter& f, Button b) { f.bufAge[index(b)] = 1000; }
    Intent intentFor(const Fighter& f, const Fighter& o, Button b) const {
        return stickIntent(f, o.pos, f.bufX[index(b)], f.bufZ[index(b)]);
    }

    // ---- resources

    void spend(Fighter& f, int self, float cost) {
        f.stamina -= cost;
        f.regenDelay = ticks(r.staminaRegenDelay);
        if (f.stamina <= 0) {
            f.stamina = 0;
            if (!f.winded) emit(EventType::Winded, self);
            f.winded = 1;
        }
    }
    void gainFury(Fighter& f, float v) {
        if (!f.berserk && !f.exhaust) f.fury = std::min(r.furyMax, f.fury + v);
    }
    float tempo(const Fighter& f) const {
        float k = 1.0f;
        if (f.winded || f.exhaust) k *= r.windedSlow;
        if (f.berserk) k /= r.berserkSpeed;
        if (f.armDamage >= r.limpAt) k *= r.hurtArmSlow;
        return k;
    }

    // ---- actions

    void startMove(Fighter& f, const Fighter& o, int self, int moveIdx) {
        const Move& m = gd.moves[moveIdx];
        enter(f, State::Startup);
        f.move = moveIdx;
        f.swing++;
        f.contact = Contact::None;
        float k = tempo(f);
        f.lenStartup = std::max(1, ticks(m.startup * k));
        f.lenActive = m.active;
        f.lenRecovery = std::max(1, ticks(m.recovery * k));
        float gap = flatDist(f.pos, o.pos) - m.reach * 0.9f - m.lunge;
        f.warp = m.lunge > 0 ? std::clamp(gap, 0.0f, r.warpMax) : 0;
        if (m.stamina > 0) spend(f, self, m.stamina);
        if (m.cls == MoveClass::Grab || m.cls == MoveClass::Kick)
            emit(EventType::Unblockable, self, moveIdx, f.pos);
    }
    bool startSlot(Fighter& f, const Fighter& o, int self, Slot s) {
        int idx = gd.find(f.weapon, s);
        if (idx < 0) return false;
        startMove(f, o, self, idx);
        return true;
    }

    void startDodge(Fighter& f, const Fighter& o, int self, bool chain) {
        Vec3 stick{f.bufX[index(BtnDodge)], 0, f.bufZ[index(BtnDodge)]};
        Vec3 away = normalized(flat(f.pos - o.pos), fromYaw(f.yaw) * -1.0f);
        consume(f, BtnDodge);
        enter(f, State::Dodge);
        f.hover = 0;
        f.dodgeDir = length(stick) > 0.3f ? normalized(stick) : away;
        f.dodgeDist = chain ? r.rollDist : r.dodgeDist;
        f.dodgeChain = chain ? 1 : 0;
        spend(f, self, r.dodgeCost);
        emit(EventType::Dodge, self, -1, f.pos, f.dodgeDir, Zone::Torso, f.dodgeDist);
    }

    float jumpSpeed() const { return 2 * r.jumpApex / (r.jumpRise * kDt); }
    // The first jump leaves the ground after a short squat, the second one at once.
    void startJump(Fighter& f, int self, int count) {
        Vec3 stick{f.bufX[index(BtnJump)], 0, f.bufZ[index(BtnJump)]};
        consume(f, BtnJump);
        enter(f, State::Jump);
        f.hover = 0;
        f.jumps = count;
        if (count == 2) f.vel.y = jumpSpeed() * 0.85f;
        if (length(stick) > 0.3f) {
            Vec3 h = normalized(stick) * r.airSpeed;
            f.vel.x = h.x;
            f.vel.z = h.z;
        } else if (count == 2) {
            f.vel.x = f.vel.z = 0;
        }
        spend(f, self, r.jumpCost);
        emit(EventType::Jump, self, -1, f.pos, {}, Zone::Torso, static_cast<float>(count));
    }

    // After a launcher the attacker leaps to where the victim is about to be.
    void startChase(Fighter& f, const Fighter& o, int self) {
        constexpr float kMeet = 14 * kDt;
        const Move& air = gd.moves[gd.find(f.weapon, Slot::JL)];
        Vec3 to = flat(o.pos - f.pos);
        consume(f, BtnJump);
        enter(f, State::Jump);
        f.jumps = 1;
        f.frame = ticks(r.jumpSquat) + 1;
        f.hover = 40;
        Vec3 h = normalized(to, fromYaw(f.yaw)) * (std::max(0.0f, length(to) - air.reach * 0.7f) / kMeet);
        f.vel = {h.x, o.vel.y + (o.pos.y - f.pos.y) / kMeet, h.z};
        spend(f, self, r.jumpCost);
        emit(EventType::Jump, self, -1, f.pos, {}, Zone::Torso, 2);
    }

    void launchSpear(int self, const Fighter& o) {
        Fighter& f = w.f[self];
        f.spears--;
        for (Shot& s : w.shots) {
            if (s.live) continue;
            s = {};
            s.live = 90;
            s.owner = self;
            s.move = f.move;
            s.id = ++w.thrown;
            s.pos = f.pos + Vec3{0, 1.55f, 0} + fromYaw(f.yaw) * 0.6f;
            Vec3 to = o.pos + Vec3{0, 1.15f, 0} - s.pos;
            float t = std::max(0.05f, length(to) / r.spearSpeed);
            // Leads a running target a little: standing still is hit, changing direction escapes.
            to += flat(o.vel) * (t * 0.5f);
            // Someone who has turned away from the target throws straight ahead.
            Vec3 ahead = fromYaw(f.yaw);
            if (dot(normalized(flat(to), ahead), ahead) < 0.8f) to = ahead * length(to) + Vec3{0, to.y, 0};
            s.vel = to * (1.0f / t) + Vec3{0, 0.5f * r.spearGravity * t, 0};
            emit(EventType::Hurl, self, f.move, s.pos, normalized(s.vel));
            return;
        }
    }

    void updateShots() {
        for (Shot& s : w.shots) {
            if (!s.live) continue;
            s.live--;
            Vec3 from = s.pos;
            s.vel.y -= r.spearGravity * kDt;
            s.pos += s.vel * kDt;
            Vec3 dir = normalized(s.vel);
            strike(s, from, dir);
            if (!s.live) continue;
            float floor = floorAt(s.pos);
            if (s.pos.y <= floor || length(flat(s.pos)) > r.arenaRadius + 6) {
                s.live = 0;
                emit(EventType::Stick, s.owner, s.move, s.pos, dir, Zone::Torso,
                     s.pos.y <= floor ? 1.0f : 0.0f);
            }
        }
    }

    void strike(Shot& s, Vec3 from, Vec3 dir) {
        const Fighter v = w.f[1 - s.owner];
        const Move& m = gd.moves[s.move];
        Hurtbox boxes[8];
        int n = hurtboxes(v, boxes);
        Candidate c;
        float best = 0;
        for (int i = 0; i < n; ++i) {
            SegmentHit h = closestSegments(from, s.pos, boxes[i].c.a, boxes[i].c.b);
            float depth = 0.1f + boxes[i].c.r - h.dist;
            if (depth <= best) continue;
            best = depth;
            c.hit = true;
            c.zone = boxes[i].zone;
            c.point = lerp(from, s.pos, h.s);
        }
        if (!c.hit) return;
        c.radius = m.reach;
        // The blow comes from where the spear is, not from where its thrower stands now.
        Fighter& a = w.f[s.owner];
        Fighter ghost = a;
        ghost.pos = c.point - flat(dir) * 1.0f;
        ghost.yaw = yawOf(flat(dir));
        ghost.lenActive = m.active;
        ghost.lenRecovery = m.recovery;
        Verdict verdict = judge(ghost, v, m);
        const Fighter keep = a;
        switch (verdict) {
            case Verdict::Hit:
                applyHit(s.owner, ghost, m, s.move, c, 0);
                break;
            case Verdict::Blocked:
                applyBlock(s.owner, ghost, m, s.move, c, 0);
                break;
            case Verdict::Parried:
            case Verdict::Countered: {
                Fighter& p = w.f[1 - s.owner];
                enter(p, verdict == Verdict::Parried ? State::Idle : State::Recovery);
                p.riposte = ticks(r.riposteWindow);
                p.sinceBlockTap = 1000;
                gainFury(p, r.furyParry);
                w.hitStop = std::max(w.hitStop, ticks(r.hitStopLight));
                emit(EventType::Parry, 1 - s.owner, s.move, c.point, fromYaw(p.yaw), Zone::Torso, m.posture);
                break;
            }
            case Verdict::PerfectDodge: {
                if (s.dodged) return;
                s.dodged = 1;
                Fighter& p = w.f[1 - s.owner];
                p.instinct--;
                p.stamina = std::min(r.staminaMax, p.stamina + r.dodgeCost);
                emit(EventType::PerfectDodge, 1 - s.owner, -1, p.pos);
                return;
            }
            case Verdict::None:
                return;
        }
        // Being far away, the thrower's own movement is not touched by the hit.
        a.contact = keep.contact;
        a.vel = keep.vel;
        a.hover = keep.hover;
        s.live = 0;
    }

    void startParry(Fighter& f) {
        int full = gd.weapons[static_cast<int>(f.weapon)].parryWindow;
        f.parryWindow = f.sinceBlockTap < ticks(r.parrySpamTicks) ? ticks(r.parrySpamWindow) : full;
        f.sinceBlockTap = 0;
        consume(f, BtnBlock);
        enter(f, State::Parry);
    }

    // Returns true when a new action began. Priority: execution > dodge > parry > attack > move.
    bool tryActions(int self, const Fighter& o) {
        Fighter& f = w.f[self];
        if (w.over) return false;
        bool airborne = f.state == State::Jump;
        if (!airborne) {
            if (wants(f, BtnExec) && f.fury >= r.furyMax && !f.berserk) {
                consume(f, BtnExec);
                bool open = (o.state == State::Stagger && o.broken) ||
                            (o.hp < r.execHp && o.state != State::Dodge && o.state != State::Knockdown &&
                             o.state != State::Getup && o.state != State::Grabbed && !aloft(o));
                if (open && o.state != State::Dead && flatDist(f.pos, o.pos) <= r.execRange) {
                    execRequest[self] = true;
                    return true;
                }
                f.fury = 0;
                f.berserk = ticks(r.berserkTicks);
                f.winded = 0;
                f.stamina = r.staminaMax;
                emit(EventType::Berserk, self, -1, f.pos);
            }
            if (wants(f, BtnDodge) && !f.winded) {
                startDodge(f, o, self, false);
                return true;
            }
            if (wants(f, BtnBlock) && !f.berserk) {
                startParry(f);
                return true;
            }
            if (wants(f, BtnGrab)) {
                consume(f, BtnGrab);
                return startSlot(f, o, self, Slot::Grab);
            }
            if (wants(f, BtnKick)) {
                consume(f, BtnKick);
                return startSlot(f, o, self, Slot::Kick);
            }
        }
        if (airborne && wants(f, BtnDodge) && !f.airDash && !f.winded) {
            f.airDash = 1;
            f.vel.y = 0;
            startDodge(f, o, self, false);
            return true;
        }
        if (airborne && wants(f, BtnJump) && f.jumps == 1 && f.frame > 3) {
            // A quick second tap dashes, a later one jumps again.
            if (f.frame <= 13 && !f.airDash && !f.winded) {
                f.bufX[index(BtnDodge)] = f.bufX[index(BtnJump)];
                f.bufZ[index(BtnDodge)] = f.bufZ[index(BtnJump)];
                consume(f, BtnJump);
                if (length({f.bufX[index(BtnDodge)], 0, f.bufZ[index(BtnDodge)]}) <= 0.3f) {
                    Vec3 at = normalized(flat(o.pos - f.pos), fromYaw(f.yaw));
                    f.bufX[index(BtnDodge)] = at.x;
                    f.bufZ[index(BtnDodge)] = at.z;
                }
                f.airDash = 1;
                f.vel.y = 0;
                startDodge(f, o, self, false);
                return true;
            }
            startJump(f, self, 2);
            return true;
        }
        if (wants(f, BtnThrow)) {
            consume(f, BtnThrow);
            if (f.spears > 0) return startSlot(f, o, self, Slot::Throw);
        }
        bool sprinting = length(flat(f.vel)) > r.jogSpeed * 1.2f;
        if (wants(f, BtnHeavy)) {
            Intent it = intentFor(f, o, BtnHeavy);
            consume(f, BtnHeavy);
            Slot s = airborne                  ? Slot::JH
                     : f.state == State::Block ? Slot::Launch
                     : f.riposte > 0           ? Slot::Riposte
                     : sprinting               ? Slot::RH
                     : it == Intent::Forward   ? Slot::FH
                     : it == Intent::Back      ? Slot::BH
                                               : Slot::NH;
            return startSlot(f, o, self, s);
        }
        if (wants(f, BtnLight)) {
            Intent it = intentFor(f, o, BtnLight);
            consume(f, BtnLight);
            Slot s = airborne                ? Slot::JL
                     : f.riposte > 0         ? Slot::Riposte
                     : sprinting             ? Slot::RL
                     : it == Intent::Forward ? Slot::FL
                     : it == Intent::Back    ? Slot::BL
                     : it == Intent::Side    ? Slot::SL
                                             : Slot::L1;
            return startSlot(f, o, self, s);
        }
        if (wants(f, BtnCharge) && !f.winded) {
            consume(f, BtnCharge);
            enter(f, State::Charge);
            spend(f, self, r.chargeCost);
            emit(EventType::Charge, self, -1, f.pos, fromYaw(f.yaw));
            return true;
        }
        if (!airborne && wants(f, BtnJump)) {
            startJump(f, self, 1);
            return true;
        }
        return false;
    }

    void settle(int self, const Fighter& o) {
        Fighter& f = w.f[self];
        if (tryActions(self, o)) return;
        State want = State::Idle;
        if ((f.held & BtnBlock) && !f.berserk && !w.over)
            want = State::Block;
        else if ((f.held & BtnBreath) && !w.over)
            want = State::Breath;
        else if (length({f.stickX, 0, f.stickZ}) > 0.2f)
            want = State::Move;
        if (f.state != want) enter(f, want);
    }

    void recover(Fighter& f, int len) {
        enter(f, State::Recovery);
        f.move = -1;
        f.contact = Contact::None;
        f.lenRecovery = len;
    }

    void updateState(int self, const Fighter& o) {
        Fighter& f = w.f[self];
        f.frame++;
        if (f.sinceBlockTap < 1000) f.sinceBlockTap++;
        if (f.riposte > 0) f.riposte--;
        const Move* m = moveOf(f);
        switch (f.state) {
            case State::Idle:
            case State::Move:
            case State::Block:
            case State::Breath:
                settle(self, o);
                break;

            case State::Jump:
                if (f.jumps == 1 && f.frame == ticks(r.jumpSquat)) f.vel.y = jumpSpeed();
                // Letting go early makes a lower jump.
                if (!f.hover && f.frame > 5 && f.vel.y > 3 && !(f.held & BtnJump)) f.vel.y *= 0.72f;
                tryActions(self, o);
                break;

            case State::Startup: {
                bool feintable = m->cls == MoveClass::Heavy && !aloft(f);
                if (feintable && f.frame < ticks(r.feintBefore) && wants(f, BtnDodge)) {
                    emit(EventType::Feint, self, f.move, f.pos);
                    if (intentFor(f, o, BtnDodge) != Intent::Neutral && !f.winded) {
                        startDodge(f, o, self, false);
                    } else {
                        consume(f, BtnDodge);
                        recover(f, ticks(r.feintTicks));
                    }
                    break;
                }
                if (m->slot == Slot::NH && f.frame == ticks(r.holdConvert) && (f.held & BtnHeavy)) {
                    int hh = gd.find(f.weapon, Slot::HH);
                    spend(f, self, gd.moves[hh].stamina - m->stamina);
                    f.move = hh;
                    f.lenStartup = ticks(gd.moves[hh].startup * tempo(f));
                    f.lenActive = gd.moves[hh].active;
                    f.lenRecovery = ticks(gd.moves[hh].recovery * tempo(f));
                }
                if (f.frame >= f.lenStartup) {
                    enter(f, State::Active);
                    if (m->cls == MoveClass::Throw)
                        launchSpear(self, o);
                    else
                        emit(EventType::Swing, self, f.move, f.pos, fromYaw(f.yaw));
                }
                break;
            }
            case State::Active:
                if (f.frame >= f.lenActive) enter(f, State::Recovery);
                break;

            case State::Recovery: {
                bool touched = f.contact == Contact::Hit || f.contact == Contact::Blocked;
                if (m && touched && !w.over) {
                    if (m->reaction == Reaction::Launch && o.state == State::Launched &&
                        f.frame >= m->cancelFrom && (wants(f, BtnJump) || wants(f, BtnLight))) {
                        startChase(f, o, self);
                        break;
                    }
                    if (f.contact == Contact::Hit && wants(f, BtnDodge) && !f.winded && !f.airDash &&
                        f.frame >= f.lenRecovery * r.dodgeCancelFrac) {
                        if (aloft(f)) {
                            f.airDash = 1;
                            f.vel.y = 0;
                        }
                        startDodge(f, o, self, false);
                        break;
                    }
                    if (f.frame >= m->cancelFrom && tryCancel(self, o, *m)) break;
                }
                // A missed cut still flows into the next one, only later than a hit does.
                if (m && !w.over && f.contact == Contact::None && f.frame >= f.lenRecovery * r.whiffCancel &&
                    tryCancel(self, o, *m))
                    break;
                if (f.frame >= f.lenRecovery && aloft(f)) {
                    enter(f, State::Jump);
                    f.jumps = std::max(f.jumps, 1);
                    f.frame = ticks(r.jumpSquat) + 1;
                } else if (f.frame >= f.lenRecovery) {
                    settle(self, o);
                }
                break;
            }
            case State::Charge: {
                int travelEnd = ticks(r.chargeStartup + r.chargeTravel);
                if (f.frame >= 4 && f.frame <= travelEnd) {
                    if (wants(f, BtnBlock) && !f.berserk) {
                        startParry(f);
                        break;
                    }
                    if (wants(f, BtnHeavy)) {
                        consume(f, BtnHeavy);
                        startSlot(f, o, self, Slot::RH);
                        break;
                    }
                    if (wants(f, BtnLight)) {
                        consume(f, BtnLight);
                        startSlot(f, o, self, Slot::RL);
                        break;
                    }
                }
                if (f.frame >= travelEnd) recover(f, ticks(r.chargeRecovery));
                break;
            }
            case State::Parry:
                if (f.frame < f.parryWindow) break;
                if (f.held & BtnBlock)
                    enter(f, State::Block);
                else
                    recover(f, std::max(1, ticks(r.parryMiss) - f.parryWindow));
                break;

            case State::Dodge: {
                int busy = ticks(r.dodgeStartup + r.dodgeInvuln);
                int end = busy + ticks(r.dodgeRecovery) + (f.dodgeChain ? 6 : 0);
                if (!f.dodgeChain && f.frame >= busy && wants(f, BtnDodge) && !f.winded) {
                    startDodge(f, o, self, true);
                    break;
                }
                if (f.frame >= busy && aloft(f)) {
                    enter(f, State::Jump);
                    f.jumps = std::max(f.jumps, 1);
                    f.frame = ticks(r.jumpSquat) + 1;
                    break;
                }
                // The end of a dash flows into the next action.
                if (f.frame >= busy && !aloft(f) &&
                    (wants(f, BtnJump) || wants(f, BtnLight) || wants(f, BtnHeavy) || wants(f, BtnCharge)) &&
                    tryActions(self, o))
                    break;
                if (f.frame >= end) {
                    enter(f, State::Idle);
                    settle(self, o);
                }
                break;
            }
            case State::Hitstun:
            case State::Stagger:
                if (f.frame >= f.stun) {
                    enter(f, State::Idle);
                    settle(self, o);
                }
                break;
            case State::Launched:
                // Left alone long enough, the victim catches itself and dashes away.
                if (f.frame >= ticks(r.airTech) && wants(f, BtnDodge) && !f.winded && !w.over) {
                    f.combo = 0;
                    f.airDash = 1;
                    f.hover = 0;
                    f.vel = f.push = {};
                    startDodge(f, o, self, false);
                    emit(EventType::AirTech, self, -1, f.pos);
                }
                break;
            case State::Blockstun:
                if (f.frame >= f.stun) {
                    enter(f, (f.held & BtnBlock) ? State::Block : State::Idle);
                    settle(self, o);
                }
                break;
            case State::Knockdown:
                if (f.frame >= ticks(r.knockdownTicks)) {
                    f.combo = f.groundHit = f.wallSplat = 0;
                    Vec3 stick{f.stickX, 0, f.stickZ};
                    if (w.over) {
                        enter(f, State::Getup);
                    } else if (f.held & BtnLight) {
                        consume(f, BtnLight);
                        startSlot(f, o, self, Slot::Rise);
                    } else if (length(stick) > 0.4f && !f.winded) {
                        f.bufX[index(BtnDodge)] = f.stickX;
                        f.bufZ[index(BtnDodge)] = f.stickZ;
                        startDodge(f, o, self, true);
                    } else {
                        enter(f, State::Getup);
                    }
                }
                break;
            case State::Getup:
                if (f.frame >= ticks(r.getupTicks)) {
                    enter(f, State::Idle);
                    settle(self, o);
                }
                break;
            case State::Grab:
            case State::Grabbed:
            case State::Execution:
            case State::Dead:
            case State::COUNT:
                break;
        }
        bool bounded = f.state != State::Idle && f.state != State::Move && f.state != State::Block &&
                       f.state != State::Breath && f.state != State::Dead;
        if (bounded && f.frame > 240) {
            w.stateTimeouts++;
            f.state = State::Idle;
            f.move = -1;
            f.frame = 0;
        }
    }

    bool tryCancel(int self, const Fighter& o, const Move& m) {
        Fighter& f = w.f[self];
        bool air = aloft(f);
        auto allows = [&](Slot s) {
            bool high = s == Slot::JL2 || s == Slot::JL3 || s == Slot::JH;
            return high == air && std::find(m.cancelTo.begin(), m.cancelTo.end(), s) != m.cancelTo.end();
        };
        if (wants(f, BtnHeavy)) {
            // Inside a string the launcher comes first, whichever way the stick is held.
            for (Slot s : {Slot::Launch, Slot::FH, Slot::NH, Slot::JH})
                if (allows(s)) {
                    consume(f, BtnHeavy);
                    return startSlot(f, o, self, s);
                }
        }
        if (wants(f, BtnLight)) {
            for (Slot s : {Slot::L1, Slot::L2, Slot::L3, Slot::L4, Slot::JL2, Slot::JL3})
                if (allows(s)) {
                    consume(f, BtnLight);
                    return startSlot(f, o, self, s);
                }
        }
        return false;
    }

    // ---- paired states

    void updatePairs() {
        for (int i = 0; i < 2; ++i) {
            Fighter &a = w.f[i], &v = w.f[1 - i];
            if (a.state == State::Grab && a.performer) {
                bool escape = v.frame <= ticks(r.grabBreak) && wants(v, BtnGrab);
                Vec3 dir = fromYaw(a.yaw);
                if (escape) {
                    consume(v, BtnGrab);
                    recover(a, 16);
                    recover(v, 16);
                    a.push = dir * -8.0f;
                    v.push = dir * 8.0f;
                    a.performer = 0;
                    emit(EventType::GrabBreak, 1 - i, -1, v.pos);
                } else if (a.frame < ticks(r.grabThrow)) {
                    // Pulled in, hoisted over the head, then held for a moment.
                    float lift = clamp01((a.frame - r.grabBreak) / (r.grabThrow * 0.72f - r.grabBreak));
                    lift = lift * lift * (3 - 2 * lift);
                    Vec3 want = a.pos + dir * lerp(0.72f, 0.12f, lift) + Vec3{0, 1.05f * lift, 0};
                    v.pos += (want - v.pos) * 0.45f;
                    v.vel = v.push = {};
                    v.yaw = yawOf(dir * -1.0f);
                    Vec3 stick{a.stickX, 0, a.stickZ};
                    if (a.frame > ticks(r.grabBreak) && length(stick) > 0.3f)
                        a.yaw = turnToward(a.yaw, yawOf(stick), 540 * kDeg * kDt);
                } else if (a.frame == ticks(r.grabThrow)) {
                    const Move& m = *moveOf(a);
                    Vec3 stick{a.stickX, 0, a.stickZ};
                    if (length(stick) > 0.3f) {
                        dir = normalized(stick);
                        a.yaw = yawOf(dir);
                    }
                    v.combo++;
                    float dmg = m.damage * r.scale2;
                    v.hp -= dmg;
                    v.posture = std::min(r.postureMax - 1, v.posture + m.posture);
                    gainFury(a, dmg * r.furyDealt);
                    gainFury(v, dmg * r.furyTaken);
                    emit(EventType::Throw, i, a.move, v.pos, dir, Zone::Torso, dmg);
                    if (v.hp <= 0)
                        kill(v, 1 - i);
                    else
                        enter(v, State::Launched);
                    v.jumps = v.airDash = 0;
                    v.yaw = yawOf(dir * -1.0f);
                    v.vel = dir * r.hurlSpeed + Vec3{0, r.hurlRise, 0};
                    w.hitStop = std::max(w.hitStop, ticks(r.hitStopLight));
                } else if (a.frame >= ticks(r.grabEnd)) {
                    a.performer = 0;
                    enter(a, State::Idle);
                }
            }
            if (a.state == State::Execution && a.performer) {
                if (wants(a, BtnJump) && a.frame > 12 && a.frame != ticks(r.execContact)) {
                    consume(a, BtnJump);
                    a.frame = a.frame < ticks(r.execContact) ? ticks(r.execContact) : ticks(r.execTicks);
                }
                if (a.frame == ticks(r.execContact)) {
                    v.hp = std::max(0.0f, v.hp - r.execDamage);
                    emit(EventType::ExecutionContact, i, -1, v.pos + Vec3{0, 1.3f, 0}, fromYaw(a.yaw),
                         Zone::Torso, r.execDamage);
                } else if (a.frame >= ticks(r.execTicks)) {
                    a.performer = 0;
                    enter(a, State::Idle);
                    if (v.hp <= 0)
                        kill(v, 1 - i);
                    else
                        enter(v, State::Knockdown);
                }
            }
        }
    }

    void startExecution(int i) {
        Fighter &a = w.f[i], &v = w.f[1 - i];
        a.fury = 0;
        Vec3 d = normalized(flat(v.pos - a.pos), fromYaw(a.yaw));
        a.yaw = yawOf(d);
        v.yaw = yawOf(d * -1.0f);
        a.vel = v.vel = a.push = v.push = {};
        a.pos.y = v.pos.y = floorAt(a.pos);
        enter(a, State::Execution);
        enter(v, State::Execution);
        a.performer = 1;
        v.performer = 0;
        v.posture = 0;
        v.broken = 0;
        emit(EventType::Execution, i, -1, v.pos, d);
    }

    // Two executions on the same tick cancel out and cost fury, otherwise both could retry forever.
    void clash() {
        for (Fighter& f : w.f) {
            f.fury = r.furyMax * 0.6f;
            f.push = fromYaw(f.yaw) * -10.0f;
            recover(f, 20);
        }
        emit(EventType::GrabBreak, 0, -1, lerp(w.f[0].pos, w.f[1].pos, 0.5f));
    }

    void kill(Fighter& f, int self) {
        f.hp = 0;
        if (f.state != State::Dead) enter(f, State::Dead);
        emit(EventType::Death, self, -1, f.pos);
    }

    // ---- motion

    static constexpr float kPushRate = 8.0f;

    void moveFighter(int self, const Fighter& o) {
        Fighter& f = w.f[self];
        const Move* m = moveOf(f);
        Vec3 to = flat(o.pos - f.pos);
        float dist = length(to);
        float wantYaw = dist > 0.05f ? yawOf(to) : f.yaw;
        const Warrior& war = gd.warriors[f.warrior];

        float turn = 0;
        switch (f.state) {
            case State::Idle:
            case State::Move:
            case State::Block:
            case State::Breath:
            case State::Blockstun:
                turn = r.turnIdle;
                break;
            case State::Parry:
            case State::Dodge:
            case State::Recovery:
                turn = m ? 0 : r.turnIdle * 0.5f;
                break;
            case State::Startup:
                turn = m->cls == MoveClass::Heavy ? r.turnHeavy : r.turnLight;
                break;
            case State::Charge:
                turn = r.turnHeavy;
                break;
            default:
                break;
        }
        f.yaw = turnToward(f.yaw, wantYaw, turn * kDeg * kDt);
        Vec3 fwd = fromYaw(f.yaw);

        Vec3 stick{f.stickX, 0, f.stickZ};
        float mag = std::min(1.0f, length(stick));
        Vec3 target{};
        bool walks = f.state == State::Move || f.state == State::Block;
        if (walks && mag > 0.2f) {
            Vec3 dir = normalized(stick);
            float along = dot(dir, fwd);
            float top = lerp(r.strafeSpeed, r.jogSpeed, clamp01(along));
            if (f.state == State::Block)
                top = r.walkSpeed;
            else if ((f.held & BtnSprint) && along > 0.5f && !f.winded) {
                top = r.sprintSpeed;
                spend(f, self, r.sprintCost * kDt);
            }
            top *= war.moveSpeedMul;
            if (f.legDamage >= r.limpAt) top *= r.limpSpeed;
            if (f.berserk) top *= r.berserkSpeed;
            if (f.winded) top *= 0.8f;
            target = dir * (top * mag);
        }
        Vec3 hv = flat(f.vel);
        if (f.state == State::Jump) {
            if (mag > 0.2f) {
                Vec3 dv = normalized(stick) * (r.airSpeed * mag) - hv;
                float l = length(dv), rate = r.airAccel * kDt;
                hv = l <= rate ? hv + dv : hv + dv * (rate / l);
            }
        } else if (!aloft(f) && f.vel.y <= 0) {
            float rate = r.jogSpeed / (length(target) > length(hv) ? r.accelTime : r.stopTime) * kDt;
            Vec3 dv = target - hv;
            float l = length(dv);
            hv = l <= rate ? target : hv + dv * (rate / l);
        }
        f.vel.x = hv.x;
        f.vel.z = hv.z;
        f.pos += hv * kDt;

        auto advance = [&](Vec3 dir, float amount, float keep) {
            float room = dist - keep;
            if (dot(dir, to) > 0) amount = std::min(amount, std::max(0.0f, room));
            f.pos += dir * amount;
        };
        if (m && (f.state == State::Startup || f.state == State::Active) && m->cls != MoveClass::Counter) {
            int lead = std::min(f.lenStartup, 10);
            int t = f.state == State::Startup ? f.frame - (f.lenStartup - lead) : lead + f.frame;
            if (t >= 0) advance(fwd, (m->lunge + f.warp) / static_cast<float>(lead + f.lenActive), 0.8f);
        }
        if (f.state == State::Dodge) {
            int busy = ticks(r.dodgeStartup + r.dodgeInvuln);
            if (f.frame < busy) f.pos += f.dodgeDir * (f.dodgeDist / static_cast<float>(busy));
        }
        if (f.state == State::Charge && f.frame >= ticks(r.chargeStartup))
            advance(fwd, r.chargeDist / r.chargeTravel, 1.1f);
        // A dash or lunge in the air flies level, the lunge homing on the height of the target.
        bool level =
            (f.state == State::Dodge && f.airDash && f.frame < ticks(r.dodgeStartup + r.dodgeInvuln)) ||
            (f.state == State::Charge && aloft(f));
        if (f.state == State::Charge && aloft(f)) f.pos.y += (std::max(o.pos.y, 0.0f) - f.pos.y) * 0.12f;

        // Blows traded in the air pull the attacker to the height of the victim.
        if (f.hover > 0) {
            f.hover--;
            // The leap stops at the victim's height, and slow falling ends with the victim's flight.
            if (f.pos.y > o.pos.y + 0.4f) f.vel.y = std::min(f.vel.y, std::max(o.vel.y, 0.0f));
            if (o.state != State::Launched) f.hover = 0;
            if (f.state == State::Startup && o.state == State::Launched)
                f.pos.y += (std::max(o.pos.y, 0.0f) - f.pos.y) * 0.12f;
        }

        f.pos += f.push * kDt;
        f.push = f.push * (1.0f - kPushRate * kDt);

        float floor = floorAt(f.pos);
        if (level) {
            f.vel.y = 0;
            f.pos.y = std::max(f.pos.y, floor);
        } else if (f.pos.y > floor || f.vel.y > 0) {
            f.pos.y += f.vel.y * kDt;
            float g = jumpSpeed() / (r.jumpRise * kDt);
            if (f.vel.y < 0) g *= r.fallMul;
            // A short hang at the top.
            if (std::abs(f.vel.y) < 3.0f && f.state == State::Jump) g *= 0.6f;
            if (f.state == State::Launched || f.hover > 0) g = r.launchGravity;
            f.vel.y -= g * kDt;
            if (f.pos.y <= floor && f.vel.y <= 0) {
                bool hurled = f.state == State::Launched && length(flat(f.vel)) > r.hurlSpeed * 0.7f;
                bool slammed = hurled || (f.state == State::Knockdown && f.vel.y < -r.slamSpeed * 0.6f);
                f.pos.y = floor;
                f.vel.y = 0;
                f.hover = 0;
                if (slammed) {
                    w.hitStop = std::max(w.hitStop, ticks(r.hitStopLight));
                    emit(EventType::Slam, self, -1, f.pos, {}, Zone::Torso, hurled ? 1.0f : 0.0f);
                }
                if (f.state == State::Launched) enter(f, State::Knockdown);
                emit(EventType::Land, self, -1, f.pos);
                if (f.state == State::Jump) recover(f, ticks(r.landTicks));
            }
        }
        if (f.pos.y <= floor && f.vel.y <= 0 && f.state != State::Jump) f.jumps = f.airDash = 0;
    }

    void separateAndBound() {
        Fighter &a = w.f[0], &b = w.f[1];
        auto solid = [](const Fighter& f) {
            // A dash slips past the other fighter.
            return f.state != State::Dead && f.state != State::Knockdown && f.state != State::Dodge &&
                   f.state != State::Grab && f.state != State::Grabbed;
        };
        float limit = r.arenaRadius - r.bodyRadius;
        // A second pass lets a fighter pinned to the wall push the other one back.
        for (int pass = 0; pass < 2; ++pass) {
            if (solid(a) && solid(b) && std::abs(a.pos.y - b.pos.y) < 1.5f) {
                Vec3 d = flat(b.pos - a.pos);
                float dist = length(d), want = 2 * r.bodyRadius;
                if (dist < want) {
                    Vec3 n = normalized(d) * ((want - dist) * 0.5f);
                    a.pos -= n;
                    b.pos += n;
                }
            }
            for (Fighter& f : w.f) {
                for (const Platform& p : kPlatforms) {
                    Vec3 d{f.pos.x - p.x, 0, f.pos.z - p.z};
                    float away = length(d), want = p.radius + r.bodyRadius * 0.6f;
                    if (f.pos.y < p.height - kLedge && away < want) {
                        Vec3 n = normalized(d, {1, 0, 0}) * want;
                        f.pos.x = p.x + n.x;
                        f.pos.z = p.z + n.z;
                    }
                }
                float l = length(flat(f.pos));
                if (l > limit) {
                    f.pos.x *= limit / l;
                    f.pos.z *= limit / l;
                }
            }
        }
        for (int i = 0; i < 2; ++i) {
            Fighter& f = w.f[i];
            Vec3 out = normalized(flat(f.pos));
            bool onWall = length(flat(f.pos)) >= limit - 0.01f;
            if (f.state == State::Hitstun && onWall && !f.wallSplat && dot(f.push, out) > 3.0f) {
                f.wallSplat = 1;
                f.stun += ticks(r.wallSplat);
                f.push = {};
                f.posture = std::min(r.postureMax - 1, f.posture + 8);
                emit(EventType::WallSplat, i, -1, f.pos, out);
            }
        }
    }

    // ---- hits

    bool evading(const Fighter& f) const {
        if (f.state == State::Dodge)
            return f.frame >= ticks(r.dodgeStartup) && f.frame < ticks(r.dodgeStartup + r.dodgeInvuln);
        if (f.state == State::Getup) return f.frame < ticks(r.getupInvuln);
        return false;
    }

    Candidate sweep(int self) {
        Fighter& f = w.f[self];
        Fighter o = w.f[1 - self];
        // A cut at the place a dash has just left still counts as dodged at the last moment.
        if (o.state == State::Dodge && evading(o))
            o.pos -= o.dodgeDir *
                     (o.dodgeDist * static_cast<float>(o.frame) / ticks(r.dodgeStartup + r.dodgeInvuln));
        Candidate c;
        const Move* m = moveOf(f);
        if (f.state != State::Active || f.contact != Contact::None || !m || m->cls == MoveClass::Counter ||
            m->cls == MoveClass::Throw)
            return c;
        if (m->cls == MoveClass::Grab) {
            Vec3 to = flat(o.pos - f.pos);
            c.hit = length(to) <= r.grabRange && dot(normalized(to), fromYaw(f.yaw)) > 0.6f &&
                    std::abs(o.pos.y - f.pos.y) < 0.3f;
            c.point = o.pos + Vec3{0, 1.2f, 0};
            return c;
        }
        Hurtbox boxes[8];
        int n = hurtboxes(o, boxes);
        constexpr int kSub = 8;
        for (int s = 0; s <= kSub && !c.hit; ++s) {
            float u = (static_cast<float>(f.frame) + static_cast<float>(s) / kSub) /
                      static_cast<float>(f.lenActive);
            Capsule blade = bladeAt(gd, f, *m, u);
            float best = 0;
            for (int i = 0; i < n; ++i) {
                SegmentHit h = closestSegments(blade.a, blade.b, boxes[i].c.a, boxes[i].c.b);
                float depth = blade.r + boxes[i].c.r - h.dist;
                if (depth <= best) continue;
                best = depth;
                c.hit = true;
                c.zone = boxes[i].zone;
                c.point = lerp(blade.a, blade.b, h.s);
                c.radius = flatDist(c.point, f.pos);
            }
            bool arc = std::fabs(m->path.yaw1 - m->path.yaw0) > 60;
            Vec3 along = lerp(blade.a, blade.b, 0.75f);
            if (!c.hit && arc && length(flat(along)) > r.arenaRadius + 0.35f) {
                enter(f, State::Recovery);
                f.lenRecovery += ticks(r.wallBounce);
                emit(EventType::WallBounce, self, f.move, along, normalized(flat(along)) * -1.0f);
                return c;
            }
        }
        return c;
    }

    Verdict judge(const Fighter& a, const Fighter& v, const Move& m) const {
        if (v.state == State::Dead || v.state == State::Execution || v.state == State::Grabbed ||
            v.state == State::Grab)
            return Verdict::None;
        if (evading(v)) {
            bool lastMoment = v.state == State::Dodge && v.instinct > 0 &&
                              v.frame <= ticks(r.dodgeStartup + r.perfectWindow);
            return lastMoment ? Verdict::PerfectDodge : Verdict::None;
        }
        if (m.cls == MoveClass::Grab) {
            bool open = v.state != State::Knockdown && v.state != State::Hitstun &&
                        v.state != State::Blockstun && v.state != State::Launched;
            return open ? Verdict::Hit : Verdict::None;
        }
        if (v.state == State::Knockdown)
            return !v.groundHit && v.combo < ticks(r.maxCombo) && v.frame < ticks(r.groundHitWindow)
                       ? Verdict::Hit
                       : Verdict::None;
        const Move* vm = moveOf(v);
        if (v.state == State::Active && vm && vm->cls == MoveClass::Counter && m.cls != MoveClass::Kick)
            return Verdict::Countered;
        Vec3 toAttacker = normalized(flat(a.pos - v.pos));
        float arc = v.shield > 0 ? gd.weapons[static_cast<int>(v.weapon)].blockArc : 100.0f;
        bool front = dot(toAttacker, fromYaw(v.yaw)) >= detCos(arc * 0.5f * kDeg);
        if (front && m.cls != MoveClass::Kick) {
            if (v.state == State::Parry && v.frame < v.parryWindow) return Verdict::Parried;
            if (v.state == State::Block || v.state == State::Blockstun) return Verdict::Blocked;
        }
        return Verdict::Hit;
    }

    void addPosture(Fighter& v, int self, float amount) {
        if (v.broken) return;
        v.posture += amount;
        v.postureDelay = ticks(r.postureDecayDelay);
        if (v.posture < r.postureMax) return;
        v.posture = 0;
        enter(v, State::Stagger);
        v.broken = 1;
        v.stun = ticks(r.breakStagger);
        w.hitStop = std::max(w.hitStop, ticks(r.hitStopBreak));
        emit(EventType::PostureBreak, self, -1, v.pos + Vec3{0, 1.2f, 0});
    }

    void applyHit(int attacker, const Fighter& a0, const Move& m, int moveIdx, const Candidate& c,
                  int activeFrame) {
        Fighter &a = w.f[attacker], &v = w.f[1 - attacker];
        const Fighter v0 = v;
        const Warrior& war = gd.warriors[v.warrior];
        bool grounded = v0.state == State::Knockdown;
        bool light = m.cls == MoveClass::Light;
        bool haft = m.minReach > 0 && c.radius < m.minReach;

        const Move* vm = moveOf(v0);
        bool armored =
            light &&
            ((v0.state == State::Startup && vm && v0.frame >= vm->armorFrom && v0.frame < vm->armorTo) ||
             v0.berserk > 0);

        float scale[] = {1.0f, r.scale2, r.scale3, r.scale4, r.scale5};
        float dmg = m.damage * scale[std::clamp(v0.combo, 0, 4)] *
                    std::pow(r.comboFade, static_cast<float>(std::max(0, v0.combo - 4)));
        float zone = c.zone == Zone::Head ? r.zoneHead : c.zone == Zone::Torso ? r.zoneTorso : r.zoneLimb;
        ArmorId armor = c.zone == Zone::Head ? war.head : war.body;
        DamageType type = haft ? DamageType::Blunt : m.type;
        dmg *= grounded ? r.groundHitMul : zone;
        dmg *= gd.armor[static_cast<int>(armor)][static_cast<int>(type)];
        if (haft) dmg *= r.haftDamageMul;
        if (v0.state == State::Breath) dmg *= r.breathHurtMul;

        v.hp -= dmg;
        if (c.zone == Zone::Legs) v.legDamage += dmg;
        if (c.zone == Zone::Arms) v.armDamage += dmg;
        gainFury(a, dmg * r.furyDealt);
        gainFury(v, dmg * r.furyTaken);
        a.contact = Contact::Hit;
        w.hitStop = std::max(w.hitStop, light ? ticks(r.hitStopLight) : ticks(r.hitStopHeavy));
        Vec3 dir = fromYaw(a0.yaw);
        emit(armored && v.hp > 0 ? EventType::Absorb : EventType::Hit, attacker, moveIdx, c.point, dir,
             c.zone, dmg);

        if (v.hp <= 0) {
            kill(v, 1 - attacker);
            v.push = dir * (std::max(1.0f, m.pushHit) * kPushRate);
            return;
        }
        float posture = m.posture * r.postureHitMul * (haft ? r.haftPostureMul : 1.0f);
        if (armored) {
            addPosture(v, 1 - attacker, posture);
            return;
        }
        v.combo++;
        v.push = dir * (m.pushHit * kPushRate);
        if (grounded) {
            v.groundHit = 1;
            return;
        }
        bool guarding = v0.state == State::Block || v0.state == State::Parry || v0.state == State::Blockstun;
        bool openGuard = m.cls == MoveClass::Kick && guarding;
        bool high = aloft(v0) || v0.state == State::Launched;
        bool lifts = m.reaction == Reaction::Launch && !(haft && !high);
        if ((high || lifts) && m.reaction != Reaction::Knockdown && v.combo < ticks(r.maxCombo)) {
            enter(v, State::Launched);
            v.broken = 0;
            v.posture = std::min(r.postureMax - 1, v.posture + posture);
            v.vel = {0, lifts ? std::sqrt(2 * r.launchGravity * r.launchApex) : r.airLift, 0};
            v.jumps = v.airDash = 0;
            if (lifts) {
                emit(EventType::Launch, attacker, moveIdx, v.pos, dir);
            } else {
                v.push = dir * (std::min(m.pushHit, 0.25f) * kPushRate);
                if (aloft(a)) {
                    a.vel = {0, r.airLift, 0};
                    a.hover = 36;
                }
            }
            return;
        }
        bool down = m.reaction == Reaction::Knockdown || high || v.combo >= ticks(r.maxCombo);
        if (haft && m.reaction == Reaction::Knockdown && !aloft(v0) && v.combo < ticks(r.maxCombo))
            down = false;
        if (down) {
            enter(v, State::Knockdown);
            if (high) {
                v.vel = {0, -r.slamSpeed, 0};
                v.hover = a.hover = 0;
            }
            v.broken = 0;
            v.posture = std::min(r.postureMax - 1, v.posture + posture);
            return;
        }
        // Subtracting the active frame keeps the listed advantage exact on late contact.
        int base = m.hitstun > 0 ? m.hitstun : a0.lenActive + a0.lenRecovery;
        if (haft) base = a0.lenActive + a0.lenRecovery - 4;
        int stun = openGuard ? ticks(r.guardOpen) : base - activeFrame - ticks(r.comboDecay) * (v.combo - 1);
        enter(v, m.reaction == Reaction::Stagger ? State::Stagger : State::Hitstun);
        v.broken = 0;
        v.stun = std::max(6, stun);
        addPosture(v, 1 - attacker, openGuard ? m.posture : posture);
    }

    void applyBlock(int attacker, const Fighter& a0, const Move& m, int moveIdx, const Candidate& c,
                    int activeFrame) {
        Fighter &a = w.f[attacker], &v = w.f[1 - attacker];
        const Weapon& vw = gd.weapons[static_cast<int>(v.weapon)];
        bool haft = m.minReach > 0 && c.radius < m.minReach;
        float power = haft ? r.haftPostureMul : 1.0f;
        a.contact = Contact::Blocked;
        spend(v, 1 - attacker,
              lerp(r.blockCostMin, r.blockCostMax, clamp01(m.posture * power / 55.0f)) * vw.blockStaminaMul);
        w.hitStop =
            std::max(w.hitStop, m.cls == MoveClass::Light ? ticks(r.hitStopLight) : ticks(r.hitStopHeavy));
        Vec3 dir = fromYaw(a0.yaw);
        emit(EventType::Block, attacker, moveIdx, c.point, dir, c.zone, m.posture * power);

        float postureMul = vw.blockPostureMul;
        if (vw.shield) {
            if (v.shield > 0) {
                v.shield -= m.shieldDamage + m.posture * r.shieldPerPosture;
                if (v.shield <= 0) {
                    v.shield = 0;
                    emit(EventType::ShieldBreak, 1 - attacker, -1, c.point, dir);
                }
            } else {
                postureMul *= 1.4f;
            }
        }
        if (m.chip > 0) {
            // Chip never kills: finishing a guarding opponent takes a real opening.
            float before = v.hp;
            v.hp = std::max(std::min(before, 1.0f), before - m.damage * m.chip);
        }
        bool tip = c.radius > m.reach * 0.85f;
        int stun = m.blockstun - activeFrame + (tip ? m.tipAdv : 0) - (haft ? 4 : 0);
        enter(v, State::Blockstun);
        v.stun = std::max(4, stun);
        v.push = dir * (m.pushBlock * kPushRate);
        addPosture(v, 1 - attacker, m.posture * postureMul * power);
    }

    void applyParry(int attacker, const Move& m, int moveIdx, const Candidate& c) {
        Fighter &a = w.f[attacker], &v = w.f[1 - attacker];
        a.contact = Contact::Parried;
        enter(a, State::Stagger);
        a.broken = 0;
        a.stun = ticks(r.parriedStagger);
        a.push = fromYaw(a.yaw) * -2.0f;
        enter(v, State::Idle);
        v.riposte = ticks(r.riposteWindow);
        v.sinceBlockTap = 1000;
        gainFury(v, r.furyParry);
        w.hitStop = std::max(w.hitStop, ticks(r.hitStopParry));
        emit(EventType::Parry, 1 - attacker, moveIdx, c.point, fromYaw(v.yaw), Zone::Torso, m.posture);
        addPosture(a, attacker, r.parryPosture);
    }

    void resolve(const Candidate cand[2]) {
        const Fighter snap[2] = {w.f[0], w.f[1]};
        Verdict verdict[2] = {Verdict::None, Verdict::None};
        for (int i = 0; i < 2; ++i)
            if (cand[i].hit) verdict[i] = judge(snap[i], snap[1 - i], gd.moves[snap[i].move]);
        auto isGrab = [&](int i) {
            return snap[i].move >= 0 && gd.moves[snap[i].move].cls == MoveClass::Grab;
        };

        for (int i = 0; i < 2; ++i) {
            if (!cand[i].hit || !isGrab(i) || verdict[i] != Verdict::Hit) continue;
            bool struck = cand[1 - i].hit && !isGrab(1 - i) && verdict[1 - i] == Verdict::Hit;
            bool mutual = cand[1 - i].hit && isGrab(1 - i);
            if (struck || (mutual && i == 1)) continue;
            Fighter &a = w.f[i], &v = w.f[1 - i];
            if (mutual) {
                recover(a, 16);
                recover(v, 16);
                a.push = fromYaw(a.yaw) * -8.0f;
                v.push = fromYaw(v.yaw) * -8.0f;
                emit(EventType::GrabBreak, i, -1, cand[i].point);
                continue;
            }
            a.contact = Contact::Hit;
            enter(a, State::Grab);
            enter(v, State::Grabbed);
            a.performer = 1;
            v.performer = 0;
            v.broken = 0;
            a.vel = v.vel = a.push = v.push = {};
            v.yaw = yawOf(flat(a.pos - v.pos));
            emit(EventType::GrabStart, i, a.move, cand[i].point);
        }
        for (int i = 0; i < 2; ++i) {
            if (verdict[i] == Verdict::None || isGrab(i)) continue;
            const Move& m = gd.moves[snap[i].move];
            int idx = snap[i].move, af = snap[i].frame;
            switch (verdict[i]) {
                case Verdict::Hit:
                    applyHit(i, snap[i], m, idx, cand[i], af);
                    break;
                case Verdict::Blocked:
                    applyBlock(i, snap[i], m, idx, cand[i], af);
                    break;
                case Verdict::Parried:
                    applyParry(i, m, idx, cand[i]);
                    break;
                case Verdict::PerfectDodge: {
                    Fighter& v = w.f[1 - i];
                    w.f[i].contact = Contact::Evaded;
                    w.f[i].lenRecovery += ticks(r.perfectPunish);
                    v.instinct--;
                    v.stamina = std::min(r.staminaMax, v.stamina + r.dodgeCost);
                    emit(EventType::PerfectDodge, 1 - i, -1, v.pos);
                    break;
                }
                case Verdict::Countered: {
                    int counterIdx = snap[1 - i].move;
                    w.f[i].contact = Contact::Parried;
                    emit(EventType::Counter, 1 - i, counterIdx, cand[i].point);
                    Candidate back;
                    back.hit = true;
                    back.point = snap[i].pos + Vec3{0, 1.2f, 0};
                    back.radius = 10;
                    applyHit(1 - i, snap[1 - i], gd.moves[counterIdx], counterIdx, back, 0);
                    if (w.f[1 - i].state == State::Active) enter(w.f[1 - i], State::Recovery);
                    w.f[1 - i].lenRecovery = std::min(w.f[1 - i].lenRecovery, 14);
                    break;
                }
                case Verdict::None:
                    break;
            }
        }
    }

    void updateResources(int self) {
        Fighter& f = w.f[self];
        if (f.state == State::Dead || f.state == State::Execution) return;
        if (f.regenDelay > 0) f.regenDelay--;
        float regen = 0;
        if (f.state == State::Breath && f.frame >= ticks(r.breathWindup))
            regen = r.breathRegen;
        else if (f.regenDelay == 0)
            regen = r.staminaRegen * (f.state == State::Block ? 0.5f : 1.0f);
        if (f.exhaust) regen *= 0.5f;
        f.stamina = std::min(r.staminaMax, f.stamina + regen * kDt);
        if (f.winded && f.stamina >= r.windedUntil) f.winded = 0;

        bool reeling = f.state == State::Hitstun || f.state == State::Blockstun || f.state == State::Stagger;
        if (f.postureDelay > 0)
            f.postureDelay--;
        else if (!reeling) {
            float k = 0.6f + 0.6f * f.hp / r.hpMax;
            if (f.state == State::Breath) k *= 2;
            f.posture = std::max(0.0f, f.posture - r.postureDecay * k * kDt);
        }
        if (f.instinct < ticks(r.instinctMax) && ++f.instinctTimer >= ticks(r.instinctTicks)) {
            f.instinctTimer = 0;
            f.instinct++;
        }
        if (f.spears < ticks(r.spearMax) && ++f.spearTimer >= ticks(r.spearTicks)) {
            f.spearTimer = 0;
            f.spears++;
        }
        if (f.berserk > 0 && --f.berserk == 0) {
            f.exhaust = ticks(r.exhaustTicks);
            emit(EventType::Exhausted, self);
        } else if (f.exhaust > 0) {
            f.exhaust--;
        }
    }

    bool execRequest[2] = {false, false};

    void run(const InputFrame in[2]) {
        w.tick++;
        bool frozen = w.hitStop > 0;
        for (int i = 0; i < 2; ++i) readInput(w.f[i], in[i], frozen);
        if (frozen) {
            w.hitStop--;
            return;
        }
        const Fighter before[2] = {w.f[0], w.f[1]};
        for (int i = 0; i < 2; ++i) updateState(i, before[1 - i]);
        if (execRequest[0] != execRequest[1]) startExecution(execRequest[0] ? 0 : 1);
        if (execRequest[0] && execRequest[1]) clash();
        updatePairs();
        const Fighter placed[2] = {w.f[0], w.f[1]};
        for (int i = 0; i < 2; ++i) moveFighter(i, placed[1 - i]);
        separateAndBound();
        Candidate cand[2] = {sweep(0), sweep(1)};
        resolve(cand);
        updateShots();
        for (int i = 0; i < 2; ++i) updateResources(i);
        bool dead[2] = {w.f[0].state == State::Dead, w.f[1].state == State::Dead};
        if (!w.over && (dead[0] || dead[1])) {
            w.over = 1;
            w.winner = dead[0] && dead[1] ? 2 : dead[0] ? 1 : 0;
        }
    }
};

}  // namespace

bool transitionAllowed(State from, State to) { return (allowedFrom(from) & bit(to)) != 0; }

const char* stateName(State s) {
    static const char* names[] = {"Idle",      "Move",    "Jump",      "Startup", "Active", "Recovery",
                                  "Charge",    "Block",   "Parry",     "Dodge",   "Breath", "Hitstun",
                                  "Blockstun", "Stagger", "Knockdown", "Getup",   "Grab",   "Grabbed",
                                  "Execution", "Dead",    "Launched"};
    return names[static_cast<int>(s)];
}

InputFrame makeInput(Vec3 s, uint16_t buttons) {
    auto q = [](float v) { return static_cast<int8_t>(std::clamp(v, -1.0f, 1.0f) * 127.0f); };
    return {q(s.x), q(s.z), buttons};
}

Intent stickIntent(const Fighter& f, Vec3 target, float x, float z) {
    Vec3 s{x, 0, z};
    if (length(s) < 0.35f) return Intent::Neutral;
    float along = dot(normalized(s), normalized(flat(target - f.pos), fromYaw(f.yaw)));
    if (along > 0.7071f) return Intent::Forward;
    if (along < -0.7071f) return Intent::Back;
    return Intent::Side;
}

bool canAct(const Fighter& f) {
    return f.state == State::Idle || f.state == State::Move || f.state == State::Block ||
           f.state == State::Breath;
}

bool hasShield(const GameData& gd, const Fighter& f) {
    return gd.weapons[static_cast<int>(f.weapon)].shield && f.shield > 0;
}

int hurtboxes(const Fighter& f, Hurtbox out[8]) {
    Vec3 fwd = fromYaw(f.yaw), right{-fwd.z, 0, fwd.x}, p = f.pos;
    auto at = [&](float r, float u, float a) { return p + right * r + Vec3{0, u, 0} + fwd * a; };
    if (f.state == State::Knockdown || f.state == State::Dead) {
        out[0] = {{at(0, 0.2f, -0.8f), at(0, 0.2f, 0.7f), 0.22f}, Zone::Torso};
        return 1;
    }
    out[0] = {{at(0, 1.64f, 0.02f), at(0, 1.72f, 0.02f), 0.13f}, Zone::Head};
    out[1] = {{at(0, 1.0f, 0), at(0, 1.4f, 0), 0.21f}, Zone::Torso};
    out[2] = {{at(-0.24f, 1.4f, 0), at(-0.26f, 1.05f, 0.25f), 0.07f}, Zone::Arms};
    out[3] = {{at(0.24f, 1.4f, 0), at(0.26f, 1.05f, 0.25f), 0.07f}, Zone::Arms};
    out[4] = {{at(-0.12f, 0.9f, 0), at(-0.16f, 0.1f, 0.12f), 0.1f}, Zone::Legs};
    out[5] = {{at(0.12f, 0.9f, 0), at(0.16f, 0.1f, -0.12f), 0.1f}, Zone::Legs};
    return 6;
}

Capsule bladeAt(const GameData& gd, const Fighter& f, const Move& m, float u) {
    const BladePath& p = m.path;
    float yaw = f.yaw - lerp(p.yaw0, p.yaw1, u) * kDeg;
    float pitch = lerp(p.pitch0, p.pitch1, u) * kDeg;
    float ext = lerp(p.ext0, p.ext1, u) * m.reach;
    Vec3 dir = fromYaw(yaw) * detCos(pitch) + Vec3{0, detSin(pitch), 0};
    Vec3 hands = f.pos + Vec3{0, p.pivot, 0};
    return {hands + dir * 0.25f, hands + dir * ext, gd.weapons[static_cast<int>(f.weapon)].bladeRadius};
}

World makeDuel(const GameData& gd, int warriorA, int warriorB, float distance) {
    World w;
    int ids[2] = {warriorA, warriorB};
    for (int i = 0; i < 2; ++i) {
        Fighter& f = w.f[i];
        f.warrior = ids[i];
        f.weapon = gd.warriors[ids[i]].weapon;
        f.pos = {0, 0, (i == 0 ? -0.5f : 0.5f) * distance};
        f.yaw = i == 0 ? 0 : kPi;
        f.hp = gd.rules.hpMax;
        f.stamina = gd.rules.staminaMax;
        f.shield = gd.weapons[static_cast<int>(f.weapon)].shield ? gd.rules.shieldMax : 0;
        f.instinct = static_cast<int>(gd.rules.instinctMax);
        f.sinceBlockTap = 1000;
        f.spears = static_cast<int>(gd.rules.spearMax);
        for (int& a : f.bufAge) a = 1000;
    }
    return w;
}

void step(const GameData& gd, World& w, const InputFrame in[2], Events* events) {
    Sim sim{gd, gd.rules, w, events};
    sim.run(in);
}

uint64_t hashWorld(const World& w) {
    unsigned char bytes[sizeof(World)];
    std::memcpy(bytes, &w, sizeof(World));
    uint64_t h = 1469598103934665603ull;
    for (unsigned char b : bytes) h = (h ^ b) * 1099511628211ull;
    return h;
}

float floorAt(Vec3 p) {
    float y = 0;
    for (const Platform& s : kPlatforms) {
        float dx = p.x - s.x, dz = p.z - s.z;
        if (dx * dx + dz * dz < s.radius * s.radius && p.y >= s.height - kLedge) y = std::max(y, s.height);
    }
    return y;
}

}  // namespace skj
