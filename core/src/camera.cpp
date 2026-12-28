#include "skjald/camera.h"

namespace skj {
namespace {

template <class T>
void spring(T& x, T& v, T goal, float halfLife, float dt) {
    float y = 2.0f * 0.69314718f / halfLife;
    T j0 = x - goal, j1 = v + j0 * y;
    float e = std::exp(-y * dt);
    x = (j0 + j1 * dt) * e + goal;
    v = (v - j1 * (y * dt)) * e;
}

float yawDeg(Vec3 d) { return std::atan2(d.x, d.z) / kDeg; }
Vec3 dirOf(float yaw, float pitch) {
    float c = std::cos(pitch * kDeg);
    return {std::sin(yaw * kDeg) * c, std::sin(pitch * kDeg), std::cos(yaw * kDeg) * c};
}
float wrapDeg(float a) { return wrapAngle(a * kDeg) / kDeg; }

}  // namespace

Vec3 project(const CameraPose& cam, Vec3 p, float aspect) {
    Vec3 right = normalized(cross(cam.look, {0, 1, 0}), {1, 0, 0});
    Vec3 up = cross(right, cam.look), d = p - cam.pos;
    float depth = dot(d, cam.look);
    if (depth < 0.05f) return {99, 99, depth};
    float t = std::tan(cam.fov * 0.5f * kDeg);
    return {dot(d, right) / (depth * t), dot(d, up) / (depth * t / aspect), depth};
}

void DuelCamera::shake(Vec3 dir, float amplitude) {
    if (amplitude * std::exp(-shakeTime_ * 8) < shakeAmp_ * std::exp(-shakeTime_ * 16) * 0.8f) return;
    shakeDir_ = normalized(dir);
    shakeAmp_ = amplitude;
    shakeTime_ = 0;
}

bool DuelCamera::framed(const CameraPose& pose, Vec3 player, Vec3 target, float aspect, float margin) const {
    float limit = 1 - 2 * margin;
    for (Vec3 base : {player, target})
        for (float h : {0.35f, 1.82f}) {
            Vec3 s = project(pose, base + Vec3{0, h, 0}, aspect);
            if (std::fabs(s.x) > limit || std::fabs(s.y) > limit) return false;
        }
    return true;
}

// correction 0..1 widens the lens, 1..2 lengthens the boom, 2..3 raises the camera.
CameraPose DuelCamera::compose(float correction, Vec3 player, Vec3 target, const SceneQuery& scene) const {
    CameraPose pose;
    pose.fov = lerp(fov_, std::max(fov_, tuning.fovMax), clamp01(correction));
    float boom = boom_ * (1 + 0.7f * clamp01(correction - 1));
    float pitch = std::min(75.0f, pitch_ + 40 * clamp01(correction - 2));
    Vec3 arm = dirOf(yaw_, -pitch) * -boom;
    float free = scene.sweep(focus_, focus_ + arm, tuning.probe);
    pose.pos = focus_ + arm * free;
    pose.pos.y = std::max(pose.pos.y, scene.ground(pose.pos.x, pose.pos.z) + tuning.probe + 0.05f);
    pose.look = normalized(focus_ - pose.pos, dirOf(yaw_, -pitch));

    // A corrected shot also turns toward the middle of both bodies.
    float aim = clamp01(correction * 2);
    if (aim > 0) {
        float yaw = yawDeg(pose.look), pitchNow = std::asin(pose.look.y) / kDeg;
        float loY = 1e9f, hiY = -1e9f, loP = 1e9f, hiP = -1e9f;
        for (Vec3 base : {player, target})
            for (float h : {0.35f, 1.82f}) {
                Vec3 d = base + Vec3{0, h, 0} - pose.pos;
                float y = wrapDeg(yawDeg(d) - yaw), p = std::atan2(d.y, length(flat(d))) / kDeg;
                loY = std::min(loY, y), hiY = std::max(hiY, y);
                loP = std::min(loP, p), hiP = std::max(hiP, p);
            }
        pose.look = dirOf(yaw + aim * 0.5f * (loY + hiY), lerp(pitchNow, 0.5f * (loP + hiP), aim));
    }
    return pose;
}

CameraPose DuelCamera::update(Vec3 player, Vec3 target, const SceneQuery& scene, float aspect, float dt,
                              bool frozen) {
    const CameraTuning& t = tuning;
    Vec3 up{0, t.chest, 0};
    float d = flatDist(player, target);
    float direct = yawDeg(flat(target - player));
    Vec3 focusGoal = lerp(player + up, target + up, t.focus) + Vec3{0, t.focusUp, 0};
    float offset = remapClamped(d, 1.2f, 4.5f, t.sideNear, t.sideFar);
    float boomGoal = std::clamp(t.boomBase + t.boomPer * d, t.boomMin, t.boomMax);
    float fovGoal = remapClamped(d, 2, 14, t.fovNear, t.fovFar) + fovKick_;
    float pitchGoal = remapClamped(d, 2, 14, t.pitchNear, t.pitchFar);
    pitchGoal += std::clamp((std::fabs(player.y - target.y) - 2) * 4, 0.0f, 14.0f);

    bool first = !ready_;
    if (first) {
        ready_ = true;
        focus_ = focusGoal;
        focusVel_ = {};
        yaw_ = direct + side_ * offset;
        boom_ = boomGoal;
        fov_ = fovGoal;
        pitch_ = pitchGoal;
        yawVel_ = escapeVel_ = boomVel_ = fovVel_ = pitchVel_ = 0;
        correction_ = tight_ = badSide_ = 0;
        shakeTime_ = 1;
    }

    // Shoulder choice with hysteresis.
    sinceSwap_ += dt;
    auto clearance = [&](float yawOffset, float pitch) {
        Vec3 arm = dirOf(direct + yawOffset, -pitch) * -boomGoal;
        return scene.sweep(focusGoal, focusGoal + arm, t.probe);
    };
    auto openness = [&](float s) { return clearance(s * offset, pitchGoal); };
    float here = openness(side_ > 0 ? 1.0f : -1.0f);
    bool offAxis = std::fabs(wrapDeg(direct - yaw_)) > 70;
    badSide_ = here < 0.85f || offAxis ? badSide_ + dt : 0;
    // A wall right behind the shoulder cannot wait for the hysteresis meant for passing props.
    bool walled = here < 0.7f && openness(-side_) > 0.85f;
    if (walled && (first || badSide_ > 0.05f)) {
        side_ = -side_;
        if (first)
            yaw_ = direct + side_ * offset;
        else
            sinceSwap_ = t.swapBlend;
        badSide_ = 0;
        here = openness(side_);
    } else if (badSide_ > t.swapHold && sinceSwap_ > t.swapGap) {
        float other = side_ > 0 ? -1.0f : 1.0f;
        bool nearer = std::fabs(wrapDeg(direct + other * offset - yaw_)) <
                      std::fabs(wrapDeg(direct - other * offset - yaw_));
        if (openness(other) > here + 0.1f || (offAxis && nearer)) {
            side_ = other;
            sinceSwap_ = 0;
        }
    }
    // Blocked on both shoulders: swing toward a side view and rise.
    bool cramped = std::max(here, openness(-side_)) < 0.8f;
    float escapeGoal = 0, tightPitch = pitchGoal;
    if (cramped) {
        float best = -1;
        for (float pitch : {pitchGoal, 28.0f, t.pitchTight})
            for (float extra : {0.0f, 30.0f, -30.0f, 60.0f, -60.0f, 90.0f, -90.0f, 130.0f, -130.0f}) {
                // Preferring the current escape keeps the camera from flapping between two equal exits.
                float score = clearance(side_ * offset + extra, pitch) - std::fabs(extra) * 0.0015f -
                              std::fabs(extra - escape_) * 0.0015f - pitch * 0.004f;
                if (score > best) best = score, escapeGoal = extra, tightPitch = pitch;
            }
    }
    if (first) {
        escape_ = escapeGoal;
        tight_ = cramped ? 1.0f : 0.0f;
        yaw_ += escape_;
        pitch_ = tightPitch;
    }
    spring(escape_, escapeVel_, escapeGoal, 0.15f, dt);
    tight_ = std::clamp(tight_ + (cramped ? dt : -dt) / 0.3f, 0.0f, 1.0f);

    float slack = sinceSwap_ < t.swapBlend ? t.swapBlend : t.rotHalf;

    // Near-contact headings are noisy, so the yaw rests unless the fighters truly switched sides.
    float error = wrapDeg(direct + side_ * offset + escape_ - yaw_);
    if (d >= 1.0f || std::fabs(error) > 50)
        spring(yaw_, yawVel_, yaw_ + error, d < 1.0f ? 0.3f : slack, dt);
    else
        yawVel_ *= std::exp(-dt * 12);
    yaw_ = wrapDeg(yaw_);

    pitchGoal = lerp(pitchGoal, tightPitch, tight_);
    fovGoal = lerp(fovGoal, 72.0f, tight_);

    spring(focus_, focusVel_, focusGoal, t.posHalf, dt);
    spring(boom_, boomVel_, boomGoal, boomGoal > boom_ ? t.outHalf : t.inHalf, dt);
    spring(pitch_, pitchVel_, pitchGoal, 0.15f, dt);
    spring(fov_, fovVel_, fovGoal, 0.1f, dt);
    fovKick_ *= std::exp(-dt * 6);

    float needed = 3;
    for (float c = 0; c < 3; c += 0.05f)
        if (framed(compose(c, player, target, scene), player, target, aspect, t.margin)) {
            needed = c;
            break;
        }
    correction_ =
        needed > correction_ ? needed : lerp(needed, correction_, std::exp(-dt * 0.693f / t.inHalf));
    CameraPose pose = compose(correction_, player, target, scene);

    if (!frozen) shakeTime_ += dt;
    float amp = shakeAmp_ * std::exp(-shakeTime_ * 16) * shakeScale;
    if (amp > 0.002f) {
        pose.pos += shakeDir_ * (amp * 0.16f * std::cos(shakeTime_ * 70));
        pose.roll = amp * 1.6f * std::sin(shakeTime_ * 55);
        pose.pos.y = std::max(pose.pos.y, scene.ground(pose.pos.x, pose.pos.z) + t.probe);
    }
    return pose;
}

}  // namespace skj
