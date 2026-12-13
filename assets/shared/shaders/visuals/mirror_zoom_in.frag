#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;
uniform float uProgress;

vec2 mirrorTileUV(vec2 uv, float tileCount)
{
    vec2 gridUV = uv * tileCount;
    vec2 cell = floor(gridUV);
    vec2 localUV = fract(gridUV);
    if (mod(cell.x, 2.0) >= 1.0) localUV.x = 1.0 - localUV.x;
    if (mod(cell.y, 2.0) >= 1.0) localUV.y = 1.0 - localUV.y;
    return clamp(localUV, 0.001, 0.999);
}

void main()
{
    vec2 uv = openfl_TextureCoordv;
    float amount = clamp(uIntensity, 0.0, 1.0);
    float progress = clamp(uProgress, 0.0, 1.0);
    float eased = progress * progress * (3.0 - 2.0 * progress);

    // Magnification increases through the clip: the image zooms toward center.
    float zoom = mix(1.0, 1.0 + 1.75 * amount, eased);
    vec2 zoomUV = 0.5 + (uv - 0.5) / zoom;
    float tiles = floor(mix(2.0, 5.0, amount) + 0.5);
    vec2 sampleUV = mirrorTileUV(zoomUV, tiles);

    vec4 base = texture2D(bitmap, uv);
    vec4 tiled = texture2D(bitmap, sampleUV);
    gl_FragColor = mix(base, tiled, amount);
}
