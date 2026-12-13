#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    vec2 direction = (uv - 0.5) * intensity * 0.055;
    vec4 sum = vec4(0.0);
    for (int i = 0; i < 8; i++) {
        float f = float(i) / 7.0;
        sum += texture2D(bitmap, clamp(uv - direction * f, 0.001, 0.999));
    }
    gl_FragColor = mix(base, sum / 8.0, intensity);
}
