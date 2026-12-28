#include "skjald/data.h"

#include <cstdlib>
#include <functional>
#include <set>
#include <sstream>

namespace skj {
namespace {

struct Reader {
    const CsvRow& row;
    std::string& error;
    bool ok = true;

    std::string text(const char* key) {
        auto it = row.find(key);
        if (it == row.end()) {
            fail(key, "missing column");
            return "";
        }
        return it->second;
    }
    float num(const char* key) {
        std::string t = text(key);
        char* end = nullptr;
        float v = std::strtof(t.c_str(), &end);
        if (t.empty() || *end || !(v > -1e9f && v < 1e9f)) fail(key, "not a number: '" + t + "'");
        return v;
    }
    int integer(const char* key) {
        float v = num(key);
        if (v != static_cast<float>(static_cast<int>(v))) fail(key, "not an integer");
        return static_cast<int>(v);
    }
    template <class E>
    E choice(const char* key, const std::vector<const char*>& names) {
        return parse<E>(key, text(key), names);
    }
    template <class E>
    E parse(const char* key, const std::string& t, const std::vector<const char*>& names) {
        for (size_t i = 0; i < names.size(); ++i)
            if (t == names[i]) return static_cast<E>(i);
        fail(key, "unknown value '" + t + "'");
        return static_cast<E>(0);
    }
    void fail(const std::string& key, const std::string& why) {
        if (!ok) return;
        ok = false;
        auto id = row.find("id");
        error = (id == row.end() ? std::string("?") : id->second) + "." + key + ": " + why;
    }
};

const std::vector<const char*> kWeapons{"sword_shield", "dane_axe", "spear"};
const std::vector<const char*> kSlots{"L1",   "L2",   "L3", "FL",     "BL",  "SL",  "NH",      "HH",
                                      "FH",   "BH",   "RL", "RH",     "JL",  "JH",  "RIPOSTE", "KICK",
                                      "GRAB", "RISE", "L4", "LAUNCH", "JL2", "JL3", "THROW"};
const std::vector<const char*> kClasses{"light", "heavy", "kick", "grab", "counter", "riposte", "throw"};
const std::vector<const char*> kTypes{"cut", "pierce", "blunt"};
const std::vector<const char*> kReactions{"flinch", "knockback", "stagger", "knockdown", "launch"};
const std::vector<const char*> kArmor{"cloth", "leather", "mail", "helmet"};

bool table(const FileReader& read, const std::string& path, std::string& error,
           const std::function<void(Reader&)>& each) {
    std::string text;
    std::vector<CsvRow> rows;
    if (!read(path, text)) {
        error = path + ": cannot read";
        return false;
    }
    if (!parseCsv(text, rows, error)) {
        error = path + ": " + error;
        return false;
    }
    if (rows.empty()) {
        error = path + ": empty table";
        return false;
    }
    std::set<std::string> ids;
    for (const auto& row : rows) {
        Reader r{row, error};
        if (!ids.insert(r.text("id")).second) r.fail("id", "duplicate");
        if (r.ok) each(r);
        if (!r.ok) {
            error = path + ": " + error;
            return false;
        }
    }
    return true;
}

bool loadRules(const FileReader& read, const std::string& path, Rules& rules, std::string& error) {
    std::map<std::string, float*> fields;
#define X(n) fields[#n] = &rules.n;
    SKJ_RULES(X)
#undef X
    bool ok = table(read, path, error, [&](Reader& r) {
        auto it = fields.find(r.text("id"));
        if (it == fields.end()) return r.fail("id", "unknown rule");
        *it->second = r.num("value");
        fields.erase(it);
    });
    if (ok && !fields.empty()) {
        error = path + ": missing rule " + fields.begin()->first;
        return false;
    }
    return ok;
}

Move readMove(Reader& r) {
    Move m{};
    m.id = r.text("id");
    m.slot = r.choice<Slot>("slot", kSlots);
    m.cls = r.choice<MoveClass>("class", kClasses);
    m.type = r.choice<DamageType>("type", kTypes);
    m.reaction = r.choice<Reaction>("reaction", kReactions);
    m.startup = r.integer("startup");
    m.active = r.integer("active");
    m.recovery = r.integer("recovery");
    m.damage = r.num("damage");
    m.posture = r.num("posture");
    m.stamina = r.num("stamina");
    m.hitstun = r.integer("hitstun");
    m.blockstun = r.integer("blockstun");
    m.advHit = r.integer("adv_hit");
    m.advBlock = r.integer("adv_block");
    m.tipAdv = r.integer("tip_adv");
    m.reach = r.num("reach");
    m.minReach = r.num("min_reach");
    m.lunge = r.num("lunge");
    m.pushHit = r.num("push_hit");
    m.pushBlock = r.num("push_block");
    m.cancelFrom = r.integer("cancel_from");
    std::istringstream list(r.text("cancel_to"));
    for (std::string s; list >> s;) m.cancelTo.push_back(r.parse<Slot>("cancel_to", s, kSlots));
    m.armorFrom = r.integer("armor_from");
    m.armorTo = r.integer("armor_to");
    m.shieldDamage = r.num("shield_damage");
    m.chip = r.num("chip");
    m.path = {r.num("yaw0"), r.num("yaw1"), r.num("pitch0"), r.num("pitch1"),
              r.num("ext0"), r.num("ext1"), r.num("pivot")};
    m.hitStop = r.integer("hit_stop");
    m.shake = r.num("shake");
    return m;
}

}  // namespace

const Warrior* GameData::warrior(const std::string& id) const {
    for (const auto& w : warriors)
        if (w.id == id) return &w;
    return nullptr;
}

bool loadGameData(const std::string& dir, GameData& out, std::string& error, const FileReader& read) {
    GameData gd;
    for (auto& row : gd.moveIndex)
        for (int& i : row) i = -1;

    if (!loadRules(read, dir + "/rules.csv", gd.rules, error)) return false;

    unsigned armorSeen = 0;
    bool ok = table(read, dir + "/armor.csv", error, [&](Reader& r) {
        int a = r.choice<int>("id", kArmor);
        armorSeen |= 1u << a;
        for (int t = 0; t < static_cast<int>(kTypes.size()); ++t) gd.armor[a][t] = r.num(kTypes[t]);
    });
    if (!ok) return false;

    unsigned weaponSeen = 0;
    ok = table(read, dir + "/weapons.csv", error, [&](Reader& r) {
        int w = r.choice<int>("id", kWeapons);
        weaponSeen |= 1u << w;
        gd.weapons[w] = {r.text("id"),
                         r.integer("shield") != 0,
                         r.num("block_arc"),
                         r.integer("parry_window"),
                         r.num("block_stamina_mul"),
                         r.num("block_posture_mul"),
                         r.num("blade_radius")};
    });
    if (!ok) return false;
    if (armorSeen != (1u << kArmor.size()) - 1 || weaponSeen != (1u << kWeapons.size()) - 1) {
        error = dir + ": armor.csv or weapons.csv does not cover every id";
        return false;
    }

    ok = table(read, dir + "/moves.csv", error, [&](Reader& r) {
        Move m = readMove(r);
        std::string w = r.text("weapon");
        for (int i = 0; i < static_cast<int>(WeaponId::COUNT); ++i) {
            if (w != "any" && w != kWeapons[i]) continue;
            m.weapon = static_cast<WeaponId>(i);
            int& idx = gd.moveIndex[i][static_cast<int>(m.slot)];
            if (idx >= 0) return r.fail("slot", "already used by " + gd.moves[idx].id);
            idx = static_cast<int>(gd.moves.size());
            gd.moves.push_back(m);
        }
        if (w != "any") r.choice<int>("weapon", kWeapons);
    });
    if (!ok) return false;

    ok = table(read, dir + "/warriors.csv", error, [&](Reader& r) {
        gd.warriors.push_back({r.text("id"), r.choice<WeaponId>("weapon", kWeapons),
                               r.choice<ArmorId>("body", kArmor), r.choice<ArmorId>("head", kArmor),
                               r.num("speed_mul"), r.num("aggression"), r.num("patience"), r.num("defense"),
                               r.num("spacing"), r.num("grab_rate"), r.num("charge_rate")});
    });
    if (!ok) return false;

    ok = table(read, dir + "/difficulty.csv", error, [&](Reader& r) {
        gd.difficulties.push_back({r.text("id"), r.num("reaction_ms"), r.num("reaction_var_ms"),
                                   r.num("parry"), r.num("feint"), r.num("punish"), r.num("adapt"),
                                   r.integer("tokens"), r.num("decision_gap"), r.num("combo_skill")});
    });
    if (!ok || !validateMoves(gd, error)) return false;

    out = std::move(gd);
    return true;
}

bool validateMoves(const GameData& gd, std::string& error) {
    auto bad = [&](const Move& m, const std::string& why) {
        error = "moves.csv: " + m.id + ": " + why;
        return false;
    };
    for (const Move& m : gd.moves) {
        if (m.startup < 1 || m.active < 1 || m.recovery < 1)
            return bad(m, "phases must last at least 1 frame");
        bool strikes = m.cls != MoveClass::Counter && m.cls != MoveClass::Grab;
        if (strikes) {
            if (m.reach <= 0 || m.minReach >= m.reach) return bad(m, "reach must exceed min_reach");
            int tail = m.active + m.recovery;
            if (m.reaction == Reaction::Flinch && m.hitstun - tail != m.advHit)
                return bad(m, "on-hit data gives " + std::to_string(m.hitstun - tail) + ", declared " +
                                  std::to_string(m.advHit));
            if (m.reaction < Reaction::Knockdown && m.hitstun <= m.active) return bad(m, "hitstun too short");
            if (m.blockstun > 0 && m.blockstun - tail != m.advBlock)
                return bad(m, "on-block data gives " + std::to_string(m.blockstun - tail) + ", declared " +
                                  std::to_string(m.advBlock));
        }
        if (m.armorTo > m.startup) return bad(m, "armor must end within startup");
        if (!m.cancelTo.empty() && (m.cancelFrom < 1 || m.cancelFrom >= m.recovery))
            return bad(m, "cancel_from outside recovery");
        for (Slot s : m.cancelTo)
            if (gd.find(m.weapon, s) < 0) return bad(m, "cancels into a move the weapon lacks");
    }
    // 0 = unseen, 1 = on the current path, 2 = finished
    std::vector<int> mark(gd.moves.size());
    std::function<bool(int)> acyclic = [&](int i) {
        if (mark[i] == 1) return bad(gd.moves[i], "cancel loop");
        if (mark[i] == 2) return true;
        mark[i] = 1;
        for (Slot s : gd.moves[i].cancelTo)
            if (!acyclic(gd.find(gd.moves[i].weapon, s))) return false;
        mark[i] = 2;
        return true;
    };
    for (size_t i = 0; i < gd.moves.size(); ++i)
        if (!acyclic(static_cast<int>(i))) return false;

    for (int w = 0; w < static_cast<int>(WeaponId::COUNT); ++w)
        for (int s = 0; s < static_cast<int>(Slot::COUNT); ++s)
            if (gd.moveIndex[w][s] < 0 && static_cast<Slot>(s) != Slot::L3 &&
                static_cast<Slot>(s) != Slot::L4) {
                error = std::string("moves.csv: ") + kWeapons[w] + " has no move in slot " + kSlots[s];
                return false;
            }
    return true;
}

}  // namespace skj
