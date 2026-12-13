#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    float scan = sin(uv.y * 900.0 + uTime * 4.0) * 0.5 + 0.5;
    float line = sin(uv.y * 45.0 - uTime * 2.0);
    float noise = fract(sin(dot(floor(uv * 420.0) + uTime, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
    vec2 sampleUV = uv + vec2(line * 0.004 + noise * 0.003, 0.0) * intensity;
    vec4 color = texture2D(bitmap, clamp(sampleUV, 0.001, 0.999));
    color.rgb += noise * 0.12 * intensity;
    color.rgb *= mix(1.0, 0.88 + scan * 0.12, intensity);
    gl_FragColor = mix(base, color, intensity);
}
