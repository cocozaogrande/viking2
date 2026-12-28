#pragma once
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/typed_array.hpp>
#include <memory>

#include "skjald/ai.h"
#include "skjald/camera.h"
#include "skjald/input.h"
#include "skjald/sim.h"

// Thin adapter: owns the duel, feeds it inputs and exposes state. No rules live here.
class SkjaldDuel : public godot::RefCounted {
    GDCLASS(SkjaldDuel, godot::RefCounted)

  public:
    enum Controller { HUMAN, BOT, DUMMY };

    godot::String load_data(const godot::String& dir);
    bool start(const godot::String& a, const godot::String& b, int controller_a, int controller_b,
               int difficulty, int64_t seed);
    void set_input(int player, godot::Vector2 stick, int buttons, bool simple);
    void set_dummy(int buttons) { dummy_ = static_cast<uint16_t>(buttons); }
    void refill();
    int advance(double dt, double time_scale);
    void step_once();
    double alpha() const { return stepper_.alpha(); }

    godot::Dictionary fighter(int i) const;
    godot::Dictionary status() const;
    godot::Array shots() const;
    godot::Array take_events();
    godot::Dictionary move_info(int index) const;
    // Hilt end, then tip, relative to the fighter with yaw 0.
    godot::PackedVector3Array blade_path(int index, float u) const;
    godot::PackedVector3Array debug_hurtboxes(int i) const;
    godot::Dictionary camera(int player, double dt, double aspect);
    void camera_shake(godot::Vector3 dir, double amplitude) {
        camera_.shake({float(dir.x), float(dir.y), float(dir.z)}, float(amplitude));
    }
    void camera_kick(double degrees) { camera_.kickFov(static_cast<float>(degrees)); }
    void camera_reset() { camera_.reset(); }
    void camera_options(double shake_scale) { camera_.shakeScale = static_cast<float>(shake_scale); }
    double rule(const godot::String& name) const;
    godot::PackedStringArray difficulties() const;

  protected:
    static void _bind_methods();

  private:
    void tick();
    skj::GameData gd_;
    bool loaded_ = false;
    skj::World world_, previous_;
    skj::FixedStepper stepper_;
    skj::Events events_;
    std::unique_ptr<skj::Brain> brain_[2];
    int controller_[2] = {HUMAN, BOT};
    bool simple_[2] = {false, false};
    uint16_t buttons_[2] = {0, 0}, tapped_[2] = {0, 0};
    godot::Vector2 stick_[2];
    skj::StickLatch latch_[2];
    uint16_t dummy_ = 0;
    skj::DuelCamera camera_;
};

VARIANT_ENUM_CAST(SkjaldDuel::Controller);
