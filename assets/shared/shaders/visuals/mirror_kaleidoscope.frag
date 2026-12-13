#pragma header

uniform float zoom;
uniform float angle;

void main()
{
    float scaleFactor = max(zoom, 0.01);

    // Screen aspect ratio
    float aspect = openfl_TextureSize.x / openfl_TextureSize.y;

    // Center UV
    vec2 uv = openfl_TextureCoordv - 0.5;

    // Zoom
    uv *= scaleFactor;
    uv += 0.5;

    // =========================
    // MIRROR
    // =========================

    vec2 mirror = floor(mod(uv, 2.0));
    vec2 tiledUV = fract(uv);

    if (mirror.x > 0.5)
        tiledUV.x = 1.0 - tiledUV.x;

    if (mirror.y > 0.5)
        tiledUV.y = 1.0 - tiledUV.y;

    // =========================
    // ROTATION
    // =========================

    vec2 rot = tiledUV - 0.5;

    // Aspect correction
    rot.x *= aspect;

    // Avoid radians() for compatibility
    float rad = angle * 0.01745329252;

    float s = sin(rad);
    float c = cos(rad);

    vec2 rotated;

    rotated.x = rot.x * c - rot.y * s;
    rotated.y = rot.x * s + rot.y * c;

    // Undo aspect correction
    rotated.x /= aspect;

    rotated += 0.5;

    // Keep UV inside the texture
    rotated = clamp(rotated, 0.001, 0.999);

    gl_FragColor = flixel_texture2D(bitmap, rotated);
}
