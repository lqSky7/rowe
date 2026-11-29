#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Realistic optical prism rainbow palette (soft, natural dispersion):
/// red -> orange -> gold -> emerald -> cyan -> blue -> violet.
static float3 prismRainbow(float x) {
    float t = fract(x) * 7.0f;
    float3 c0 = float3(1.00f, 0.36f, 0.42f);
    float3 c1 = float3(1.00f, 0.66f, 0.30f);
    float3 c2 = float3(1.00f, 0.90f, 0.36f);
    float3 c3 = float3(0.38f, 0.92f, 0.60f);
    float3 c4 = float3(0.32f, 0.86f, 1.00f);
    float3 c5 = float3(0.46f, 0.60f, 1.00f);
    float3 c6 = float3(0.80f, 0.48f, 1.00f);

    if (t < 1.0f) return mix(c0, c1, smoothstep(0.0f, 1.0f, t));
    if (t < 2.0f) return mix(c1, c2, smoothstep(0.0f, 1.0f, t - 1.0f));
    if (t < 3.0f) return mix(c2, c3, smoothstep(0.0f, 1.0f, t - 2.0f));
    if (t < 4.0f) return mix(c3, c4, smoothstep(0.0f, 1.0f, t - 3.0f));
    if (t < 5.0f) return mix(c4, c5, smoothstep(0.0f, 1.0f, t - 4.0f));
    if (t < 6.0f) return mix(c5, c6, smoothstep(0.0f, 1.0f, t - 5.0f));
    return mix(c6, c0, smoothstep(0.0f, 1.0f, t - 6.0f));
}

struct WaveField {
    float2 uv;
    float2 origin;
    float2 delta;
    float signedDist;
    float coreWidth;
    float trailWidth;
    float verticalFade;
    float whiteCore;
    float stretchEnv;
    float progBlurAmt;
    bool isExpanding;
};

static WaveField evalWaveField(
    float2 position,
    float2 viewSize,
    float progress,
    float env,
    float phaseMode
) {
    WaveField f;
    f.uv = position / viewSize;
    float aspect = viewSize.x / max(viewSize.y, 1.0f);
    f.origin = float2(0.5f, -0.06f);
    f.delta = f.uv - f.origin;
    float2 scaledDelta = float2(f.delta.x * aspect * 0.44f, f.delta.y);
    float radialDist = length(scaledDelta);

    f.verticalFade = 1.0f - smoothstep(0.52f, 0.94f, f.uv.y);
    f.isExpanding = (phaseMode >= 0.5f);

    float crestRadius;
    if (!f.isExpanding) {
        // Emerge smoothly from below the visible horizon (0.98) and exit past the top edge (-0.26)
        crestRadius = mix(0.98f, -0.26f, progress);
        f.coreWidth = mix(0.22f, 0.16f, progress);
        f.trailWidth = mix(0.42f, 0.34f, progress);
    } else {
        crestRadius = mix(-0.04f, 0.82f, progress);
        f.coreWidth = mix(0.18f, 0.28f, progress);
        f.trailWidth = mix(0.38f, 0.56f, progress);
    }

    f.signedDist = radialDist - crestRadius;
    float normCore = f.signedDist / max(f.coreWidth, 0.02f);
    f.whiteCore = exp(-normCore * normCore) * env * f.verticalFade;

    float stretchBell = exp(-pow(f.signedDist / max(f.coreWidth * 1.45f, 0.12f), 2.0f));
    f.stretchEnv = stretchBell * env * f.verticalFade;

    float blurWidth = max(f.coreWidth * 2.15f, 0.28f);
    float blurBell = exp(-pow(f.signedDist / blurWidth, 2.0f));
    float topBlur = exp(-max(f.uv.y, 0.0f) * 2.4f)
        * (f.isExpanding ? exp(-progress * 2.2f) : (smoothstep(0.08f, 0.72f, progress) * (1.0f - smoothstep(0.78f, 1.0f, progress) * 0.55f)));
    f.progBlurAmt = clamp(max(blurBell, topBlur * 0.85f) * env * f.verticalFade, 0.0f, 1.0f);
    return f;
}

/// Pass 1 of 2-pass separable Gaussian optical sync shader:
/// Applies smooth liquid-glass stretch + 19-tap horizontal Gaussian blur (zero sparse-ring pixelation!).
[[ stitchable ]] half4 downsyncWaveBlurH(
    float2 position,
    SwiftUI::Layer layer,
    float2 viewSize,
    float progress,
    float intensity,
    float phaseMode
) {
    float env = clamp(intensity, 0.0f, 1.0f);
    if (env <= 0.001f || viewSize.x < 1.0f || viewSize.y < 1.0f) {
        return layer.sample(position);
    }

    WaveField f = evalWaveField(position, viewSize, progress, env, phaseMode);
    float lensScale = f.isExpanding
        ? (1.0f - 0.22f * f.stretchEnv)
        : (1.0f + 0.19f * f.stretchEnv);
    float2 p = clamp((f.origin + f.delta * lensScale) * viewSize, float2(0.5f), viewSize - 0.5f);

    float blurRadiusPx = f.progBlurAmt * (f.isExpanding ? 26.0f : 22.0f);
    if (blurRadiusPx < 0.4f) {
        half4 s0 = layer.sample(p);
        return half4(s0.rgb, 1.0h);
    }

    // 19-tap true 1D horizontal Gaussian kernel (combined with Pass 2 = 361 effective 2D Gaussian taps!)
    float stepPx = blurRadiusPx / 9.0f;
    float sigma = max(blurRadiusPx * 0.46f, 0.5f);
    float inv2Sigma2 = 0.5f / (sigma * sigma);

    float3 acc = float3(0.0f);
    float wSum = 0.0f;
    for (int i = -9; i <= 9; i++) {
        float dx = float(i) * stepPx;
        float w = exp(-dx * dx * inv2Sigma2);
        half4 tap = layer.sample(clamp(p + float2(dx, 0.0f), float2(0.5f), viewSize - 0.5f));
        acc += float3(float(tap.r), float(tap.g), float(tap.b)) * w;
        wSum += w;
    }
    return half4(half3(clamp(acc / max(wSum, 1e-4f), 0.0f, 1.0f)), 1.0h);
}

