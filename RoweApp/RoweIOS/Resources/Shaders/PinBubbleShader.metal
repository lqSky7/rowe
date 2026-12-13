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

/// Layer 4: High-IOR spherical/bevel optical lens with 5-band spectral chromatic dispersion
/// and folded Snell/TIR grazing rim reflection for pure-SwiftUI magnified glyphs (`+` / `pin.fill`)
/// seated behind the liquid glass lens. Zero UIKit/snapshot overhead, locked 120Hz GPU.
[[ stitchable ]] half4 crazyBubbleOpticalGlyphLens(
    float2 position,
    SwiftUI::Layer layer,
    float2 boundsSize,
    float cornerRadius,
    float power,
    float dispersion,
    float isDark
) {
    float2 safeSize = max(boundsSize, float2(24.0f));
    float2 halfSize = safeSize * 0.5f;
    float2 center = halfSize;
    float rCorner = clamp(cornerRadius, 6.0f, min(halfSize.x, halfSize.y));
    float2 delta = position - center;

    float3 sdg = sdgRoundedBox(delta, halfSize, rCorner);
    float sd = sdg.x;
    float feather = 1.25f;
    if (sd > feather) {
        return half4(0.0h);
    }
    half clipMask = half(1.0f - smoothstep(-feather, feather, sd));

    if (power <= 0.002f && dispersion <= 0.002f) {
        return layer.sample(position) * clipMask;
    }

    float minHalf = max(min(halfSize.x, halfSize.y), 1.0f);
    float bevelWidth = clamp(minHalf * 0.72f, 18.0f, 82.0f);
    float edgeT = clamp(1.0f + sd / bevelWidth, 0.0f, 1.0f);

    float2 dir = float2(sdg.y, sdg.z);
    float2 tangent = float2(-dir.y, dir.x);

    // 1. Clean spherical dome magnification in center (edgeT < 0.58) transitioning into steep grazing bend
    float pwr = clamp(power, 0.0f, 1.35f);
    float disp = clamp(dispersion, 0.0f, 1.35f);
    float centerMag = mix(1.0f, 0.66f + pow(edgeT, 2.35f) * 0.54f, pwr);
    float rimPull = pow(edgeT, 2.55f) * min(minHalf * 0.34f, 24.0f) * pwr;
    float2 baseOff = delta * (centerMag - 1.0f) * 0.58f - dir * rimPull;

    // 2. 5-band spectral chromatic dispersion (cyan -> cobalt -> green -> amber -> fiery red)
    // Stays completely aberration-free at center, ramps sharply across grazing edge (r > 0.62)
    float split = pow(edgeT, 2.25f) * min(minHalf * 0.36f, 17.5f) * disp;
    float2 tanShift = tangent * (split * 0.16f);

    float2 offRed    = clamp(baseOff - dir * (split * 1.28f) + tanShift, -76.0f, 76.0f);
    float2 offOrange = clamp(baseOff - dir * (split * 0.64f) + tanShift * 0.5f, -76.0f, 76.0f);
    float2 offGreen  = clamp(baseOff, -76.0f, 76.0f);
    float2 offCyan   = clamp(baseOff + dir * (split * 0.66f) - tanShift * 0.5f, -76.0f, 76.0f);
    float2 offBlue   = clamp(baseOff + dir * (split * 1.32f) - tanShift, -76.0f, 76.0f);

    half4 sR = layer.sample(position + offRed);
    half4 sO = layer.sample(position + offOrange);
    half4 sG = layer.sample(position + offGreen);
    half4 sC = layer.sample(position + offCyan);
    half4 sB = layer.sample(position + offBlue);

    // Preserve high-contrast dark/light glyph ink while emitting vivid spectral fringes at glyph edges
    half rCh = sR.r * 0.62h + sO.r * 0.38h;
    half gCh = sO.g * 0.20h + sG.g * 0.60h + sC.g * 0.20h;
    half bCh = sC.b * 0.38h + sB.b * 0.62h;

    half aR = sR.a * 0.62h + sO.a * 0.38h;
    half aG = sO.a * 0.20h + sG.a * 0.60h + sC.a * 0.20h;
    half aB = sC.a * 0.38h + sB.a * 0.62h;
    half outAlpha = clamp(max(aG, max(aR, aB)), 0.0h, 1.0h);

    // Spectral fringe injection where wavelength alphas diverge (makes black ink split into fiery red/orange & electric cyan/blue!)
    half3 baseRGB = half3(rCh, gCh, bCh);
    if (isDark < 0.5f) {
        // Light mode: dark ink splits into vibrant cyan/blue on outer edge and fiery orange/red on inner edge
        half redEdge = max(aR - aB, 0.0h);
        half blueEdge = max(aB - aR, 0.0h);
        half fringeStrength = half(smoothstep(0.32f, 0.92f, edgeT) * min(disp, 1.0f));
        half3 warmFringe = half3(0.98h, 0.30h, 0.08h) * redEdge * 1.15h;
        half3 coolFringe = half3(0.06h, 0.42h, 0.99h) * blueEdge * 1.15h;
        baseRGB = clamp(baseRGB + (warmFringe + coolFringe) * fringeStrength, 0.0h, 1.0h);
    } else {
        // Dark mode: light ink splits cleanly into bright cyan-blue & warm coral-gold spectral fringes
        half redEdge = max(aR - aB, 0.0h);
        half blueEdge = max(aB - aR, 0.0h);
        half fringeStrength = half(smoothstep(0.32f, 0.92f, edgeT) * min(disp, 1.0f));
        baseRGB = clamp(
            baseRGB + (half3(1.0h, 0.44h, 0.18h) * redEdge + half3(0.16h, 0.72h, 1.0h) * blueEdge) * fringeStrength * 0.85h,
            0.0h,
            1.0h
        );
    }

    // 3. Folded Snell/TIR grazing rim reflection (subtle radially folded mirror echo hugging the outer lip)
    float rimFoldMask = smoothstep(0.76f, 0.98f, edgeT) * smoothstep(0.20f, 0.85f, pwr);
    if (rimFoldMask > 0.01f) {
        float2 foldPos = center - delta * 0.54f + tangent * (split * 0.30f);
        half4 fR = layer.sample(foldPos - dir * (split * 0.42f));
        half4 fB = layer.sample(foldPos + dir * (split * 0.42f));
        half fAlpha = max(fR.a, fB.a) * half(rimFoldMask * 0.44f);
        half3 fTint = isDark < 0.5f
            ? mix(half3(0.08h, 0.36h, 0.96h), half3(0.96h, 0.32h, 0.10h), clamp(fR.a - fB.a + 0.5h, 0.0h, 1.0h))
            : mix(half3(0.24h, 0.78h, 1.0h), half3(1.0h, 0.52h, 0.22h), clamp(fR.a - fB.a + 0.5h, 0.0h, 1.0h));
        half3 foldedRGB = mix(half3(fR.r, (fR.g + fB.g) * 0.5h, fB.b), fTint * fAlpha, half(0.65f * disp));
        baseRGB = clamp(baseRGB + foldedRGB * half(rimFoldMask * 0.50f), 0.0h, 1.0h);
        outAlpha = clamp(max(outAlpha, fAlpha), 0.0h, 1.0h);
    }

    half finalA = outAlpha * clipMask;
    half3 finalRGB = min(baseRGB * clipMask, half3(finalA));
    return half4(finalRGB, finalA);
}

