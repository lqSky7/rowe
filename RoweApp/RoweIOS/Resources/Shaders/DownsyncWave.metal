#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Realistic optical prism rainbow palette (soft, natural dispersion — never neon):
/// red -> orange -> gold -> mint/green -> cyan -> blue -> violet.
static float3 prismRainbow(float x) {
    float t = fract(x) * 7.0f;
    float3 c0 = float3(1.00f, 0.36f, 0.42f); // soft crimson
    float3 c1 = float3(1.00f, 0.66f, 0.30f); // warm amber
    float3 c2 = float3(1.00f, 0.90f, 0.36f); // pale gold
    float3 c3 = float3(0.38f, 0.92f, 0.60f); // soft emerald
    float3 c4 = float3(0.32f, 0.86f, 1.00f); // optical cyan
    float3 c5 = float3(0.46f, 0.60f, 1.00f); // prism blue
    float3 c6 = float3(0.80f, 0.48f, 1.00f); // soft violet

    if (t < 1.0f) return mix(c0, c1, smoothstep(0.0f, 1.0f, t));
    if (t < 2.0f) return mix(c1, c2, smoothstep(0.0f, 1.0f, t - 1.0f));
    if (t < 3.0f) return mix(c2, c3, smoothstep(0.0f, 1.0f, t - 2.0f));
    if (t < 4.0f) return mix(c3, c4, smoothstep(0.0f, 1.0f, t - 3.0f));
    if (t < 5.0f) return mix(c4, c5, smoothstep(0.0f, 1.0f, t - 4.0f));
    if (t < 6.0f) return mix(c5, c6, smoothstep(0.0f, 1.0f, t - 5.0f));
    return mix(c6, c0, smoothstep(0.0f, 1.0f, t - 6.0f));
}

