#pragma once
#include "skjald/math.h"

namespace skj {

struct SceneQuery {
    virtual ~SceneQuery() = default;
    virtual float ground(float x, float z) const = 0;
    // Free fraction of the way from a to b for a sphere, against solid geometry only.
    virtual float sweep(Vec3 a, Vec3 b, float radius) const = 0;
};

struct CameraPose {
    Vec3 pos;
    Vec3 look{0, 0, 1};  // unit direction
    float fov = 62;      // horizontal degrees
    float roll = 0;
};
// Normalised screen position in -1..1; z is the depth in metres.
Vec3 project(const CameraPose& cam, Vec3 p, float aspect);

struct CameraTuning {
    float focus = 0.55f, focusUp = 0.3f, chest = 1.3f;
    float sideFar = 18, sideNear = 32;
    float boomBase = 3.2f, boomPer = 0.55f, boomMin = 3.5f, boomMax = 9.0f;
    float fovNear = 60, fovFar = 74, fovMax = 80;
    float pitchNear = 8, pitchFar = 13, pitchTight = 48;
    float posHalf = 0.08f, rotHalf = 0.10f, outHalf = 0.06f, inHalf = 0.25f;
    float swapBlend = 0.35f, swapHold = 0.4f, swapGap = 1.5f;
    float margin = 0.08f;
    float probe = 0.25f;
};

class DuelCamera {
  public:
    CameraTuning tuning;
    float shakeScale = 1.0f;

    void reset() { ready_ = false; }
    // Positions are at the feet. frozen: hit stop, which also holds the shake phase.
    CameraPose update(Vec3 player, Vec3 target, const SceneQuery& scene, float aspect, float dt,
                      bool frozen = false);
    void shake(Vec3 dir, float amplitude);
    void kickFov(float degrees) { fovKick_ = degrees; }
    float yaw() const { return yaw_; }
    int side() const { return side_ > 0 ? 1 : -1; }
    bool framed(const CameraPose& pose, Vec3 player, Vec3 target, float aspect, float margin) const;

  private:
    CameraPose compose(float correction, Vec3 player, Vec3 target, const SceneQuery& scene) const;

    bool ready_ = false;
    Vec3 focus_, focusVel_;
    float yaw_ = 0, yawVel_ = 0;
    float boom_ = 4, boomVel_ = 0;
    float pitch_ = 10, pitchVel_ = 0;
    float fov_ = 62, fovVel_ = 0;
    float correction_ = 0;
    float side_ = 1;
    float badSide_ = 0, sinceSwap_ = 10, tight_ = 0;
    float escape_ = 0, escapeVel_ = 0;
    Vec3 shakeDir_;
    float shakeAmp_ = 0, shakeTime_ = 1, fovKick_ = 0;
};

}  // namespace skj
