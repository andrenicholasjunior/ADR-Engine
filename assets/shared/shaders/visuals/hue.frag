#pragma header

uniform float uTime;
uniform float uIntensity;
uniform float uBass;

void main()
{
    vec2 uv = openfl_TextureCoordv;
    vec4 base = texture2D(bitmap, uv);
    float intensity = clamp(uIntensity + uBass * 0.000001 + sin(uTime) * 0.000001, 0.0, 1.0);
    float angle = intensity * uTime * 1.4;
    vec3 axis = normalize(vec3(1.0));
    float c = cos(angle);
    float s = sin(angle);
    vec3 color = base.rgb * c + cross(axis, base.rgb) * s + axis * dot(axis, base.rgb) * (1.0 - c);
    gl_FragColor = vec4(clamp(color, 0.0, 1.0), base.a);
}
