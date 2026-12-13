#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    float scan = 0.72 + 0.28 * sin(uv.y * openfl_TextureSize.y * 1.1);
    vec2 p = uv * (1.0 - uv.yx);
    float vignette = pow(max(0.0, p.x * p.y * 16.0), 0.22);
    vec3 crtColor = base.rgb * mix(1.0, scan * vignette, intensity);
    gl_FragColor = vec4(crtColor, base.a);
}
