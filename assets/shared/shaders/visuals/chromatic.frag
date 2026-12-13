#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    vec2 offset = (uv - 0.5) * 0.045 * intensity * (1.0 + uBass);
    vec3 split = vec3(texture2D(bitmap, uv + offset).r, base.g, texture2D(bitmap, uv - offset).b);
    gl_FragColor = vec4(mix(base.rgb, split, intensity), base.a);
}
