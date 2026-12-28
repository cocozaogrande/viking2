#include "skjald_duel.h"

#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/core/class_db.hpp>

using namespace godot;

namespace {
Vector3 gv(skj::Vec3 v) { return {v.x, v.y, v.z}; }
std::string text(const String& s) { return s.utf8().get_data(); }

// The holmgang field is open ground; props sit outside the reach of the boom.
struct OpenField : skj::SceneQuery {
    float ground(float, float) const override { return 0; }
    float sweep(skj::Vec3, skj::Vec3, float) const override { return 1; }
};
}  // namespace

String SkjaldDuel::load_data(const String& dir) {
    std::string error;
    auto reader = [](const std::string& path, std::string& out) {
        String p = String::utf8(path.c_str());
        if (!FileAccess::file_exists(p)) return false;
        out = text(FileAccess::get_file_as_string(p));
        return true;
    };
    if (!skj::loadGameData(text(dir), gd_, error, reader)) return String::utf8(error.c_str());
    loaded_ = true;
    return "";
}

bool SkjaldDuel::start(const String& a, const String& b, int ca, int cb, int difficulty, int64_t seed) {
    ERR_FAIL_COND_V(!loaded_, false);
    const skj::Warrior *wa = gd_.warrior(text(a)), *wb = gd_.warrior(text(b));
    ERR_FAIL_COND_V(!wa || !wb, false);
    int level = CLAMP(difficulty, 0, int(gd_.difficulties.size()) - 1);
    world_ = skj::makeDuel(gd_, int(wa - gd_.warriors.data()), int(wb - gd_.warriors.data()), 5.0f);
    previous_ = world_;
    controller_[0] = ca;
    controller_[1] = cb;
    for (int i = 0; i < 2; ++i) {
        brain_[i] = std::make_unique<skj::Brain>(level, uint64_t(seed) * 2 + 1 + i);
        latch_[i] = {};
        buttons_[i] = tapped_[i] = 0;
        stick_[i] = {};
    }
    stepper_ = {};
    events_.clear();
    camera_.reset();
    return true;
}

void SkjaldDuel::set_input(int player, Vector2 stick, int buttons, bool simple) {
    ERR_FAIL_INDEX(player, 2);
    stick_[player] = stick;
    // Presses are kept until the next tick, so a tap between two ticks is never lost.
    tapped_[player] |= static_cast<uint16_t>(buttons & ~buttons_[player]);
    buttons_[player] = static_cast<uint16_t>(buttons);
    simple_[player] = simple;
}

void SkjaldDuel::refill() {
    for (skj::Fighter& f : world_.f) {
        if (!skj::canAct(f)) return;
    }
    for (skj::Fighter& f : world_.f) {
        f.hp = gd_.rules.hpMax;
        f.shield = gd_.weapons[int(f.weapon)].shield ? gd_.rules.shieldMax : 0;
        f.legDamage = f.armDamage = 0;
    }
    // Practice starts with a full fury bar, so executions and berserk can be tried at any time.
    for (int i = 0; i < 2; ++i)
        if (controller_[i] == HUMAN && world_.f[i].berserk <= 0) world_.f[i].fury = gd_.rules.furyMax;
}

void SkjaldDuel::tick() {
    skj::InputFrame in[2];
    for (int i = 0; i < 2; ++i) {
        if (controller_[i] == BOT) {
            in[i] = brain_[i]->think(gd_, world_, i);
        } else if (controller_[i] == DUMMY) {
            in[i].buttons = dummy_;
        } else {
            // Player two shares the camera, so both sticks use the same screen directions.
            skj::Vec3 s = latch_[i].toWorld(stick_[i].x, stick_[i].y, camera_.yaw() * skj::kDeg);
            in[i] = skj::makeInput(s, static_cast<uint16_t>(buttons_[i] | tapped_[i]));
            if (simple_[i]) in[i] = skj::simpleAssist(gd_, world_, i, in[i]);
        }
        tapped_[i] = 0;
    }
    previous_ = world_;
    skj::step(gd_, world_, in, &events_);
}

int SkjaldDuel::advance(double dt, double time_scale) {
    int n = stepper_.advance(dt * time_scale);
    for (int i = 0; i < n; ++i) tick();
    return n;
}

void SkjaldDuel::step_once() { tick(); }

