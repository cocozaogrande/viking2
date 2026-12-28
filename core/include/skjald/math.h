#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>

// Metres, radians, Y up. yaw 0 looks along +Z and yaw +90 deg looks along +X.
namespace skj {

inline constexpr float kPi = 3.14159265358979f;
inline constexpr float kDeg = kPi / 180.0f;
inline constexpr int kTickRate = 60;
inline constexpr float kDt = 1.0f / kTickRate;

struct Vec3 {
    float x = 0, y = 0, z = 0;
    Vec3 operator+(Vec3 o) const { return {x + o.x, y + o.y, z + o.z}; }
    Vec3 operator-(Vec3 o) const { return {x - o.x, y - o.y, z - o.z}; }
    Vec3 operator*(float s) const { return {x * s, y * s, z * s}; }
    Vec3& operator+=(Vec3 o) { return *this = *this + o; }
    Vec3& operator-=(Vec3 o) { return *this = *this - o; }
};

inline float dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline Vec3 cross(Vec3 a, Vec3 b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
// sqrt is exactly rounded under IEEE 754, so it is safe inside the simulation.
inline float length(Vec3 v) { return std::sqrt(dot(v, v)); }
inline Vec3 normalized(Vec3 v, Vec3 fallback = {0, 0, 1}) {
    float l = length(v);
    return l > 1e-6f ? v * (1.0f / l) : fallback;
}
inline Vec3 flat(Vec3 v) { return {v.x, 0, v.z}; }
inline float flatDist(Vec3 a, Vec3 b) { return length(flat(a - b)); }
inline Vec3 lerp(Vec3 a, Vec3 b, float t) { return a + (b - a) * t; }
inline float lerp(float a, float b, float t) { return a + (b - a) * t; }
inline float clamp01(float v) { return std::clamp(v, 0.0f, 1.0f); }
inline float remapClamped(float v, float a, float b, float x, float y) {
    return lerp(x, y, clamp01((v - a) / (b - a)));
}

// libm trigonometry differs between platforms; the simulation only uses these.
float detSin(float a);
float detCos(float a);
float detAtan2(float y, float x);

inline float wrapAngle(float a) {
    while (a > kPi) a -= 2 * kPi;
    while (a <= -kPi) a += 2 * kPi;
    return a;
}
inline float yawOf(Vec3 d) { return detAtan2(d.x, d.z); }
inline Vec3 fromYaw(float yaw) { return {detSin(yaw), 0, detCos(yaw)}; }
inline float turnToward(float from, float to, float maxStep) {
    return wrapAngle(from + std::clamp(wrapAngle(to - from), -maxStep, maxStep));
}

struct Capsule {
    Vec3 a, b;
    float r = 0;
};

struct SegmentHit {
    float dist = 0;
    float s = 0;  // parameter on the first segment
};
SegmentHit closestSegments(Vec3 p1, Vec3 q1, Vec3 p2, Vec3 q2);

class Rng {
  public:
    explicit Rng(uint64_t seed = 1) : s_(seed * 0x9E3779B97F4A7C15ull + 0xD1B54A32D192ED03ull) {}
    uint32_t next() {
        s_ += 0x9E3779B97F4A7C15ull;
        uint64_t z = s_;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
        return static_cast<uint32_t>((z ^ (z >> 31)) >> 32);
    }
    float unit() { return static_cast<float>(next() >> 8) * (1.0f / 16777216.0f); }
    float range(float a, float b) { return a + (b - a) * unit(); }
    bool chance(float p) { return unit() < p; }

  private:
    uint64_t s_;
};

}  // namespace skj
