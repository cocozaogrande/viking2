#include "skjald/input.h"

namespace skj {

Vec3 StickLatch::toWorld(float x, float y, float cameraYaw) {
    float mag = std::sqrt(x * x + y * y);
    if (mag < 0.2f) {
        held_ = false;
        return {};
    }
    float angle = std::atan2(x, y);
    if (!held_ || std::fabs(wrapAngle(angle - angle_)) > 30 * kDeg) {
        yaw_ = cameraYaw;
        angle_ = angle;
        held_ = true;
    }
    Vec3 fwd{std::sin(yaw_), 0, std::cos(yaw_)};
    Vec3 right{-fwd.z, 0, fwd.x};
    float k = std::min(1.0f, mag) / mag;
    return (right * x + fwd * y) * k;
}

InputFrame simpleAssist(const GameData& gd, const World& w, int self, InputFrame raw) {
    const Fighter &me = w.f[self], &o = w.f[1 - self];
    bool pressed =
        (raw.buttons & BtnLight) && !(me.held & (BtnLight | BtnHeavy | BtnKick | BtnCharge | BtnExec));
    // A held Light that was turned into another action must not count as a new Light press.
    uint16_t turned = static_cast<uint16_t>(me.held & (BtnHeavy | BtnKick | BtnCharge | BtnExec));
    if ((raw.buttons & BtnLight) && !(me.held & BtnLight) && turned && !(raw.buttons & turned)) {
        raw.buttons = static_cast<uint16_t>((raw.buttons & ~BtnLight) | turned);
        return raw;
    }
    if (!pressed || me.state == State::Jump || me.riposte > 0) return raw;
    auto swap = [&](Button b, bool neutral) {
        raw.buttons = static_cast<uint16_t>((raw.buttons & ~BtnLight) | b);
        if (neutral) raw.mx = raw.mz = 0;
        return raw;
    };
    if (me.state == State::Recovery && me.contact != Contact::None) {
        const Move* m = me.move >= 0 ? &gd.moves[me.move] : nullptr;
        return m && m->slot == Slot::L2 && o.stamina > 0 && me.contact == Contact::Blocked
                   ? swap(BtnHeavy, true)
                   : raw;
    }
    if (!canAct(me)) return raw;
    float dist = flatDist(me.pos, o.pos);
    const Move& quick = gd.moves[gd.find(me.weapon, Slot::L1)];
    const Move& poke = gd.moves[gd.find(me.weapon, Slot::FL)];
    bool stunned = o.state == State::Stagger && o.broken;
    if (me.fury >= gd.rules.furyMax && dist <= gd.rules.execRange && (stunned || o.hp < gd.rules.execHp))
        return swap(BtnExec, true);
    if (stunned && dist < 2.2f) return swap(BtnHeavy, true);
    if (o.state == State::Block && dist < 1.3f) return swap(BtnKick, true);
    if (dist <= quick.maxRange()) {
        raw.mx = raw.mz = 0;
        return raw;
    }
    Vec3 to = normalized(flat(o.pos - me.pos));
    if (dist <= poke.maxRange() + 0.3f) return makeInput(to, raw.buttons);
    if (dist < 6.5f && me.stamina > gd.rules.chargeCost && !me.winded) return swap(BtnCharge, false);
    return raw;
}

}  // namespace skj