Dictionary SkjaldDuel::fighter(int i) const {
    ERR_FAIL_INDEX_V(i, 2, {});
    const skj::Fighter &f = world_.f[i], &p = previous_.f[i];
    float a = stepper_.alpha();
    Dictionary d;
    d["pos"] = gv(skj::lerp(p.pos, f.pos, a));
    d["yaw"] = skj::wrapAngle(p.yaw + skj::wrapAngle(f.yaw - p.yaw) * a);
    d["vel"] = gv(f.vel);
    d["push"] = gv(f.push);
    d["state"] = String(skj::stateName(f.state));
    d["frame"] = f.frame + (world_.hitStop > 0 ? 0.0 : double(a));
    d["move"] = f.move;
    d["swing"] = f.swing;
    d["contact"] = int(f.contact);
    d["startup"] = f.lenStartup;
    d["active"] = f.lenActive;
    d["recovery"] = f.lenRecovery;
    d["stun"] = f.stun;
    d["broken"] = f.broken != 0;
    d["hp"] = f.hp;
    d["stamina"] = f.stamina;
    d["posture"] = f.posture;
    d["fury"] = f.fury;
    d["shield"] = f.shield;
    d["winded"] = f.winded != 0;
    d["instinct"] = f.instinct;
    d["berserk"] = f.berserk;
    d["exhaust"] = f.exhaust;
    d["combo"] = f.combo;
    d["riposte"] = f.riposte;
    d["hover"] = f.hover;
    d["spears"] = f.spears;
    d["performer"] = f.performer != 0;
    d["dodge_dir"] = gv(f.dodgeDir);
    d["jumps"] = f.jumps;
    d["air_dash"] = f.airDash != 0;
    d["floor"] = skj::floorAt(f.pos);
    d["dodge_roll"] = f.dodgeChain != 0;
    d["leg_hurt"] = f.legDamage >= gd_.rules.limpAt;
    d["parry_window"] = f.parryWindow;
    return d;
}

Dictionary SkjaldDuel::status() const {
    Dictionary d;
    d["tick"] = world_.tick;
    d["hit_stop"] = world_.hitStop;
    d["over"] = world_.over != 0;
    d["winner"] = world_.winner;
    d["hash"] = String::num_uint64(skj::hashWorld(world_), 16);
    d["decision_a"] = brain_[0] ? String(brain_[0]->decision()) : String();
    d["decision_b"] = brain_[1] ? String(brain_[1]->decision()) : String();
    return d;
}

Array SkjaldDuel::shots() const {
    Array out;
    for (int i = 0; i < skj::kShots; ++i) {
        const skj::Shot &s = world_.shots[i], &p = previous_.shots[i];
        if (!s.live) continue;
        Dictionary d;
        d["id"] = s.id;
        d["owner"] = s.owner;
        d["pos"] = gv(p.live && p.id == s.id ? skj::lerp(p.pos, s.pos, stepper_.alpha()) : s.pos);
        d["vel"] = gv(s.vel);
        out.push_back(d);
    }
    return out;
}

Array SkjaldDuel::take_events() {
    static const char* names[] = {"swing",       "hit",           "block",         "parry",
                                  "counter",     "perfect_dodge", "posture_break", "shield_break",
                                  "wall_bounce", "wall_splat",    "charge",        "dodge",
                                  "feint",       "jump",          "land",          "grab_start",
                                  "grab_break",  "throw",         "execution",     "execution_contact",
                                  "berserk",     "exhausted",     "winded",        "absorb",
                                  "unblockable", "death",         "step",          "launch",
                                  "slam",        "air_tech",      "hurl",          "stick"};
    Array out;
    for (const skj::Event& e : events_) {
        Dictionary d;
        d["type"] = String(names[int(e.type)]);
        d["actor"] = e.actor;
        d["move"] = e.move;
        d["pos"] = gv(e.pos);
        d["dir"] = gv(e.dir);
        d["zone"] = int(e.zone);
        d["amount"] = e.amount;
        out.push_back(d);
    }
    events_.clear();
    return out;
}

Dictionary SkjaldDuel::move_info(int index) const {
    Dictionary d;
    if (index < 0 || index >= int(gd_.moves.size())) return d;
    static const char* classes[] = {"light", "heavy", "kick", "grab", "counter", "riposte", "throw"};
    static const char* slots[] = {"L1",   "L2",   "L3", "FL",     "BL",  "SL",  "NH",      "HH",
                                  "FH",   "BH",   "RL", "RH",     "JL",  "JH",  "RIPOSTE", "KICK",
                                  "GRAB", "RISE", "L4", "LAUNCH", "JL2", "JL3", "THROW"};
    static const char* types[] = {"cut", "pierce", "blunt"};
    const skj::Move& m = gd_.moves[index];
    d["id"] = String(m.id.c_str());
    d["class"] = String(classes[int(m.cls)]);
    d["slot"] = String(slots[int(m.slot)]);
    d["type"] = String(types[int(m.type)]);
    d["startup"] = m.startup;
    d["active"] = m.active;
    d["recovery"] = m.recovery;
    d["damage"] = m.damage;
    d["adv_hit"] = m.advHit;
    d["adv_block"] = m.advBlock;
    d["reach"] = m.reach;
    d["shake"] = m.shake;
    d["yaw0"] = m.path.yaw0;
    d["yaw1"] = m.path.yaw1;
    d["pitch0"] = m.path.pitch0;
    d["pitch1"] = m.path.pitch1;
    d["pivot"] = m.path.pivot;
    return d;
}

