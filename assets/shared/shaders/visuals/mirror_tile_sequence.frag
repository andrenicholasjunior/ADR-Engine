#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;
uniform float uProgress;

vec2 mirrorTileUV(vec2 uv, float tileCount)
{
    vec2 gridUV = uv * tileCount;
    vec2 cell = floor(gridUV);
    vec2 localUV = fract(gridUV);
    if (mod(cell.x, 2.0) >= 1.0) localUV.x = 1.0 - localUV.x;
    if (mod(cell.y, 2.0) >= 1.0) localUV.y = 1.0 - localUV.y;
    return clamp(localUV, 0.001, 0.999);
}

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec2 centered = uv - 0.5;
    float progress = clamp(uProgress, 0.0, 1.0);
    float amount = clamp(uIntensity, 0.0, 1.0);
    vec4 base = texture2D(bitmap, uv);

    // Frame-matched timing for the supplied 150-frame / 60 FPS reference:
    // 0-69: normal lead-in; 70-105: mirrored kaleidoscope;
    // 106-113: radial RGB zoom burst; 114-149: settle back to the source.
    float mirrorIn = smoothstep(0.455, 0.505, progress);
    float mirrorOut = 1.0 - smoothstep(0.695, 0.725, progress);
    float mirrorPhase = mirrorIn * mirrorOut;

    // Pull back as the grid appears, then add 2x2 / 4-way mirrored tiling.
    float zoom = mix(1.0, 0.66, smoothstep(0.46, 0.62, progress) * amount);
    vec2 zoomUV = 0.5 + centered / zoom;
    vec2 tileUV = mirrorTileUV(zoomUV, 3.0 + amount);
    vec4 tiled = texture2D(bitmap, tileUV);
    vec4 color = mix(base, tiled, mirrorPhase * amount * 0.92);

    // The middle frames fold into the diamond-like four-way mirror.
    float radial = length(zoomUV - 0.5);
    float angle = atan(zoomUV.y - 0.5, zoomUV.x - 0.5);
    float sector = 1.5707963;
    angle = mod(angle + sin(progress * 18.0) * 0.075, sector);
    angle = abs(angle - sector * 0.5);
    vec2 kaleidUV = 0.5 + radial * vec2(cos(angle), sin(angle));
    vec4 kaleid = texture2D(bitmap, clamp(kaleidUV, 0.001, 0.999));
    float kaleidPhase = smoothstep(0.50, 0.575, progress) * (1.0 - smoothstep(0.68, 0.72, progress));
    color = mix(color, kaleid, kaleidPhase * amount * 0.88);

    // Frames 106-113: brief high-energy radial zoom streak and RGB split.
    float burst = smoothstep(0.700, 0.715, progress) * (1.0 - smoothstep(0.755, 0.775, progress));
    vec2 ray = centered * (0.22 + 0.16 * amount) * burst;
    vec4 radialBlur = vec4(0.0);
    for (int i = 0; i < 7; i++)
    {
        float sampleStep = float(i) / 6.0;
        radialBlur += texture2D(bitmap, clamp(uv - ray * sampleStep, 0.001, 0.999));
    }
    radialBlur /= 7.0;

    float chroma = burst * (0.018 + amount * 0.035);
    float red = texture2D(bitmap, clamp(uv + centered * chroma, 0.001, 0.999)).r;
    float green = texture2D(bitmap, uv).g;
    float blue = texture2D(bitmap, clamp(uv - centered * chroma, 0.001, 0.999)).b;
    vec3 burstColor = mix(radialBlur.rgb, vec3(red, green, blue), 0.58);
    burstColor = mix(burstColor, vec3(1.0), burst * 0.34 * amount);
    color.rgb = mix(color.rgb, burstColor, burst * amount);

    // Frames 114-139 settle back to the original gameplay framing.
    float recovery = smoothstep(0.755, 0.825, progress);
    color = mix(color, base, recovery);

    // Frames 140-149: a second, shorter zoom-in / tilt with RGB separation.
    float endingPunch = smoothstep(0.925, 0.955, progress);
    vec2 punchUV = centered;
    float punchAngle = endingPunch * amount * 0.045;
    float ca = cos(punchAngle);
    float sa = sin(punchAngle);
    punchUV = mat2(ca, -sa, sa, ca) * punchUV;
    punchUV = 0.5 + punchUV / (1.0 + endingPunch * amount * 0.28);
    float punchChroma = endingPunch * (0.008 + amount * 0.018);
    vec3 punchColor;
    punchColor.r = texture2D(bitmap, clamp(punchUV + centered * punchChroma, 0.001, 0.999)).r;
    punchColor.g = texture2D(bitmap, clamp(punchUV, 0.001, 0.999)).g;
    punchColor.b = texture2D(bitmap, clamp(punchUV - centered * punchChroma, 0.001, 0.999)).b;
    color.rgb = mix(color.rgb, punchColor, endingPunch * amount);

    gl_FragColor = vec4(clamp(color.rgb, 0.0, 1.0), base.a);
}
