#include <metal_stdlib>
using namespace metal;

struct WaveformVertexOut {
    float4 position [[position]];
    float2 uv;
};

constant float2 waveformPositions[4] = {
    float2(-1.0, -1.0),
    float2(1.0, -1.0),
    float2(-1.0, 1.0),
    float2(1.0, 1.0)
};

constant float2 waveformUVs[4] = {
    float2(0.0, -1.0),
    float2(1.0, -1.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0)
};

struct WaveformFragmentUniforms {
    float windowStartNormalized;
    float windowLengthNormalized;
    float amplitudeGain;
    float padding0;
    uint2 bucketCounts;
    uint2 bucketCountsPadding;
    float4 color;
    float viewportPixelWidth;
    float3 padding;
};

vertex WaveformVertexOut waveform_vertex(uint vertexID [[vertex_id]]) {
    WaveformVertexOut out;
    out.position = float4(waveformPositions[vertexID], 0.0, 1.0);
    out.uv = waveformUVs[vertexID];
    return out;
}

static float sampleWaveform(
    device const float *minWaveform,
    device const float *maxWaveform,
    constant WaveformFragmentUniforms &uniforms,
    float2 uv
) {
    uint totalBucketCount = uniforms.bucketCounts.x;
    uint completedBucketCount = min(uniforms.bucketCounts.y, totalBucketCount);
    if (totalBucketCount == 0 || completedBucketCount == 0) {
        return 0.0;
    }

    float viewportPixelWidth = max(1.0, uniforms.viewportPixelWidth);
    float clampedX = clamp(uv.x, 0.0, 1.0);
    float pixelIndex = floor(clampedX * (viewportPixelWidth - 1.0) + 0.5);
    float normalizedX = (viewportPixelWidth <= 1.0) ? 0.0 : (pixelIndex / (viewportPixelWidth - 1.0));
    float timelineX = uniforms.windowStartNormalized + (normalizedX * uniforms.windowLengthNormalized);
    if (timelineX < 0.0 || timelineX > 1.0) {
        return 0.0;
    }

    float bucketFloat = timelineX * float(totalBucketCount - 1);
    uint bucketIndex = uint(clamp(bucketFloat, 0.0, float(totalBucketCount - 1)));
    if (bucketIndex >= completedBucketCount) {
        return 0.0;
    }

    float minAmplitude = clamp(minWaveform[bucketIndex] * uniforms.amplitudeGain, -1.0, 1.0);
    float maxAmplitude = clamp(maxWaveform[bucketIndex] * uniforms.amplitudeGain, -1.0, 1.0);

    float falloff = max(0.002, 4.0 * length(fwidth(uv)));
    float lower = smoothstep(minAmplitude - falloff, minAmplitude, uv.y);
    float upper = 1.0 - smoothstep(maxAmplitude, maxAmplitude + falloff, uv.y);

    return lower * upper;
}

fragment half4 waveform_fragment(
    WaveformVertexOut in [[stage_in]],
    device const float *minWaveform [[buffer(0)]],
    device const float *maxWaveform [[buffer(1)]],
    constant WaveformFragmentUniforms &uniforms [[buffer(2)]]
) {
    half alpha = half(sampleWaveform(minWaveform, maxWaveform, uniforms, in.uv));
    half4 color = half4(uniforms.color);
    color.a *= alpha;
    return color;
}
