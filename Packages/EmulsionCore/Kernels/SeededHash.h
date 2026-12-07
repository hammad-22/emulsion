// The seeded hash shared by the film grain (Emulsion.ci.metal) and the digicam noise (Digicam.ci.metal).
#pragma once
#include <metal_stdlib>

// fract((seed + shift)·k) for whole-number seeds below 2^23 (photo seeds) without losing the fraction in float:
// seed = 4096·hi + lo, the hi part uses fract(4096·k) and the shift joins the small lo part. Below 4096 it equals
// fract((seed + shift)·k), so those seeds give the grain and noise they gave before the split.
static inline metal::float3 seededOffset(float seed, float shift) {
    float hi=metal::floor(seed/4096.0), lo=seed-hi*4096.0+shift;
    return metal::fract(metal::fract(hi*metal::float3(.4672177152,.9789207552,.0658319360))
                        +metal::fract(lo*metal::float3(.6180339887,.7548776662,.5698402910)));
}
// A value in −1…1 per lattice point; the seed enters through irrational multiples, so whole-number seeds stay independent.
static inline float seededHash(metal::float2 p, float seed, float shift) {
    metal::float3 q=metal::fract(metal::float3(p.xyx)*metal::float3(.1031,.1030,.0973)+seededOffset(seed,shift));
    q+=metal::dot(q,q.yzx+33.33);
    return metal::fract((q.x+q.y)*q.z)*2.0-1.0;
}
