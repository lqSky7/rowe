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
    float isDark,
    float frostProgress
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

    // Crystal-clear transparent glass while moving (frostProgress = 0);
    // fades smoothly into legible optical frost once settled in input mode (frostProgress = 1).
    float z = sqrt(max(1.0f - min(edgeT * edgeT, 1.0f), 0.0f));
    float fp = clamp(frostProgress, 0.0f, 1.0f);
    half3 glassTint = isDark > 0.5f ? half3(0.11h, 0.115h, 0.13h) : half3(0.96h, 0.965h, 0.98h);
    float clearFrost = (isDark > 0.5f ? 0.04f : 0.06f) * (0.55f + 0.45f * (1.0f - z));
    float settledFrost = (isDark > 0.5f ? 0.34f : 0.42f) * (0.62f + 0.38f * (1.0f - z));
    float frost = mix(clearFrost, settledFrost, fp);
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

/// Layer 3: Apple Intelligence / GlassGlow volumetric luminous aura for Pinboard cards while tagging.
/// Derived from GlassGlow.metal's multi-blob volumetric light field + beveled edge refraction + outward bloom halo,
/// using exact analytical `sdgRoundedBox` so it tracks live SpringBoard card expansion at 120Hz with zero CPU snapshots.
[[ stitchable ]] half4 pinCardAppleGlow(
    float2 position,
    half4 color,
    float2 boundsSize,
    float padding,
    float cornerRadius,
    float phase,
    float intensity,
    float expandScale,
    float isDark
) {
    if (intensity <= 0.002f) {
        return half4(0.0h);
    }

    float2 center = boundsSize * 0.5f;
    float2 cardHalf = max(boundsSize * 0.5f - float2(padding), float2(12.0f)) * max(expandScale, 0.95f);
    float rCorner = clamp(cornerRadius, 6.0f, min(cardHalf.x, cardHalf.y));
    float2 delta = position - center;

    float3 sdg = sdgRoundedBox(delta, cardHalf, rCorner);
    float sd = sdg.x;
    float2 normal = float2(sdg.y, sdg.z);

    float boxH = max(cardHalf.y * 2.0f, 32.0f);
    float stretch = max(1.0f, (cardHalf.x / max(cardHalf.y, 1.0f)) / 1.15f);
    float2 p = float2(delta.x / (boxH * stretch), -delta.y / boxH);

    float3 palette[5] = {
        float3(0.66f, 0.35f, 0.99f),
        float3(0.22f, 0.76f, 0.99f),
        float3(0.98f, 0.44f, 0.72f),
        float3(1.00f, 0.62f, 0.28f),
        float3(0.42f, 0.46f, 1.00f)
    };
    float speeds[5] = { 1.05f, -0.88f, 1.32f, -1.14f, 0.74f };
    float offsets[5] = { 0.0f, 1.25f, 2.51f, 3.77f, 5.02f };

    float depth = max(-sd, 0.0f);
    float outside = max(sd, 0.0f);
    float bevelW = clamp(min(cardHalf.x, cardHalf.y) * 0.24f, 10.0f, 28.0f);
    float bev = pow(clamp(1.0f - depth / bevelW, 0.0f, 1.0f), 2.1f);
    float2 refractedP = p - float2(normal.x, -normal.y) * (0.065f * bev);

    float3 rimLight = float3(0.0f);
    float3 innerLight = float3(0.0f);
    float3 haloLight = float3(0.0f);

    for (int k = 0; k < 5; k++) {
        float ang = phase * speeds[k] + offsets[k];
        float2 blobPos = float2(
            0.54f * cos(ang) + 0.12f * sin(ang * 1.7f),
            0.48f * sin(ang * 0.92f) + 0.10f * cos(ang * 1.3f)
        );
        float r2 = 0.26f;

        float2 dRim = p - blobPos;
        rimLight += exp(-dot(dRim, dRim) / r2) * palette[k];

        float2 dIn = refractedP - blobPos;
        innerLight += exp(-dot(dIn, dIn) / (r2 * 1.15f)) * palette[k];

        float2 dHalo = p - blobPos;
        haloLight += exp(-dot(dHalo, dHalo) / (r2 * 1.85f)) * palette[k];
    }

    rimLight = 1.0f - exp(-1.55f * rimLight);
    innerLight = 1.0f - exp(-1.25f * innerLight);
    haloLight = 1.0f - exp(-1.45f * haloLight);

    float rimWidth = isDark > 0.5f ? 2.6f : 2.9f;
    float rimMask = exp(-abs(sd) / rimWidth);
    float3 rimRGB = rimMask * (mix(rimLight, float3(1.0f), 0.28f) * (isDark > 0.5f ? 1.15f : 0.95f));

    float insideMask = 1.0f - smoothstep(-1.0f, 1.0f, sd);
    float innerBand = insideMask * exp(-depth / 14.0f) * (isDark > 0.5f ? 0.42f : 0.28f);
    float3 innerRGB = innerBand * innerLight;

    float haloFalloff = exp(-outside / max(padding * 0.42f, 5.0f)) * smoothstep(-1.5f, 2.5f, sd);
    float borderDist = min(min(position.x, position.y), min(boundsSize.x - position.x, boundsSize.y - position.y));
    float edgeFade = smoothstep(0.0f, max(padding * 0.48f, 4.0f), borderDist);
    float3 haloRGB = haloFalloff * edgeFade * haloLight * (isDark > 0.5f ? 0.72f : 0.48f);

    float3 totalRGB = (rimRGB + innerRGB + haloRGB) * intensity;
    float outAlpha = clamp(max(totalRGB.r, max(totalRGB.g, totalRGB.b)), 0.0f, 1.0f);
    return half4(half3(clamp(totalRGB, float3(0.0f), float3(1.0f))), half(outAlpha));
}
