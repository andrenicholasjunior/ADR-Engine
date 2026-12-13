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
    float radius = length(p);
    float angle = atan(p.y, p.x) + intensity * 5.0 * max(0.0, 0.7 - radius);
    vec2 sampleUV = 0.5 + radius * vec2(cos(angle), sin(angle));
    gl_FragColor = mix(base, texture2D(bitmap, clamp(sampleUV, 0.001, 0.999)), intensity);
}
