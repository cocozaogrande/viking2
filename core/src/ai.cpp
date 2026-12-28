#include "skjald/ai.h"

namespace skj {
namespace {
bool strikes(const Move& m) { return m.cls != MoveClass::Counter; }
Vec3 sideOf(Vec3 to) { return {to.z, 0, -to.x}; }
}  // namespace

Brain::Percept Brain::perceive(const GameData& gd, const World& w, int self) {
    const Fighter& o = w.f[1 - self];
    Percept& now = history_[w.tick % kMemory];
    now = {o.state, o.move, o.frame, o.swing, o.contact, o.pos, o.hp, o.broken};
    int past = std::max(0, w.tick - delay_);
    Percept p = history_[past % kMemory];

    seenTicks_ += 1;
    if (p.state == State::Block || p.state == State::Blockstun || p.state == State::Parry) seenGuard_ += 1;
    if (p.state == State::Active && p.frame == 0 && p.move >= 0) {
        seenAttacks_[static_cast<int>(gd.moves[p.move].slot)] += 1;
        seenTotal_ += 1;
    }
    return p;
}

void Brain::press(uint16_t button, Vec3 stick, const char* why) {
    buttons_ |= button;
    stick_ = stick;
    decision_ = why;
}

InputFrame Brain::think(const GameData& gd, const World& w, int self) {
    const Difficulty& d = gd.difficulties[difficulty_];
    const Fighter& me = w.f[self];
    Percept p = perceive(gd, w, self);
    buttons_ = 0;
    stick_ = {};
    if (w.over) return {};

    Vec3 delta = flat(p.pos - me.pos);
    float dist = length(delta);
    Vec3 to = normalized(delta, fromYaw(me.yaw));

    if (w.tick < heavyUntil_) buttons_ |= BtnHeavy;
    if (w.tick < guardUntil_) buttons_ |= BtnBlock;

    if (me.state == State::Grabbed) {
        if (me.swing != grabbedSeen_ && me.frame == 2) {
            grabbedSeen_ = me.swing;
            if (rng_.chance(d.punish * 0.4f)) press(BtnGrab, {}, "break grab");
        }
        return makeInput(stick_, buttons_);
    }
    if (me.state == State::Knockdown) {
        if (getupChoice_ < 0) getupChoice_ = static_cast<int>(rng_.next() % 5);
        if (getupChoice_ == 1) stick_ = to * -1.0f;
        if (getupChoice_ == 2) stick_ = sideOf(to);
        if (getupChoice_ == 3) buttons_ |= BtnLight;
        decision_ = "get up";
        return makeInput(stick_, buttons_);
    }
    getupChoice_ = -1;

    if (me.state == State::Launched) {
        if (me.frame >= static_cast<int>(gd.rules.airTech) && rng_.chance(0.03f + 0.22f * d.punish))
            press(BtnDodge, to * -1.0f, "air escape");
        return makeInput(stick_, buttons_);
    }
    if (me.state == State::Jump && me.hover > 0 && dist < 3) {
        if (rng_.chance(0.35f)) press(BtnLight, {}, "air combo");
        return makeInput(stick_, buttons_);
    }
    if (me.state == State::Jump) {
        stick_ = to * (dist > 1.2f ? 1.0f : 0.0f);
        decision_ = "airborne";
        if (me.vel.y >= 0) buttons_ |= BtnJump;  // hold for the full height
        bool falling = me.frame > 8 && me.vel.y < 1.5f;
        if (falling && dist < 2.6f && rng_.chance(0.25f))
            press(rng_.chance(0.35f) ? BtnHeavy : BtnLight, to, "air attack");
        else if (falling && dist > 3.2f && !me.airDash && rng_.chance(0.08f))
            press(BtnDodge, to, "air dash");
        else if (falling && me.jumps == 1 && rng_.chance(0.02f))
            press(BtnJump, to, "second jump");
        return makeInput(stick_, buttons_);
    }
    // Someone standing on a rock has to be followed up there.
    if (canAct(me) && p.pos.y > me.pos.y + 0.8f && p.state != State::Jump && dist < 5 && rng_.chance(0.06f)) {
        press(BtnJump, to, "climb");
        return makeInput(stick_, buttons_);
    }

    if (feintAt_ == w.tick) {
        press(BtnDodge, {}, "feint");
        heavyUntil_ = -1;
        buttons_ &= static_cast<uint16_t>(~BtnHeavy);
        return makeInput(stick_, buttons_);
    }
    react(gd, w, self, p, dist, to);
    if (parryAt_ == w.tick) {
        press(BtnBlock, {}, "parry");
        guardUntil_ = w.tick + 14;
        return makeInput(stick_, buttons_);
    }
    if (dodgeAt_ == w.tick) {
        press(BtnDodge, dodgeStick_, "dodge");
        return makeInput(stick_, buttons_);
    }
    if (buttons_ & ~(BtnBlock | BtnHeavy)) return makeInput(stick_, buttons_);

    followUp(gd, me);
    if (buttons_ & (BtnLight | BtnHeavy | BtnDodge)) return makeInput(stick_, buttons_);

    if (canAct(me)) {
        bool finish = me.fury >= gd.rules.furyMax && dist <= gd.rules.execRange &&
                      ((p.state == State::Stagger && p.broken) || p.hp < gd.rules.execHp);
        if (finish) {
            press(BtnExec, {}, "execution");
            return makeInput(stick_, buttons_);
        }
        bool waiting = parryAt_ > w.tick || dodgeAt_ > w.tick || w.tick < guardUntil_;
        if (--modeTicks_ <= 0 && !waiting) {
            choose(gd, me, p, dist, to);
            if (heavyUntil_ > 0 && (buttons_ & BtnHeavy)) heavyUntil_ += w.tick;
            if (feintAt_ > 0 && (buttons_ & BtnHeavy)) feintAt_ += w.tick;
        }
    }
    if (length(stick_) == 0 && !(buttons_ & ~BtnBlock)) {
        stick_ = modeStick(gd, me, to, dist);
        if (mode_ == Mode::Guard) buttons_ |= BtnBlock;
        if (mode_ == Mode::Breathe) buttons_ |= BtnBreath;
    }
    return makeInput(stick_, buttons_);
}

void Brain::react(const GameData& gd, const World& w, int self, const Percept& p, float dist, Vec3 to) {
    const Difficulty& d = gd.difficulties[difficulty_];
    const Fighter& me = w.f[self];
    const Warrior& war = gd.warriors[me.warrior];

    if (me.riposte > 0 && canAct(me) && rng_.chance(0.15f + 0.5f * d.punish)) {
        press(BtnLight, {}, "riposte");
        return;
    }

    if (p.state == State::Startup && p.swing != seenSwing_ && p.move >= 0) {
        seenSwing_ = p.swing;
        delay_ = std::clamp(static_cast<int>((d.reactionMs + d.reactionVarMs * rng_.range(-1, 1)) * 0.06f), 6,
                            kMemory - 2);
        const Move& m = gd.moves[p.move];
        if (!strikes(m) || dist > m.maxRange() + 0.6f || !canAct(me)) return;
        int impact = m.startup + m.active / 2 - p.frame - delay_;
        float familiar = seenTotal_ > 4 ? seenAttacks_[static_cast<int>(m.slot)] / seenTotal_ : 0;
        float parry = std::min(0.85f, d.parry * (0.55f + war.defense * 0.7f) + d.adapt * familiar * 0.35f);
        if (m.cls == MoveClass::Grab || m.cls == MoveClass::Kick) {
            if (rng_.chance(d.punish * 0.8f)) {
                dodgeAt_ = w.tick + std::max(1, impact - 6);
                dodgeStick_ = to * -1.0f;
            }
            return;
        }
        float roll = rng_.unit();
        if (impact > 2 && roll < parry) {
            float slack = (1.0f - d.punish) * 7.0f;
            parryAt_ = w.tick + std::max(1, impact - 3 + static_cast<int>(rng_.range(-slack, slack)));
        } else if (roll < parry + 0.16f && impact > 1 && me.stamina > 30) {
            dodgeAt_ = w.tick + std::max(1, impact - 5 + static_cast<int>(rng_.range(-2, 2)));
            Vec3 side = sideOf(to) * (rng_.chance(0.5f) ? 1.0f : -1.0f);
            dodgeStick_ = std::fabs(m.path.yaw1 - m.path.yaw0) > 60 ? to * -1.0f : side;
        } else if (roll < parry + 0.16f + war.defense * (0.45f + 0.4f * d.punish) && me.stamina > 12) {
            guardUntil_ = w.tick + std::max(12, impact + 14);
            buttons_ |= BtnBlock;
            decision_ = "block";
        }
        return;
    }

    for (const Shot& s : w.shots) {
        if (!s.live || s.owner == self || s.id == shotSeen_) continue;
        shotSeen_ = s.id;
        if (!canAct(me)) break;
        int eta = static_cast<int>(length(flat(s.pos - me.pos)) / gd.rules.spearSpeed / kDt);
        if (eta < static_cast<int>(d.reactionMs * 0.06f)) break;
        float roll = rng_.unit();
        if (roll < d.parry * 0.6f) {
            parryAt_ = w.tick + std::max(1, eta - 4);
        } else if (roll < 0.25f + 0.35f * d.punish) {
            dodgeAt_ = w.tick + std::max(1, eta - 6);
            dodgeStick_ = sideOf(to) * (rng_.chance(0.5f) ? 1.0f : -1.0f);
        } else if (roll < 0.5f + 0.4f * d.punish) {
            guardUntil_ = w.tick + eta + 10;
        }
        return;
    }

    if (p.state == State::Charge && w.tick - chargeSeen_ > 40) {
        chargeSeen_ = w.tick;
        if (canAct(me) && dist < 6 && rng_.chance(d.punish)) {
            if (rng_.chance(0.45f))
                press(BtnLight, to, "stop charge");
            else
                guardUntil_ = w.tick + 26;
        }
        return;
    }

    bool whiffed = p.state == State::Recovery && p.move >= 0 &&
                   (p.contact == Contact::None || p.contact == Contact::Evaded);
    bool helpless = p.state == State::Stagger;
    if ((whiffed || helpless) && canAct(me) && p.swing != punishedSwing_) {
        punishedSwing_ = p.swing;
        if (!rng_.chance(helpless ? 0.5f + 0.5f * d.punish : d.punish)) return;
        guardUntil_ = -1;
        const Move& quick = gd.moves[gd.find(me.weapon, Slot::L1)];
        const Move& poke = gd.moves[gd.find(me.weapon, Slot::FL)];
        if (dist <= quick.maxRange())
            press(BtnLight, {}, "punish");
        else if (dist <= poke.maxRange() + 0.2f)
            press(BtnLight, to, "punish thrust");
        else if (dist < 5 && me.stamina > 40)
            press(BtnCharge, to, "punish charge");
    }
}

void Brain::followUp(const GameData& gd, const Fighter& me) {
    const Difficulty& d = gd.difficulties[difficulty_];
    if (me.state == State::Charge && me.frame == 14 + static_cast<int>(rng_.next() % 3)) {
        press(rng_.chance(0.7f) ? BtnLight : BtnHeavy, {}, "running attack");
        return;
    }
    if (me.state != State::Recovery || me.move < 0 || me.swing == ownSwing_ || me.frame < 2) return;
    ownSwing_ = me.swing;
    const Move& m = gd.moves[me.move];
    bool hit = me.contact == Contact::Hit;
    if (m.reaction == Reaction::Launch && hit) {
        if (rng_.chance(d.comboSkill)) press(BtnJump, {}, "chase");
        return;
    }
    if (m.cancelTo.empty() || me.stamina < 14) return;
    if (!hit && me.contact != Contact::Blocked) return;
    if (!rng_.chance(hit ? d.comboSkill : d.comboSkill * 0.45f)) return;
    bool last = m.cancelTo.size() == 1 && m.cancelTo[0] == Slot::JH;
    press(last || rng_.chance(hit ? 0.35f : 0.35f) ? BtnHeavy : BtnLight, {}, hit ? "combo" : "pressure");
}

void Brain::choose(const GameData& gd, const Fighter& me, const Percept& p, float dist, Vec3 to) {
    const Difficulty& d = gd.difficulties[difficulty_];
    const Warrior& war = gd.warriors[me.warrior];
    auto reach = [&](Slot s) { return gd.moves[gd.find(me.weapon, s)].maxRange(); };
    float poke = reach(Slot::FL), quick = reach(Slot::L1);
    float ideal = lerp(quick * 0.9f, poke + 0.5f, war.spacing);
    bool guarding = p.state == State::Block || p.state == State::Blockstun;
    float guardHabit = seenGuard_ / seenTicks_ * d.adapt;
    float energy = me.stamina > 35 ? 1.0f : 0.3f;
    float drive = war.aggression * energy * (me.berserk ? 2.0f : 1.0f);
    bool down = p.state == State::Knockdown || p.state == State::Getup;
    if (down) drive *= 0.15f;

    struct Option {
        float weight;
        int kind;
    };
    enum {
        Light,
        Thrust,
        Flank,
        RetreatCut,
        Heavy,
        Charged,
        ForwardHeavy,
        Counter,
        Kick,
        Grab,
        Rush,
        Leap,
        Dash,
        Hurl,
        Approach,
        Strafe,
        Retreat,
        Guard,
        Breathe,
        Rage,
        Count
    };
    float v[Count] = {};
    if (dist < quick) {
        v[Light] = 1.3f * drive;
        v[Flank] = 0.45f * drive;
        v[RetreatCut] = (dist < 1.1f ? 0.9f : 0.2f) * drive;
        v[Heavy] = (0.35f + (guarding ? 0.5f : 0.0f)) * drive;
        v[Charged] = (0.12f + (guarding ? 0.3f : 0.0f)) * drive;
        v[Counter] = 0.18f * war.defense * energy;
    }
    if (dist < poke && dist > quick * 0.6f) v[Thrust] = 1.1f * drive;
    if (dist < reach(Slot::FH) && dist > 1.2f) v[ForwardHeavy] = (0.4f + (guarding ? 0.3f : 0.0f)) * drive;
    if (dist < 1.4f) {
        float bonus = (guarding ? 1.0f : 0.15f) + guardHabit * 2.0f;
        v[Kick] = bonus * drive;
        v[Grab] = war.grabRate * bonus * 1.5f * energy;
    }
    if (dist > 2.8f && dist < 6 && me.stamina > 55) v[Rush] = war.chargeRate * drive * 0.9f;
    if (dist > 2.6f && dist < 8) v[Leap] = 0.7f * drive;
    if (dist > 3.2f) v[Dash] = 0.9f * drive;
    if (dist > 4 && me.spears > 0 && !down) v[Hurl] = 0.7f * drive;
    v[Approach] = std::max(0.0f, dist - ideal) * (0.7f + war.aggression) * energy;
    v[Strafe] = 0.55f * war.patience;
    v[Retreat] = (dist < ideal - 0.4f ? 0.5f * war.spacing : 0.05f) + (energy < 1 ? 0.7f : 0.0f);
    v[Guard] = dist < 3.2f ? 0.4f * war.defense * energy : 0;
    if (me.stamina < 40 && dist > 3.6f) v[Breathe] = 1.6f;
    if (me.fury >= gd.rules.furyMax && (me.hp < 45 || p.hp < 40)) v[Rage] = 0.35f;

    float total = 0;
    for (float x : v) total += x;
    float pick = rng_.unit() * total;
    int kind = Strafe;
    for (int i = 0; i < Count; ++i) {
        if (pick < v[i]) {
            kind = i;
            break;
        }
        pick -= v[i];
    }

    modeTicks_ = std::max(8, static_cast<int>(d.decisionGap * rng_.range(0.6f, 1.6f)));
    heavyUntil_ = feintAt_ = -1;
    auto mode = [&](Mode m, const char* why) {
        mode_ = m;
        decision_ = why;
    };
    switch (kind) {
        case Light:
            press(BtnLight, {}, "string");
            break;
        case Thrust:
            press(BtnLight, to, "thrust");
            break;
        case Flank:
            press(BtnLight, sideOf(to) * (rng_.chance(0.5f) ? 1.0f : -1.0f), "flank cut");
            break;
        case RetreatCut:
            press(BtnLight, to * -1.0f, "retreat cut");
            break;
        case Heavy:
            press(BtnHeavy, {}, "heavy");
            if (rng_.chance(d.feint)) feintAt_ = 7 + static_cast<int>(rng_.next() % 5);
            break;
        case Charged:
            press(BtnHeavy, {}, "charged heavy");
            heavyUntil_ = 24;
            break;
        case ForwardHeavy:
            press(BtnHeavy, to, "advancing heavy");
            break;
        case Counter:
            press(BtnHeavy, to * -1.0f, "back heavy");
            break;
        case Kick:
            press(BtnKick, {}, "kick");
            break;
        case Grab:
            press(BtnGrab, {}, "grab");
            break;
        case Rush:
            press(BtnCharge, to, "charge");
            break;
        case Leap:
            press(BtnJump, to, "leap in");
            break;
        case Dash:
            press(BtnDodge, to, "dash in");
            break;
        case Hurl:
            press(BtnThrow, {}, "spear");
            break;
        case Approach:
            mode(Mode::Approach, "approach");
            break;
        case Strafe:
            mode(rng_.chance(0.5f) ? Mode::StrafeLeft : Mode::StrafeRight, "circle");
            break;
        case Retreat:
            mode(Mode::Retreat, "retreat");
            break;
        case Guard:
            mode(Mode::Guard, "guard");
            break;
        case Breathe:
            mode(Mode::Breathe, "breathe");
            modeTicks_ = 70;
            break;
        case Rage:
            press(BtnExec, {}, "berserk");
            break;
        default:
            break;
    }
    if (kind < Approach) mode_ = rng_.chance(war.patience) ? Mode::StrafeLeft : Mode::Hold;
}

Vec3 Brain::modeStick(const GameData& gd, const Fighter& me, Vec3 to, float dist) const {
    Vec3 out = normalized(flat(me.pos), to * -1.0f);
    bool nearWall = length(flat(me.pos)) > gd.rules.arenaRadius - 2.0f;
    Vec3 s{};
    switch (mode_) {
        case Mode::Approach:
            s = dist > 1.1f ? to : Vec3{};
            break;
        case Mode::StrafeLeft:
            s = sideOf(to);
            break;
        case Mode::StrafeRight:
            s = sideOf(to) * -1.0f;
            break;
        case Mode::Retreat:
            s = to * -1.0f;
            break;
        case Mode::Guard:
            s = to * 0.4f;
            break;
        default:
            break;
    }
    if (nearWall && dot(s, out) > 0.2f) {
        Vec3 along{out.z, 0, -out.x};
        s = along * (dot(along, to) > 0 ? 1.0f : -1.0f) - out * 0.4f;
    }
    return s;
}

}  // namespace skj
