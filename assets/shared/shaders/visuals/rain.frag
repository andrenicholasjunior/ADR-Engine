#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    float t = uTime * 0.75;
    vec2 cell = uv * vec2(18.0, 11.0);
    vec2 id = floor(cell);
    vec2 local = fract(cell) - 0.5;
    float seed = fract(sin(dot(id, vec2(127.1, 311.7))) * 43758.5453);
    float fall = fract(t * (0.35 + seed * 0.5) + seed);
    vec2 drop = vec2((seed - 0.5) * 0.55, fall - 0.5);
    float mask = (1.0 - smoothstep(0.0, 0.10, length(local - drop)));
    vec2 warped = uv + (local - drop) * mask * 0.018 * intensity;
    vec4 color = texture2D(bitmap, clamp(warped, 0.001, 0.999));
    gl_FragColor = vec4(mix(base.rgb, color.rgb + vec3(0.12, 0.18, 0.24) * mask, intensity), base.a);
}