PackedVector3Array SkjaldDuel::blade_path(int index, float u) const {
    PackedVector3Array out;
    if (index < 0 || index >= int(gd_.moves.size())) return out;
    skj::Fighter still;
    still.weapon = gd_.moves[index].weapon;
    skj::Capsule c = skj::bladeAt(gd_, still, gd_.moves[index], u);
    out.push_back(gv(c.a));
    out.push_back(gv(c.b));
    return out;
}

PackedVector3Array SkjaldDuel::debug_hurtboxes(int i) const {
    PackedVector3Array out;
    ERR_FAIL_INDEX_V(i, 2, out);
    skj::Hurtbox boxes[8];
    int n = skj::hurtboxes(world_.f[i], boxes);
    for (int k = 0; k < n; ++k) {
        out.push_back(gv(boxes[k].c.a));
        out.push_back(gv(boxes[k].c.b));
        out.push_back({boxes[k].c.r, 0, 0});
    }
    return out;
}

Dictionary SkjaldDuel::camera(int player, double dt, double aspect) {
    static const OpenField field;
    float a = stepper_.alpha();
    auto at = [&](int i) { return skj::lerp(previous_.f[i].pos, world_.f[i].pos, a); };
    skj::CameraPose c =
        camera_.update(at(player), at(1 - player), field, float(aspect), float(dt), world_.hitStop > 0);
    Dictionary d;
    d["pos"] = gv(c.pos);
    d["look"] = gv(c.look);
    d["fov"] = c.fov;
    d["roll"] = c.roll;
    return d;
}

double SkjaldDuel::rule(const String& name) const {
    std::string n = text(name);
#define X(field) \
    if (n == #field) return gd_.rules.field;
    SKJ_RULES(X)
#undef X
    ERR_FAIL_V_MSG(0, "unknown rule " + name);
}

PackedStringArray SkjaldDuel::difficulties() const {
    PackedStringArray out;
    for (const auto& d : gd_.difficulties) out.push_back(String(d.id.c_str()));
    return out;
}

void SkjaldDuel::_bind_methods() {
    ClassDB::bind_method(D_METHOD("load_data", "dir"), &SkjaldDuel::load_data);
    ClassDB::bind_method(D_METHOD("start", "a", "b", "controller_a", "controller_b", "difficulty", "seed"),
                         &SkjaldDuel::start);
    ClassDB::bind_method(D_METHOD("set_input", "player", "stick", "buttons", "simple"),
                         &SkjaldDuel::set_input);
    ClassDB::bind_method(D_METHOD("set_dummy", "buttons"), &SkjaldDuel::set_dummy);
    ClassDB::bind_method(D_METHOD("refill"), &SkjaldDuel::refill);
    ClassDB::bind_method(D_METHOD("advance", "dt", "time_scale"), &SkjaldDuel::advance);
    ClassDB::bind_method(D_METHOD("step_once"), &SkjaldDuel::step_once);
    ClassDB::bind_method(D_METHOD("alpha"), &SkjaldDuel::alpha);
    ClassDB::bind_method(D_METHOD("fighter", "index"), &SkjaldDuel::fighter);
    ClassDB::bind_method(D_METHOD("status"), &SkjaldDuel::status);
    ClassDB::bind_method(D_METHOD("take_events"), &SkjaldDuel::take_events);
    ClassDB::bind_method(D_METHOD("shots"), &SkjaldDuel::shots);
    ClassDB::bind_method(D_METHOD("move_info", "index"), &SkjaldDuel::move_info);
    ClassDB::bind_method(D_METHOD("blade_path", "index", "u"), &SkjaldDuel::blade_path);
    ClassDB::bind_method(D_METHOD("debug_hurtboxes", "index"), &SkjaldDuel::debug_hurtboxes);
    ClassDB::bind_method(D_METHOD("camera", "player", "dt", "aspect"), &SkjaldDuel::camera);
    ClassDB::bind_method(D_METHOD("camera_shake", "dir", "amplitude"), &SkjaldDuel::camera_shake);
    ClassDB::bind_method(D_METHOD("camera_kick", "degrees"), &SkjaldDuel::camera_kick);
    ClassDB::bind_method(D_METHOD("camera_reset"), &SkjaldDuel::camera_reset);
    ClassDB::bind_method(D_METHOD("camera_options", "shake_scale"), &SkjaldDuel::camera_options);
    ClassDB::bind_method(D_METHOD("rule", "name"), &SkjaldDuel::rule);
    ClassDB::bind_method(D_METHOD("difficulties"), &SkjaldDuel::difficulties);
    BIND_ENUM_CONSTANT(HUMAN);
    BIND_ENUM_CONSTANT(BOT);
    BIND_ENUM_CONSTANT(DUMMY);
}
