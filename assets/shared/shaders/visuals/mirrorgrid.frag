#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    vec2 p = uv * mix(2.0, 5.0, intensity);
    p = abs(mod(p, 2.0) - 1.0);
    vec4 color = texture2D(bitmap, p);
    gl_FragColor = mix(base, color, intensity);
}
