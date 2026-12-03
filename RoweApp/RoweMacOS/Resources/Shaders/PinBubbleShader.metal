#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Analytic signed distance and outward unit normal for a rounded rectangle (zero finite-difference taps).
static inline float3 sdgRoundedBox(float2 p, float2 b, float r) {
    float2 w = abs(p) - (b - float2(r));
    float2 s = float2(p.x < 0.0f ? -1.0f : 1.0f, p.y < 0.0f ? -1.0f : 1.0f);
    float g = max(w.x, w.y);
    float2 q = max(w, float2(0.0f));
    float l = length(q);
    float d = (g > 0.0f ? l : g) - r;
    float2 n = s * (g > 0.0f ? (l > 0.0001f ? q / l : float2(0.0f)) : (w.x > w.y ? float2(1.0f, 0.0f) : float2(0.0f, 1.0f)));
    return float3(d, n.x, n.y);
}

/// Layer 1: Optical Liquid Glass Bubble backdrop lens (modeled on lnreader-ios LiquidGlassShader.metal).
/// Outputs transparent (half4(0.0h)) outside the bubble silhouette and refracts the softly blurred
/// Pinboard + bottom accent caustic underneath with wavelength-separated RGB edges and Fresnel highlights.
[[ stitchable ]] half4 pinBackdropLens(
    float2 position,
    SwiftUI::Layer layer,
    float2 center,
    float2 halfSize,
    float cornerRadius,
    float power,
    float dispersion,
    float isDark
) {
    float2 safeHalf = max(halfSize, float2(8.0f));
    float rCorner = clamp(cornerRadius, 3.0f, min(safeHalf.x, safeHalf.y));
    float2 delta = position - center;

    float3 sdg = sdgRoundedBox(delta, safeHalf, rCorner);
    float sd = sdg.x;
    float feather = 1.25f;
    if (sd > feather) {
        return half4(0.0h);
    }

    float minHalf = max(min(safeHalf.x, safeHalf.y), 1.0f);
    float bevelWidth = clamp(minHalf * 0.56f, 16.0f, 64.0f);
    float edgeT = clamp(1.0f + sd / bevelWidth, 0.0f, 1.0f);

    float2 dir = float2(sdg.y, sdg.z);
    float2 tangent = float2(-dir.y, dir.x);

    // Barrel optical zoom + curved bevel compression
    float zoom = mix(1.0f, 0.50f + pow(edgeT, 2.8f) * 0.72f, power);
    float split = pow(edgeT, 2.5f) * min(minHalf * 0.30f, 22.0f) * dispersion;

    float2 base = delta * (zoom - 1.0f) * 0.42f - dir * (pow(edgeT, 2.2f) * 16.0f * power);
    float2 redOff   = clamp(base - dir * split * 1.18f + tangent * split * 0.24f, -96.0f, 96.0f);
    float2 greenOff = clamp(base, -96.0f, 96.0f);
    float2 blueOff  = clamp(base + dir * split * 1.26f - tangent * split * 0.24f, -96.0f, 96.0f);

    half4 rS = layer.sample(position + redOff);
    half4 gS = layer.sample(position + greenOff);
    half4 bS = layer.sample(position + blueOff);
    half3 color = half3(rS.r, gS.g, bS.b);

    // Subtle optical glass frost so white/dark text inside the composer stays effortlessly legible
    float z = sqrt(max(1.0f - min(edgeT * edgeT, 1.0f), 0.0f));
    half3 glassTint = isDark > 0.5f ? half3(0.11h, 0.115h, 0.13h) : half3(0.96h, 0.965h, 0.98h);
    float frost = (isDark > 0.5f ? 0.34f : 0.42f) * (0.62f + 0.38f * (1.0f - z));
    color = mix(color, glassTint, half(frost));

    // Top-left specular highlight + bottom bounce + crisp Fresnel rim
    float topLight = pow(max(dot(dir, normalize(float2(-0.36f, -0.86f))), 0.0f), 3.2f);
    float bottomBounce = pow(max(dot(dir, normalize(float2(0.28f, 0.92f))), 0.0f), 3.6f);
    float specular = topLight * smoothstep(0.52f, 0.98f, edgeT) * 0.36f * max(power, 0.35f);
    float bounce = bottomBounce * smoothstep(0.68f, 0.99f, edgeT) * 0.14f * max(power, 0.35f);
    float rim = smoothstep(-2.2f, -0.3f, sd) * (1.0f - smoothstep(-0.1f, 1.2f, sd));
    float innerShade = smoothstep(0.74f, 0.95f, edgeT) * (1.0f - rim) * 0.035f;

    color += half3(specular + bounce + rim * 0.30f - innerShade);

    half mask = half(1.0f - smoothstep(-feather, feather, sd));
    return half4(clamp(color, half3(0.0h), half3(1.0h)) * mask, mask);
}

