#include "test.h"
using namespace skj;

namespace {
struct Box {
    Vec3 lo, hi;
};
// Rolling ground with two buildings that form a corner.
struct TestScene : SceneQuery {
    std::vector<Box> boxes{{{8, -2, -14}, {9, 4, 14}}, {{-14, -2, 8}, {14, 4, 9}}};
    float slope = 0;
    float ground(float x, float z) const override { return slope * (0.35f * z + 0.8f * std::sin(x * 0.4f)); }
    bool blocked(Vec3 p, float r) const {
        if (p.y < ground(p.x, p.z) + r * 0.5f) return true;
        for (const Box& b : boxes) {
            Vec3 q{std::clamp(p.x, b.lo.x, b.hi.x), std::clamp(p.y, b.lo.y, b.hi.y),
                   std::clamp(p.z, b.lo.z, b.hi.z)};
            if (length(p - q) < r) return true;
        }
        return false;
    }
    float sweep(Vec3 a, Vec3 b, float r) const override {
        int n = std::max(1, static_cast<int>(length(b - a) / 0.08f));
        for (int i = 1; i <= n; ++i)
            if (blocked(lerp(a, b, static_cast<float>(i) / static_cast<float>(n)), r))
                return static_cast<float>(i - 1) / static_cast<float>(n);
        return 1;
    }
};
constexpr float kAspect = 16.0f / 9.0f;
}  // namespace

TEST(camera_frames_both_fighters_in_500_positions) {
    Rng rng(5);
    int ticks = 0, framed = 0, clipped = 0;
    for (int i = 0; i < 500; ++i) {
        TestScene scene;
        scene.slope = i % 3 == 0 ? 1.0f : 0.0f;
        auto place = [&](float lo, float hi) {
            Vec3 p{rng.range(lo, hi), 0, rng.range(lo, hi)};
            p.y = scene.ground(p.x, p.z);
            return p;
        };
        // Every fourth case is pushed into the corner of the two buildings.
        Vec3 p = i % 4 == 0 ? place(6.4f, 7.5f) : place(-7, 7.5f);
        float ang = rng.range(-kPi, kPi), dist = rng.range(0.7f, 12);
        Vec3 t = p + fromYaw(ang) * dist;
        t.x = std::clamp(t.x, -12.0f, 7.5f);
        t.z = std::clamp(t.z, -12.0f, 7.5f);
        Vec3 vp = fromYaw(rng.range(-3, 3)) * rng.range(0, 4),
             vt = fromYaw(rng.range(-3, 3)) * rng.range(0, 4);
        DuelCamera cam;
        for (int k = 0; k < 90; ++k) {
            for (auto [pos, vel] : {std::pair{&p, vp}, std::pair{&t, vt}}) {
                *pos += vel * kDt;
                pos->x = std::clamp(pos->x, -12.0f, 7.5f);
                pos->z = std::clamp(pos->z, -12.0f, 7.5f);
                pos->y = scene.ground(pos->x, pos->z);
            }
            CameraPose pose = cam.update(p, t, scene, kAspect, kDt);
            if (flatDist(p, t) < 0.6f) continue;
            ++ticks;
            bool ok = cam.framed(pose, p, t, kAspect, cam.tuning.margin - 0.002f);
            framed += ok;
            if (!ok && getenv("DBG") && k % 20 == 0) {
                printf("i%d k%d corner%d slope%d d%.1f fov%.0f |", i, k, i % 4 == 0, i % 3 == 0,
                       flatDist(p, t), pose.fov);
                for (Vec3 b : {p, t})
                    for (float h : {.35f, 1.82f}) {
                        Vec3 q = project(pose, b + Vec3{0, h, 0}, kAspect);
                        printf(" (%.2f %.2f z%.1f)", q.x, q.y, q.z);
                    }
                printf(" camd%.1f\n", length(pose.pos - p));
            }
            clipped += scene.blocked(pose.pos, 0.1f);
        }
    }
    std::printf("  camera: %.2f%% framed over %d ticks, %d clips\n", 100.0 * framed / ticks, ticks, clipped);
    CHECK(framed >= ticks * 0.99);
    CHECK_EQ(clipped, 0);
}

TEST(camera_player_does_not_hide_target) {
    TestScene scene;
    scene.boxes.clear();
    for (float d = 1.2f; d < 12; d += 0.4f) {
        DuelCamera cam;
        CameraPose pose = cam.update({0, 0, 0}, {0, 0, d}, scene, kAspect, kDt);
        for (int i = 0; i < 60; ++i) pose = cam.update({0, 0, 0}, {0, 0, d}, scene, kAspect, kDt);
        Vec3 a = project(pose, {0, 1.3f, 0}, kAspect), b = project(pose, {0, 1.3f, d}, kAspect);
        float halfBody = 0.25f / (a.z * std::tan(pose.fov * 0.5f * kDeg));
        CHECK(std::fabs(a.x - b.x) > halfBody);
        CHECK(a.z < b.z);
    }
}

TEST(camera_does_not_spin_at_contact) {
    TestScene scene;
    scene.boxes.clear();
    DuelCamera cam;
    Rng rng(3);
    cam.update({0, 0, 0}, {0, 0, 0.9f}, scene, kAspect, kDt);
    float last = cam.yaw(), worst = 0;
    for (int i = 0; i < 300; ++i) {
        cam.update({0, 0, 0}, {rng.range(-0.25f, 0.25f), 0, 0.75f}, scene, kAspect, kDt);
        worst = std::max(worst, std::fabs(wrapAngle((cam.yaw() - last) * kDeg)) / kDeg);
        last = cam.yaw();
    }
    CHECK(worst < 1.0f);
}

TEST(camera_step_size_does_not_change_the_result_much) {
    TestScene scene;
    scene.boxes.clear();
    Vec3 out[2];
    int n = 0;
    for (int fps : {30, 240}) {
        DuelCamera cam;
        CameraPose pose;
        for (int i = 0; i <= fps * 2; ++i) {
            float s = static_cast<float>(i) / static_cast<float>(fps);
            pose = cam.update({s, 0, 0}, {0, 0, 4 + s}, scene, kAspect, 1.0f / static_cast<float>(fps));
        }
        out[n++] = pose.pos;
    }
    CHECK(length(out[0] - out[1]) < 0.15f);
}

TEST(stick_direction_survives_camera_swing) {
    StickLatch latch;
    Vec3 first = latch.toWorld(0, 1, 0);
    Vec3 later = latch.toWorld(0, 1, 2.0f);
    CHECK(length(first - later) < 1e-5f);
    latch.toWorld(0, 0, 2.0f);
    Vec3 released = latch.toWorld(0, 1, 2.0f);
    CHECK(length(released - Vec3{std::sin(2.0f), 0, std::cos(2.0f)}) < 1e-5f);
    // Screen right while looking along +Z is -X.
    StickLatch fresh;
    CHECK(fresh.toWorld(1, 0, 0).x < -0.99f);
}