/// Layer 5: Physical Crystal Glass Shell (pure colorEffect — zero layer sampling overhead):
/// Combines:
///  - Touch-down & reverse-dock luminous 3-band caustic crescent arc (outer halo + saturated core + aqua/bright inner lip)
///  - Crisp dark refractive meniscus outer hairline + bright inner top-leading specular crescent lip
///  - Subtle prismatic bevel whisper while optically active (fades cleanly when settled for typing legibility)
[[ stitchable ]] half4 crazyBubbleGlassShell(
    float2 position,
    half4 color,
    float2 boundsSize,
    float padding,
    float cornerRadius,
    float opticalPower,
    float frostProgress,
    float causticProgress,
    float2 causticDir,
    float4 accentColor,
    float isDark
) {
    float2 center = boundsSize * 0.5f;
    float2 cardHalf = max(boundsSize * 0.5f - float2(padding), float2(8.0f));
    float rCorner = clamp(cornerRadius, 6.0f, min(cardHalf.x, cardHalf.y));
    float2 delta = position - center;

    float3 sdg = sdgRoundedBox(delta, cardHalf, rCorner);
    float sd = sdg.x;
    float2 dir = float2(sdg.y, sdg.z);

    float depth = max(-sd, 0.0f);
    float outside = max(sd, 0.0f);
    float insideMask = 1.0f - smoothstep(-0.9f, 0.9f, sd);

    float pwr = clamp(opticalPower, 0.0f, 1.2f);
    float frost = clamp(frostProgress, 0.0f, 1.0f);
    float caustic = clamp(causticProgress, 0.0f, 1.0f);
    float minHalf = max(min(cardHalf.x, cardHalf.y), 1.0f);

    // Premultiplied Porter-Duff accumulator
    float3 outRGB = float3(0.0f);
    float outA = 0.0f;

    // 1. Touch-down & dock luminous 3-band caustic crescent arc
    if (caustic > 0.003f) {
        float2 cAxis = length(causticDir) > 0.001f ? normalize(causticDir) : float2(0.0f, 1.0f);
        float arcDot = dot(dir, cAxis);
        float arcEnv = pow(smoothstep(-0.18f, 0.94f, arcDot), 1.45f);

        // Soft fade before padded canvas edge so outer halo never clips
        float borderDist = min(min(position.x, position.y), min(boundsSize.x - position.x, boundsSize.y - position.y));
        float edgeFade = smoothstep(0.0f, max(padding * 0.65f, 4.0f), borderDist);

        // Harmonized 3-band palette derived from Rowe's accent + electric optical blue/cyan refraction
        float3 acc = clamp(accentColor.rgb, float3(0.05f), float3(1.0f));
        float3 electricCore = mix(acc, float3(0.11f, 0.34f, 1.0f), 0.42f);
        float3 aquaInner    = mix(acc, float3(0.38f, 0.88f, 1.0f), 0.62f);
        float3 deepOuter    = mix(acc, float3(0.18f, 0.22f, 0.96f), 0.48f);

        float bandWidth = clamp(minHalf * 0.14f, 6.0f, 15.0f);
        float coreCenter = clamp(minHalf * 0.085f, 3.5f, 9.5f);

        float coreBand  = insideMask * exp(-pow((depth - coreCenter) / max(bandWidth * 0.56f, 2.5f), 2.0f));
        float innerAqua = insideMask * exp(-pow((depth - coreCenter * 2.15f) / max(bandWidth * 0.95f, 4.0f), 2.0f));
        float outerHalo = exp(-outside / max(padding * 0.36f, 4.5f)) * smoothstep(-3.0f, 2.5f, sd);

        float env = arcEnv * caustic * edgeFade;
        float cA = clamp((coreBand * 0.88f + innerAqua * 0.50f + outerHalo * 0.48f) * env, 0.0f, 0.94f);
        float3 cRGB = (electricCore * coreBand * 0.96f
                     + aquaInner * innerAqua * 0.58f
                     + deepOuter * outerHalo * 0.52f) * env;

        outRGB = min(cRGB, float3(cA));
        outA = cA;
    }

    // 2. Crisp dark refractive meniscus outer hairline (gives unmistakable 3D solid crystal edge)
    float meniscusBand = exp(-pow((sd + 0.35f) / 0.78f, 2.0f));
    float meniscusStrength = mix(0.26f, 0.12f, frost) * (0.48f + 0.52f * pwr);
    if (isDark < 0.5f) {
        // Light mode: crisp cool-slate refractive edge hairline composited source-over
        float darkA = clamp(meniscusBand * meniscusStrength, 0.0f, 1.0f);
        float3 darkPremul = float3(0.06f, 0.09f, 0.16f) * darkA;
        outRGB = darkPremul + outRGB * (1.0f - darkA);
        outA = darkA + outA * (1.0f - darkA);
    } else {
        // Dark mode: outer dark bevel shadow + crisp luminous inner glass rim
        float darkA = clamp(exp(-pow((sd - 0.65f) / 0.90f, 2.0f)) * (0.34f * (0.5f + 0.5f * pwr)), 0.0f, 1.0f);
        outRGB = outRGB * (1.0f - darkA);
        outA = darkA + outA * (1.0f - darkA);

        float rimA = clamp(exp(-pow((sd + 0.85f) / 0.80f, 2.0f)) * mix(0.30f, 0.16f, frost), 0.0f, 1.0f);
        float3 rimPremul = float3(0.92f, 0.95f, 1.0f) * rimA;
        outRGB = rimPremul + outRGB * (1.0f - rimA);
        outA = rimA + outA * (1.0f - rimA);
    }

    // 3. Bright inner top-leading specular crescent lip + subtle bottom-trailing bounce glint
    float topLight = pow(max(dot(dir, normalize(float2(-0.46f, -0.89f))), 0.0f), 3.2f);
    float botLight = pow(max(dot(dir, normalize(float2(0.42f, 0.91f))), 0.0f), 4.0f);
    float innerLip = insideMask * exp(-pow((depth - 2.1f) / 2.2f, 2.0f));
    float specScale = mix(1.0f, 0.42f, frost) * (0.45f + 0.55f * pwr);

    float specA = clamp((topLight * (isDark < 0.5f ? 0.72f : 0.46f) + botLight * (isDark < 0.5f ? 0.24f : 0.16f)) * innerLip * specScale, 0.0f, 1.0f);
    float3 specPremul = float3(1.0f, 1.0f, 1.0f) * specA;
    outRGB = specPremul + outRGB * (1.0f - specA);
    outA = specA + outA * (1.0f - specA);

    // 4. Subtle prismatic bevel whisper while moving/dragging (fades cleanly to 0 when settled for typing)
    float prismEnv = pwr * (1.0f - frost * 0.92f);
    if (prismEnv > 0.05f && insideMask > 0.01f) {
        float bevelBand = insideMask * exp(-pow((depth - 3.2f) / 2.8f, 2.0f));
        float angle = atan2(dir.y, dir.x);
        float3 prismColor = float3(
            0.55f + 0.45f * sin(angle * 2.0f + 0.4f),
            0.62f + 0.30f * sin(angle * 2.0f + 2.5f),
            0.70f + 0.30f * cos(angle * 2.0f - 0.6f)
        );
        float prismA = clamp(bevelBand * 0.13f * prismEnv, 0.0f, 1.0f);
        float3 prismPremul = prismColor * prismA;
        outRGB = prismPremul + outRGB * (1.0f - prismA);
        outA = prismA + outA * (1.0f - prismA);
    }

    float finalA = clamp(outA, 0.0f, 1.0f);
    float3 finalRGB = clamp(outRGB, float3(0.0f), float3(finalA));
    return half4(half3(finalRGB), half(finalA));
}