/// 2-phase optical sync shader for iOS:
/// - Predominantly luminous pearlescent white light wave
/// - Bright, crisp rainbow prism halos hugging the edges of the white wave
/// - Softer, fainter rainbow trail left behind in the wake as the white wave moves up or down
/// - Zero-ghosting exit (lens displacement & blur settle to 0 before alpha fades)
[[ stitchable ]] half4 downsyncWaveShader(
    float2 position,
    SwiftUI::Layer layer,
    float2 viewSize,
    float progress,
    float intensity,
    float isDarkMode,
    float phaseMode
) {
    float env = clamp(intensity, 0.0f, 1.0f);
    if (env <= 0.001f || viewSize.x < 1.0f || viewSize.y < 1.0f) {
        return half4(0.0h);
    }

    float2 uv = position / viewSize;
    float aspect = viewSize.x / max(viewSize.y, 1.0f);

    float2 origin = float2(0.5f, -0.06f);
    float2 delta = uv - origin;
    float2 scaledDelta = float2(delta.x * aspect * 0.48f, delta.y);
    float radialDist = length(scaledDelta);

    float verticalFade = 1.0f - smoothstep(0.44f, 0.86f, uv.y);
    bool isExpanding = (phaseMode >= 0.5f);

    float crestRadius;
    float coreWidth;
    float trailWidth;
    if (!isExpanding) {
        // Upsync: white wave travels UP toward top edge, leaving a softer rainbow trail behind (below crest)
        crestRadius = mix(0.64f, 0.04f, progress);
        coreWidth = mix(0.11f, 0.075f, progress);
        trailWidth = mix(0.28f, 0.22f, progress);
    } else {
        // Downsync: white wave expands DOWN from top edge, leaving a softer rainbow trail behind (above crest)
        crestRadius = mix(-0.02f, 0.72f, progress);
        coreWidth = mix(0.09f, 0.16f, progress);
        trailWidth = mix(0.24f, 0.40f, progress);
    }

    float signedDist = radialDist - crestRadius;
    float normCore = signedDist / max(coreWidth, 0.02f);
    float whiteCore = exp(-normCore * normCore) * env * verticalFade;

    // Zero-ghosting envelope: displacement settles back to 1.0 well before the wave fades out
    float warpEnv = smoothstep(0.28f, 0.92f, env);
    float stretchEnv = exp(-normCore * normCore) * warpEnv * verticalFade;
    float lensScale = isExpanding
        ? (1.0f - 0.075f * stretchEnv)
        : (1.0f + 0.065f * stretchEnv);

    float2 p = clamp((origin + delta * lensScale) * viewSize, float2(0.5f), viewSize - 0.5f);

    // Smooth 16-tap Vogel spiral progressive blur
    float blurWidth = max(coreWidth * 2.2f, 0.16f);
    float blurBell = exp(-pow(signedDist / blurWidth, 2.0f));
    float topBlur = exp(-max(uv.y, 0.0f) * 3.0f) * (isExpanding ? exp(-progress * 2.8f) : smoothstep(0.15f, 0.88f, progress));
    float progBlurAmt = clamp(max(blurBell, topBlur * 0.72f) * warpEnv * verticalFade, 0.0f, 1.0f);
    float blurRadiusPx = progBlurAmt * (isExpanding ? 9.0f : 7.5f);

    half4 s0 = layer.sample(p);
    float3 refracted;
    if (blurRadiusPx < 0.5f) {
        refracted = float3(float(s0.r), float(s0.g), float(s0.b));
    } else {
        float3 acc = float3(0.0f);
        float wSum = 0.0f;
        const float goldenAngle = 2.39996323f;
        for (int i = 0; i < 16; i++) {
            float fi = float(i) + 0.5f;
            float rNorm = sqrt(fi / 16.0f);
            float theta = fi * goldenAngle;
            float2 off = float2(cos(theta), sin(theta)) * (rNorm * blurRadiusPx);
            float w = exp(-1.8f * rNorm * rNorm);
            half4 tap = layer.sample(clamp(p + off, float2(0.5f), viewSize - 0.5f));
            acc += float3(float(tap.r), float(tap.g), float(tap.b)) * w;
            wSum += w;
        }
        refracted = acc / max(wSum, 1e-4f);
    }

    // Optical prism spectrum across the arc + radial refraction gradient
    float horizontalSpectrum = uv.x * 1.05f;
    float radialSpectrum = (signedDist / max(coreWidth * 2.4f, 0.10f)) * 0.32f;
    float timeDrift = isExpanding ? (progress * 0.30f) : (-progress * 0.36f);
    float3 rainbowColor = prismRainbow(horizontalSpectrum + radialSpectrum + timeDrift);
    // Keep rainbow pearlescent & natural (slightly mixed toward luminous white)
    float3 softPrism = mix(rainbowColor, float3(1.0f, 0.99f, 0.98f), 0.22f);

    // 1. Bright, tight rainbow halos hugging the two edges of the white wave
    float edgeOffset = coreWidth * 0.92f;
    float edgeSigma = max(coreWidth * 0.52f, 0.032f);
    float outerEdgeHalo = exp(-pow((signedDist - edgeOffset) / edgeSigma, 2.0f)) * env * verticalFade;
    float innerEdgeHalo = exp(-pow((signedDist + edgeOffset) / edgeSigma, 2.0f)) * env * verticalFade;
    float brightEdgeHalo = clamp(outerEdgeHalo * 0.95f + innerEdgeHalo * 0.85f, 0.0f, 1.0f);

    // 2. Softer, fainter rainbow trail left behind the traveling white wave
    //    - Upsync (moving up): wake is at signedDist > 0 (below the crest)
    //    - Downsync (moving down): wake is at signedDist < 0 (above the crest)
    float wakeDist = isExpanding ? (-signedDist) : signedDist;
    float wakeMask = smoothstep(coreWidth * 0.35f, coreWidth * 1.45f, wakeDist);
    float wakeDecay = exp(-pow(max(wakeDist - coreWidth * 0.9f, 0.0f) / max(trailWidth, 0.08f), 1.6f));
    float softTrailHalo = wakeMask * wakeDecay * env * verticalFade;

    float topAccent = isExpanding
        ? (exp(-progress * 4.2f) * exp(-max(uv.y, 0.0f) * 4.5f) * env)
        : (exp(-max(uv.y, 0.0f) * 4.2f) * smoothstep(0.28f, 1.0f, progress) * env);

    // Predominantly luminous white core, brighter rainbow edges, noticeably softer rainbow trail
    float whiteGain = mix(0.46f, 0.60f, isDarkMode);
    float edgeGain  = mix(0.26f, 0.36f, isDarkMode);
    float trailGain = mix(0.10f, 0.16f, isDarkMode);

    float3 whiteLight = float3(1.0f, 0.995f, 0.99f) * (whiteCore * whiteGain + topAccent * 0.28f);
    float3 edgeLight  = softPrism * (brightEdgeHalo * edgeGain + topAccent * 0.14f);
    float3 trailLight = softPrism * (softTrailHalo * trailGain);
    float3 glowRGB = whiteLight + edgeLight + trailLight;

    float effectStrength = max(max(whiteCore, brightEdgeHalo * 0.88f), max(softTrailHalo * 0.55f, topAccent));
    float blendAmt = clamp(whiteCore * 1.05f + brightEdgeHalo * 0.82f + softTrailHalo * 0.45f + topAccent * 0.80f, 0.0f, 0.90f);
    float localAlpha = clamp(max(blurBell * warpEnv * verticalFade, effectStrength), 0.0f, 1.0f);

    float3 screened = 1.0f - (1.0f - clamp(refracted, 0.0f, 1.0f)) * (1.0f - clamp(glowRGB, 0.0f, 0.78f));
    float3 outRGB = mix(refracted, screened, blendAmt);

    return half4(half3(clamp(outRGB, 0.0f, 1.0f) * localAlpha), half(localAlpha));
}
