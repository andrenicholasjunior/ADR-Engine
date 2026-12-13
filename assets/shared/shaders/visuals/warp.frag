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
    float radius2 = dot(p, p);
    vec2 sampleUV = 0.5 + p * (1.0 + intensity * 1.8 * radius2);
    gl_FragColor = mix(base, texture2D(bitmap, clamp(sampleUV, 0.001, 0.999)), intensity);
}
