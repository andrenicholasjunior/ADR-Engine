#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    float blocks = mix(240.0, 24.0, intensity);
    vec2 grid = vec2(blocks, blocks * (openfl_TextureSize.y / openfl_TextureSize.x));
    vec2 sampleUV = floor(uv * grid) / grid;
    gl_FragColor = mix(base, texture2D(bitmap, sampleUV), intensity);
}
