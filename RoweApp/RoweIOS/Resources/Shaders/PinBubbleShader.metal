#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static inline float sdRoundedBox(float2 p, float2 halfSize, float radius) {
    float2 q = abs(p) - max(halfSize - float2(radius), float2(0.0));
    return length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
}

/// Layer 1: Rounded-box Liquid Glass backdrop refraction lens (adapted from LiquidGlassShader.metal).
/// Samples the softly blurred Pinboard behind the floating bubble with wavelength-separated RGB edges
/// and crisp specular/rim highlights.
[[ stitchable ]] half4 pinBackdropLens(
    float2 position,
    SwiftUI::Layer layer,
    float2 center,
    float2 halfSize,
    float cornerRadius,
    float power,
    float dispersion
) {
    half4 original = layer.sample(position);
    float2 delta = position - center;
    float2 safeHalf = max(halfSize, float2(8.0));
    float rCorner = clamp(cornerRadius, 2.0, min(safeHalf.x, safeHalf.y));
    float sd = sdRoundedBox(delta, safeHalf, rCorner);
    float feather = 1.25;
    if (sd > feather) {
        return original;
    }

    float minHalf = min(safeHalf.x, safeHalf.y);
    // Normalized radial depth: 0 at interior center, 1 at outer curved glass boundary.
    float rimWidth = max(minHalf * 0.46, 14.0);
    float edgeT = clamp(1.0 + sd / rimWidth, 0.0, 1.0);
    float2 grad = float2(
        sdRoundedBox(delta + float2(1.0, 0.0), safeHalf, rCorner) - sdRoundedBox(delta - float2(1.0, 0.0), safeHalf, rCorner),
        sdRoundedBox(delta + float2(0.0, 1.0), safeHalf, rCorner) - sdRoundedBox(delta - float2(0.0, 1.0), safeHalf, rCorner)
    );
    float gLen = length(grad);
    float2 dir = gLen > 0.0001 ? (grad / gLen) : float2(0.0);
    float2 tangent = float2(-dir.y, dir.x);

    float bend = pow(edgeT, 2.4) * power;
    float zoom = mix(1.0, 0.62, bend);
    float split = pow(edgeT, 2.6) * min(minHalf * 0.28, 22.0) * dispersion;

    float2 base = delta * (zoom - 1.0) - dir * (bend * 14.0);
    float2 redOff = clamp(base - dir * split * 1.15 + tangent * split * 0.22, -120.0, 120.0);
    float2 greenOff = clamp(base, -120.0, 120.0);
    float2 blueOff = clamp(base + dir * split * 1.25 - tangent * split * 0.22, -120.0, 120.0);

    half4 rS = layer.sample(position + redOff);
    half4 gS = layer.sample(position + greenOff);
    half4 bS = layer.sample(position + blueOff);
    half3 color = half3(rS.r, gS.g, bS.b);

    float topLight = pow(max(dot(dir, normalize(float2(-0.35, -0.85))), 0.0), 3.4);
    float specular = topLight * smoothstep(0.62, 0.98, edgeT) * 0.34;
    float rim = smoothstep(0.92, 0.99, edgeT) * (1.0 - smoothstep(0.99, 1.01, edgeT));
    float shade = smoothstep(0.78, 0.94, edgeT) * (1.0 - rim) * 0.03;
    color += half3(specular + rim * 0.28 - shade);

    float mask = 1.0 - smoothstep(-feather, feather, sd);
    return mix(original, half4(clamp(color, half3(0.0h), half3(1.0h)), 1.0h), half(mask));
}

/// Layer 2: Interior Meniscus Refraction for composer content (text, photos, live camera grid).
/// Keeps the central 72% crisp and distortion-free while bending and prismatically dispersing pixels
/// across the outer 28% curved bevel with a subtle velocity-coupled slosh wave.
[[ stitchable ]] half4 pinInteriorMeniscus(
    float2 position,
    SwiftUI::Layer layer,
    float2 boundsSize,
    float cornerRadius,
    float intensity,
    float sloshVelocity
) {
    float2 safeSize = max(boundsSize, float2(24.0));
    float2 center = safeSize * 0.5;
    float2 halfSize = safeSize * 0.5;
    float rCorner = clamp(cornerRadius, 4.0, min(halfSize.x, halfSize.y));
    float2 delta = position - center;
    float sd = sdRoundedBox(delta, halfSize, rCorner);
    if (sd > 1.5) {
        return half4(0.0h);
    }

    float minHalf = min(halfSize.x, halfSize.y);
    float r = clamp(1.0 + sd / max(minHalf, 1.0), 0.0, 1.0);
    if (r < 0.72 || intensity <= 0.001) {
        return layer.sample(position);
    }

    float rimT = clamp((r - 0.72) / 0.28, 0.0, 1.0);
    float smoothRim = rimT * rimT * (3.0 - 2.0 * rimT);

    float2 grad = float2(
        sdRoundedBox(delta + float2(1.0, 0.0), halfSize, rCorner) - sdRoundedBox(delta - float2(1.0, 0.0), halfSize, rCorner),
        sdRoundedBox(delta + float2(0.0, 1.0), halfSize, rCorner) - sdRoundedBox(delta - float2(0.0, 1.0), halfSize, rCorner)
    );
    float gLen = length(grad);
    float2 dir = gLen > 0.0001 ? (grad / gLen) : float2(0.0);

    float slosh = clamp(sloshVelocity, -1.0, 1.0) * sin(delta.x * 0.035 + delta.y * 0.025) * 3.5 * smoothRim;
    float pull = (smoothRim * 11.0 + slosh) * intensity;
    float rgbSplit = smoothRim * smoothRim * 7.5 * intensity;

    float2 baseOff = clamp(-dir * pull, -42.0, 42.0);
    float2 rOff = clamp(baseOff - dir * rgbSplit, -48.0, 48.0);
    float2 bOff = clamp(baseOff + dir * rgbSplit, -48.0, 48.0);

    half4 rS = layer.sample(position + rOff);
    half4 gS = layer.sample(position + baseOff);
    half4 bS = layer.sample(position + bOff);
    half alpha = max(gS.a, max(rS.a, bS.a));

    return half4(rS.r, gS.g, bS.b, alpha);
}
