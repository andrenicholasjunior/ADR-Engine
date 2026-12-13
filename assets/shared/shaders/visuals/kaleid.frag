#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    vec2 p = uv - 0.5;
    float r = length(p);
    float a = atan(p.y, p.x);
    float segments = mix(4.0, 12.0, intensity);
    float sector = 6.2831853 / segments;
    a = mod(a, sector);
    a = abs(a - sector * 0.5);
    vec2 sampleUV = 0.5 + r * vec2(cos(a), sin(a));
    gl_FragColor = mix(base, texture2D(bitmap, clamp(sampleUV, 0.001, 0.999)), intensity);
}