/// Pass 2 of 2-pass separable Gaussian optical sync shader:
/// Applies 19-tap vertical Gaussian blur on Pass 1 + luminous white core & rainbow edge halos.
/// ALWAYS outputs alpha = 1.0 while active so warped pixels NEVER ghost over unwarped UI.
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
        return layer.sample(position);
    }

    WaveField f = evalWaveField(position, viewSize, progress, env, phaseMode);
    float blurRadiusPx = f.progBlurAmt * (f.isExpanding ? 26.0f : 22.0f);

    float3 refracted;
    if (blurRadiusPx < 0.4f) {
        half4 s0 = layer.sample(position);
        refracted = float3(float(s0.r), float(s0.g), float(s0.b));
    } else {
        float stepPx = blurRadiusPx / 9.0f;
        float sigma = max(blurRadiusPx * 0.46f, 0.5f);
        float inv2Sigma2 = 0.5f / (sigma * sigma);

        float3 acc = float3(0.0f);
        float wSum = 0.0f;
        for (int i = -9; i <= 9; i++) {
            float dy = float(i) * stepPx;
            float w = exp(-dy * dy * inv2Sigma2);
            half4 tap = layer.sample(clamp(position + float2(0.0f, dy), float2(0.5f), viewSize - 0.5f));
            acc += float3(float(tap.r), float(tap.g), float(tap.b)) * w;
            wSum += w;
        }
        refracted = acc / max(wSum, 1e-4f);
    }

    // Predominantly luminous white core + brighter rainbow edge halos + softer trailing rainbow wake
    float horizontalSpectrum = f.uv.x * 1.05f;
    float radialSpectrum = (f.signedDist / max(f.coreWidth * 2.2f, 0.14f)) * 0.30f;
    float timeDrift = f.isExpanding ? (progress * 0.28f) : (-progress * 0.34f);
    float3 softPrism = mix(prismRainbow(horizontalSpectrum + radialSpectrum + timeDrift), float3(1.0f, 0.99f, 0.98f), 0.20f);

    float edgeOffset = f.coreWidth * 0.90f;
    float edgeSigma = max(f.coreWidth * 0.54f, 0.045f);
    float outerEdgeHalo = exp(-pow((f.signedDist - edgeOffset) / edgeSigma, 2.0f)) * env * f.verticalFade;
    float innerEdgeHalo = exp(-pow((f.signedDist + edgeOffset) / edgeSigma, 2.0f)) * env * f.verticalFade;
    float brightEdgeHalo = clamp(outerEdgeHalo * 0.95f + innerEdgeHalo * 0.85f, 0.0f, 1.0f);

    float wakeDist = f.isExpanding ? (-f.signedDist) : f.signedDist;
    float wakeMask = smoothstep(f.coreWidth * 0.30f, f.coreWidth * 1.40f, wakeDist);
    float wakeDecay = exp(-pow(max(wakeDist - f.coreWidth * 0.85f, 0.0f) / max(f.trailWidth, 0.12f), 1.5f));
    float softTrailHalo = wakeMask * wakeDecay * env * f.verticalFade;

    float topAccent = f.isExpanding
        ? (exp(-progress * 3.8f) * exp(-max(f.uv.y, 0.0f) * 3.8f) * env)
        : (exp(-max(f.uv.y, 0.0f) * 3.8f) * smoothstep(0.18f, 0.72f, progress) * (1.0f - smoothstep(0.75f, 1.0f, progress) * 0.65f) * env);

    float whiteGain = mix(0.48f, 0.62f, isDarkMode);
    float edgeGain  = mix(0.26f, 0.36f, isDarkMode);
    float trailGain = mix(0.10f, 0.16f, isDarkMode);

    float3 glowRGB = float3(1.0f, 0.995f, 0.99f) * (f.whiteCore * whiteGain + topAccent * 0.30f)
                   + softPrism * (brightEdgeHalo * edgeGain + topAccent * 0.14f)
                   + softPrism * (softTrailHalo * trailGain);

    float blendAmt = clamp(f.whiteCore * 1.05f + brightEdgeHalo * 0.82f + softTrailHalo * 0.45f + topAccent * 0.80f, 0.0f, 0.92f);
    float3 screened = 1.0f - (1.0f - clamp(refracted, 0.0f, 1.0f)) * (1.0f - clamp(glowRGB, 0.0f, 0.80f));
    float3 outRGB = mix(refracted, screened, blendAmt);

    return half4(half3(clamp(outRGB, 0.0f, 1.0f)), 1.0h);
}
