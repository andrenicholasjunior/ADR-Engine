#pragma header

// Mirror Fold / Shine.
// Reconstruction of the supplied 9-frame reference strip: a folded sheet
// sweeps in from the right, its dark back and bright crease widen into a band
// across the middle, the mirrored image shows at both edges, and the frame
// blows out to white before it releases. uProgress (0..1) runs the sequence,
// so the clip's own start and length control the timing.

uniform float uTime;
uniform float uIntensity;
uniform float uBass;
uniform float uProgress;

float hash21(vec2 p)
{
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

// Soft line at distance "at", half width w.
float bandEdge(float d, float at, float w)
{
    float x = (d - at) / w;
    return exp(-x * x);
}

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec2 res = openfl_TextureSize;
    float aspect = res.x / max(res.y, 1.0);

    float t = clamp(uProgress, 0.0, 1.0);
    float intensity = clamp(uIntensity, 0.0, 1.0);

    // Timeline: sweep in, hold the band, flash, release.
    float open = smoothstep(0.08, 0.80, t);
    float settle = 1.0 - smoothstep(0.90, 0.96, t);
    float flash = smoothstep(0.76, 0.86, t) * (1.0 - smoothstep(0.90, 0.96, t));
    flash = flash * flash * (3.0 - 2.0 * flash);
    // 0 is off, 0.6 and above is full strength.
    float strength = smoothstep(0.0, 0.60, intensity);

    vec2 p = (uv - 0.5) * vec2(aspect, 1.0);

    // The crease turns from a steep diagonal into a horizontal line while it
    // slides from the lower right toward the middle of the frame.
    float ang = mix(0.60, 0.02, open);
    vec2 n = vec2(-sin(ang), cos(ang));
    vec2 origin = vec2(mix(0.58, -0.02, open), mix(-0.38, -0.16, open));
    float d = dot(p - origin, n);

    float active = smoothstep(0.0, 0.10, open) * settle;
    float width = max(0.0001, 0.04 + 0.36 * open);

    // Original image.
    vec3 base = texture2D(bitmap, uv).rgb;
    vec3 col = base;

    // The folded flap: reflect across the crease and darken the middle of the
    // back while the mirrored image stays visible at the crease and free edge.
    vec2 q = p - n * (2.0 * clamp(d, 0.0, width));
    vec2 suv = q / vec2(aspect, 1.0) + 0.5;
    float inside = smoothstep(0.0, 0.006, suv.x) * (1.0 - smoothstep(0.994, 1.0, suv.x))
                 * smoothstep(0.0, 0.006, suv.y) * (1.0 - smoothstep(0.994, 1.0, suv.y));
    vec3 mirrored = texture2D(bitmap, clamp(suv, 0.001, 0.999)).rgb * inside;

    float core = smoothstep(0.0, 0.10, d) * (1.0 - smoothstep(max(width - 0.10, 0.0), width, d));
    vec3 flapCol = mix(mirrored, vec3(0.006), core * 0.90);

    float band = active * smoothstep(-0.006, 0.004, d) * (1.0 - smoothstep(width - 0.006, width + 0.004, d));
    col = mix(base, flapCol, band);

    // Bright crease and free edge, plus a faint sheen across the back.
    vec3 lightCol = vec3(1.0, 0.97, 0.90);
    float crease = bandEdge(d, 0.0, 0.006);
    float free = bandEdge(d, width, 0.007);
    col += lightCol * (crease * 0.85 + free * 0.65) * active;
    col += lightCol * bandEdge(d, 0.0, 0.055) * 0.16 * active;
    col += lightCol * bandEdge(d, width * 0.5, width * 0.55) * 0.04 * active;
    col += lightCol * (crease + free) * clamp(uBass, 0.0, 1.0) * 0.25 * active;

    // White blowout, hottest at the crease origin.
    float coreFlash = exp(-length(p - origin) * 1.6);
    vec3 flashCol = vec3(1.0, 0.995, 0.985) * (0.97 + 0.03 * coreFlash);
    col = mix(col, flashCol, flash);

    // Grain and vignette only while the effect is on screen.
    float grain = hash21(uv * res * 0.7 + vec2(uTime * 53.0, uTime * 29.0)) - 0.5;
    col += grain * (0.02 + 0.075 * flash) * clamp(active + flash, 0.0, 1.0);
    col *= 1.0 - dot(p, p) * 0.35 * active;

    col = mix(base, col, strength);

    gl_FragColor = vec4(clamp(col, 0.0, 1.0), texture2D(bitmap, uv).a);
}
