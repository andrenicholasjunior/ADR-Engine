#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    float row = floor(uv.y * 48.0 + floor(uTime * 22.0));
    float noise = fract(sin(row * 127.1 + floor(uTime * 13.0) * 311.7) * 43758.5453);
    vec2 sampleUV = uv;
    if (noise < 0.22 * intensity + uBass * 0.16) sampleUV.x += (noise - 0.5) * 0.18 * intensity;
    vec4 torn = texture2D(bitmap, clamp(sampleUV, 0.001, 0.999));
    vec3 rgb = vec3(texture2D(bitmap, clamp(sampleUV + vec2(0.004 * intensity, 0.0), 0.001, 0.999)).r, torn.g, texture2D(bitmap, clamp(sampleUV - vec2(0.004 * intensity, 0.0), 0.001, 0.999)).b);
    gl_FragColor = vec4(mix(base.rgb, rgb, intensity), base.a);
}
