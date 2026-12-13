#ifdef GL_ES
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
#endif

varying float openfl_Alphav;
varying vec4 openfl_ColorMultiplierv;
varying vec4 openfl_ColorOffsetv;
varying vec2 openfl_TextureCoordv;

uniform bool openfl_HasColorTransform;
uniform vec2 openfl_TextureSize;
uniform sampler2D bitmap;
uniform bool hasTransform;
uniform bool hasColorTransform;

vec4 flixel_texture2D(sampler2D sourceBitmap, vec2 coord)
{
    vec4 color = texture2D(sourceBitmap, coord);
    if (!hasTransform) return color;
    if (color.a == 0.0) return vec4(0.0);
    if (!hasColorTransform) return color * openfl_Alphav;

    color = vec4(color.rgb / color.a, color.a);
    mat4 colorMultiplier = mat4(0.0);
    colorMultiplier[0][0] = openfl_ColorMultiplierv.x;
    colorMultiplier[1][1] = openfl_ColorMultiplierv.y;
    colorMultiplier[2][2] = openfl_ColorMultiplierv.z;
    colorMultiplier[3][3] = openfl_ColorMultiplierv.w;
    color = clamp(openfl_ColorOffsetv + (color * colorMultiplier), 0.0, 1.0);
    if (color.a > 0.0)
        return vec4(color.rgb * color.a * openfl_Alphav, color.a * openfl_Alphav);
    return vec4(0.0);
}

#define iResolution vec3(openfl_TextureSize, 0.0)
#define iChannel0 bitmap
#define texture flixel_texture2D
#define iTime uTime

uniform float uTime;
uniform float uIntensity;
// Feed this from the engine audio analyser when one is connected.
// It replaces Shadertoy's texelFetch(iChannel0, ...), which is unavailable in
// the GLSL ES 1.00 profile used by OpenFL/Flixel runtime shaders.
uniform float uBass;
uniform vec4 iMouse;

// The Universe Within — Martijn Steinrucken (BigWings), 2018.
// Original Shadertoy concept: https://www.shadertoy.com/ (The Universe Within)
// Original work distributed under CC BY-NC-SA 3.0 Unported:
// https://creativecommons.org/licenses/by-nc-sa/3.0/
// This converted engine port retains attribution and the original license.

#define S(a, b, t) smoothstep(a, b, t)
#define NUM_LAYERS 4.0

float N21(vec2 p)
{
    vec3 a = fract(vec3(p.xyx) * vec3(213.897, 653.453, 253.098));
    a += dot(a, a.yzx + 79.76);
    return fract((a.x + a.y) * a.z);
}

vec2 GetPos(vec2 id, vec2 offs, float t)
{
    float n = N21(id + offs);
    float n1 = fract(n * 10.0);
    float n2 = fract(n * 100.0);
    float a = t + n;
    return offs + vec2(sin(a * n1), cos(a * n2)) * 0.4;
}

float df_line(vec2 a, vec2 b, vec2 p)
{
    vec2 pa = p - a;
    vec2 ba = b - a;
    float denom = max(dot(ba, ba), 0.00001);
    float h = clamp(dot(pa, ba) / denom, 0.0, 1.0);
    return length(pa - ba * h);
}

float line(vec2 a, vec2 b, vec2 uv)
{
    float r1 = 0.04;
    float r2 = 0.01;
    float d = df_line(a, b, uv);
    float d2 = length(a - b);
    float fade = S(1.5, 0.5, d2);
    fade += S(0.05, 0.02, abs(d2 - 0.75));
    return S(r1, r2, d) * fade;
}

float NetLayer(vec2 st, float n, float t)
{
    vec2 id = floor(st) + n;
    st = fract(st) - 0.5;

    vec2 p[9];
    int i = 0;
    for (float y = -1.0; y <= 1.0; y++)
    {
        for (float x = -1.0; x <= 1.0; x++)
        {
            p[i] = GetPos(id, vec2(x, y), t);
            i++;
        }
    }

    float m = 0.0;
    float sparkle = 0.0;
    for (int j = 0; j < 9; j++)
    {
        m += line(p[4], p[j], st);
        float d = length(st - p[j]);
        float s = 0.005 / max(d * d, 0.00001);
        s *= S(1.0, 0.7, d);
        float pulse = sin((fract(p[j].x) + fract(p[j].y) + t) * 5.0) * 0.4 + 0.6;
        pulse = pow(max(pulse, 0.0), 20.0);
        s *= pulse;
        sparkle += s;
    }

    m += line(p[1], p[3], st);
    m += line(p[1], p[5], st);
    m += line(p[7], p[5], st);
    m += line(p[7], p[3], st);

    float sPhase = (sin(t + n) + sin(t * 0.1)) * 0.25 + 0.5;
    sPhase += pow(sin(t * 0.1) * 0.5 + 0.5, 50.0) * 5.0;
    m += sparkle * sPhase;
    return m;
}

void mainImage(out vec4 fragColor, in vec2 fragCoord)
{
    vec2 uv = (fragCoord - iResolution.xy * 0.5) / iResolution.y;
    vec2 M = iMouse.xy / iResolution.xy - 0.5;
    float t = iTime * 0.1;
    float s = sin(t);
    float c = cos(t);
    mat2 rot = mat2(c, -s, s, c);
    vec2 st = uv * rot;
    M *= rot * 2.0;

    float m = 0.0;
    for (float layer = 0.0; layer < 1.0; layer += 1.0 / NUM_LAYERS)
    {
        float z = fract(t + layer);
        float size = mix(15.0, 1.0, z);
        float fade = S(0.0, 0.6, z) * S(1.0, 0.8, z);
        m += fade * NetLayer(st * size - M * z, layer, iTime);
    }

    // Shadertoy's FFT channel is not part of Flixel's regular bitmap input.
    // Use the engine-provided scalar uniform instead; it safely defaults to 0.
    float fft = clamp(uBass, 0.0, 1.0);
    float glow = -uv.y * fft * 2.0;

    vec3 baseCol = vec3(s, cos(t * 0.4), -sin(t * 0.24)) * 0.4 + 0.6;
    vec3 col = baseCol * m;
    col += baseCol * glow;
    col *= 1.0 - dot(uv, uv);
    t = mod(iTime, 230.0);
    col *= S(0.0, 20.0, t) * S(224.0, 200.0, t);
    col *= clamp(uIntensity, 0.0, 1.0);

    fragColor = vec4(col, texture(iChannel0, fragCoord / iResolution.xy).a);
}

void main()
{
    gl_FragColor = vec4(0.0);
    mainImage(gl_FragColor, openfl_TextureCoordv * openfl_TextureSize);
}
