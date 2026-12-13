#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    float strength = intensity * (0.002 + uBass * 0.015);
    vec2 offset = vec2(sin(uTime * 32.0), cos(uTime * 27.0)) * strength;
    vec2 centered = uv - 0.5;
    float zoom = 1.0 + intensity * 0.025 + uBass * intensity * 0.06;
    vec2 sampleUV = 0.5 + centered / zoom + offset;
    gl_FragColor = texture2D(bitmap, clamp(sampleUV, 0.001, 0.999));
}
