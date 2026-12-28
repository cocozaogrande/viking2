#include "skjald/math.h"

namespace skj {

float detSin(float a) {
    a = wrapAngle(a);
    if (a > kPi / 2) a = kPi - a;
    if (a < -kPi / 2) a = -kPi - a;
    float x2 = a * a;
    return a * (1.0f + x2 * (-1.0f / 6 + x2 * (1.0f / 120 + x2 * (-1.0f / 5040 + x2 * (1.0f / 362880)))));
}

float detCos(float a) { return detSin(a + kPi / 2); }

static float atanUnit(float z) {
    // Two half-angle reductions bring the argument under 0.2, where the series converges fast.
    z = z / (1.0f + std::sqrt(1.0f + z * z));
    z = z / (1.0f + std::sqrt(1.0f + z * z));
    float z2 = z * z;
    return 4.0f * z * (1.0f + z2 * (-1.0f / 3 + z2 * (1.0f / 5 + z2 * (-1.0f / 7 + z2 / 9))));
}

float detAtan2(float y, float x) {
    if (x == 0 && y == 0) return 0;
    float ax = std::fabs(x), ay = std::fabs(y);
    float r = ax >= ay ? atanUnit(ay / ax) : kPi / 2 - atanUnit(ax / ay);
    if (x < 0) r = kPi - r;
    return y < 0 ? -r : r;
}

SegmentHit closestSegments(Vec3 p1, Vec3 q1, Vec3 p2, Vec3 q2) {
    Vec3 d1 = q1 - p1, d2 = q2 - p2, r = p1 - p2;
    float a = dot(d1, d1), e = dot(d2, d2), f = dot(d2, r);
    float s = 0, t = 0;
    constexpr float eps = 1e-8f;
    if (a <= eps && e <= eps) return {length(r), 0};
    if (a <= eps) {
        t = clamp01(f / e);
    } else {
        float c = dot(d1, r);
        if (e <= eps) {
            s = clamp01(-c / a);
        } else {
            float b = dot(d1, d2), denom = a * e - b * b;
            s = denom > eps ? clamp01((b * f - c * e) / denom) : 0;
            t = (b * s + f) / e;
            if (t < 0) {
                t = 0;
                s = clamp01(-c / a);
            } else if (t > 1) {
                t = 1;
                s = clamp01((b - c) / a);
            }
        }
    }
    return {length((p1 + d1 * s) - (p2 + d2 * t)), s};
}

}  // namespace skj
