#include <metal_stdlib>
using namespace metal;

/// Matches `StatusShimmer.Uniforms`.
struct Uniforms {
    float4 accent;
    float4 shade;
    float4 first;
    float4 second;
    /// The view's width in points, seconds, and how much of the color and
    /// of the sparkles shows.
    float size;
    float time;
    float amount;
    float sparkles;
};

struct Corner {
    float4 position [[position]];
    float2 uv;
};

vertex Corner shimmerVertex(uint id [[vertex_id]]) {
    // One triangle that covers the view.
    float2 uv = float2((id << 1) & 2, id & 2);
    return { float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1), uv };
}

static float random(float2 seed) {
    return fract(sin(dot(seed, float2(127.1, 311.7))) * 43758.5453);
}

/// A four-pointed glint that swells, fades, and comes back somewhere else.
static float sparkle(float2 point, float index, float time) {
    float life = time / (2.6 + index * 0.55) + index * 0.37;
    float cycle = floor(life), age = fract(life);
    // Lit for a little over half of each cycle, so there are rests.
    float glow = sin(saturate(age / 0.6) * M_PI_F);
    // Golden-angle steps, so no two in a row land near each other.
    float angle = (cycle * 2.0 + index * 1.25 + random(float2(index, cycle)) * 0.35) * 2.39996;
    float reach = mix(7.5, 12.0, random(float2(cycle, index + 9)));
    // The ring's center, in points from the view's corner.
    float2 away = abs(point - (16.6 + reach * float2(cos(angle), sin(angle))));
    float arm = mix(2.6, 4.2, random(float2(index + 4, cycle))) * glow;
    if (arm < 0.05) return 0;
    float star = 1 - (sqrt(away.x / arm) + sqrt(away.y / arm));
    return saturate(star * 3.2) * glow;
}

fragment float4 shimmerFragment(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                texture2d<float> mark [[texture(0)]]) {
    constexpr sampler nearby(filter::linear, address::clamp_to_edge);
    float shape = mark.sample(nearby, in.uv).a;
    float2 p = in.uv * 2 - 1;
    float t = u.time;

    // Waves bent by other waves, which reads as liquid rather than stripes.
    float2 q = p + 0.45 * float2(sin(p.y * 2.3 + t * 0.61), cos(p.x * 2.1 - t * 0.53));
    float a = 0.5 + 0.5 * sin(q.x * 2.2 + q.y * 1.3 + t * 0.70);
    float b = 0.5 + 0.5 * sin(q.y * 2.6 - q.x * 1.1 - t * 0.47 + 1.7);
    // Mostly light and shade in one color.
    float3 flow = mix(u.accent.rgb, u.shade.rgb, smoothstep(0.2, 0.95, a));
    // Then a splash of another, small and faint, that comes and goes.
    float3 tint = mix(u.first.rgb, u.second.rgb, 0.5 + 0.5 * sin(t * 0.23));
    float visit = 0.35 + 0.65 * smoothstep(-0.3, 0.8, sin(t * 0.41));
    flow = mix(flow, tint, smoothstep(0.66, 1.0, b) * visit * 0.6);
    // A soft light passing through.
    float sheen = pow(0.5 + 0.5 * sin(q.x * 1.6 - q.y * 1.9 - t * 0.9), 6.0);
    flow = mix(flow, float3(1), sheen * 0.32);

    float stars = 0;
    for (int i = 0; i < 4; i++) stars = max(stars, sparkle(in.uv * u.size, float(i), t));
    stars *= u.sparkles;

    float3 fill = mix(u.accent.rgb, flow, u.amount);
    // White over the logo. Past its edge, a shade that shows on any background.
    float3 star = mix(u.shade.rgb, float3(1), shape);
    float alpha = max(shape, stars);
    return float4(mix(fill * shape, star * alpha, stars), alpha);
}