/// Layer 2: Pure-SwiftUI Interior Meniscus Refraction for composer content (typed text, links, photos,
/// and edge-to-edge live camera + photo library frames).
/// Never wrap UIViewRepresentable inside this shader: all inputs are pure SwiftUI primitives!
[[ stitchable ]] half4 pinInteriorMeniscus(
    float2 position,
    SwiftUI::Layer layer,
    float2 boundsSize,
    float cornerRadius,
    float intensity,
    float sloshVelocity
) {
    float2 safeSize = max(boundsSize, float2(24.0f));
    float2 halfSize = safeSize * 0.5f;
    float2 center = halfSize;
    float rCorner = clamp(cornerRadius, 4.0f, min(halfSize.x, halfSize.y));
    float2 delta = position - center;

    float3 sdg = sdgRoundedBox(delta, halfSize, rCorner);
    float sd = sdg.x;
    float feather = 1.2f;
    if (sd > feather) {
        return half4(0.0h);
    }
    half clipMask = half(1.0f - smoothstep(-feather, feather, sd));

    if (intensity <= 0.001f) {
        return layer.sample(position) * clipMask;
    }

    float minHalf = max(min(halfSize.x, halfSize.y), 1.0f);
    float bevelWidth = clamp(minHalf * 0.44f, 18.0f, 52.0f);
    float rimT = clamp(1.0f + sd / bevelWidth, 0.0f, 1.0f);

    float2 dir = float2(sdg.y, sdg.z);
    float2 tangent = float2(-dir.y, dir.x);

    // Subtle velocity-coupled liquid slosh across the entire bubble + strong meniscus bend at the outer bevel
    float slosh = clamp(sloshVelocity, -1.0f, 1.0f);
    float interiorWave = slosh * sin(delta.y * 0.028f + delta.x * 0.018f) * 2.4f;

    if (rimT < 0.02f && abs(slosh) < 0.02f) {
        return layer.sample(position) * clipMask;
    }

    float smoothRim = rimT * rimT * (3.0f - 2.0f * rimT);
    float pull = (smoothRim * 13.5f + interiorWave * (0.35f + 0.65f * smoothRim)) * intensity;
    float rgbSplit = (smoothRim * smoothRim * 7.0f + abs(slosh) * 1.8f * smoothRim) * intensity;

    float2 baseOff = clamp(-dir * pull + float2(0.0f, interiorWave * 0.8f), -34.0f, 34.0f);
    float2 rOff = clamp(baseOff - dir * rgbSplit + tangent * (rgbSplit * 0.2f), -36.0f, 36.0f);
    float2 bOff = clamp(baseOff + dir * rgbSplit - tangent * (rgbSplit * 0.2f), -36.0f, 36.0f);

    half4 rS = layer.sample(position + rOff);
    half4 gS = layer.sample(position + baseOff);
    half4 bS = layer.sample(position + bOff);
    half alpha = max(gS.a, max(rS.a, bS.a));

    return half4(rS.r, gS.g, bS.b, alpha) * clipMask;
}
