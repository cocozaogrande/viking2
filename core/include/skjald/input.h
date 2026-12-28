#pragma once
#include "skjald/sim.h"

namespace skj {

// Keeps stick directions stable while the camera swings.
class StickLatch {
  public:
    // stick: x = right, y = up. cameraYaw: direction the camera looks along.
    Vec3 toWorld(float x, float y, float cameraYaw);

  private:
    bool held_ = false;
    float yaw_ = 0;
    float angle_ = 0;
};

// Simple controls: the light button picks a sensible move. It only rewrites inputs,
// so damage and frame data are the same as in Normal.
InputFrame simpleAssist(const GameData& gd, const World& w, int self, InputFrame raw);

}  // namespace skj
