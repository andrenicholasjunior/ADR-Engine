#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    vec2 px = vec2(1.0 / openfl_TextureSize.x, 1.0 / openfl_TextureSize.y) * 2.0;
    vec3 rightCol = texture2D(bitmap, clamp(uv + vec2(px.x, 0.0), 0.001, 0.999)).rgb;
    vec3 downCol = texture2D(bitmap, clamp(uv + vec2(0.0, px.y), 0.001, 0.999)).rgb;
    float edge = length(base.rgb - rightCol) + length(base.rgb - downCol);
    vec3 glow = vec3(0.12, 0.88, 1.0) * edge * 3.0;
    gl_FragColor = vec4(mix(base.rgb, base.rgb * 0.35 + glow, intensity), base.a);
}
