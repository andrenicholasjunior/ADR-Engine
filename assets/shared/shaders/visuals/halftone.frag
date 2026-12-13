#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    float luminance = dot(base.rgb, vec3(0.299, 0.587, 0.114));
    vec2 grid = fract(uv * vec2(150.0, 85.0)) - 0.5;
    float dotSize = mix(0.48, 0.12, luminance);
    float dotMask = (1.0 - smoothstep(dotSize - 0.08, dotSize, length(grid)));
    vec3 dotted = base.rgb * mix(0.25, 1.25, dotMask);
    gl_FragColor = vec4(mix(base.rgb, dotted, intensity), base.a);
}
