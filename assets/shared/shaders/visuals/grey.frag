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
    gl_FragColor = vec4(mix(base.rgb, vec3(luminance), intensity), base.a);
}
