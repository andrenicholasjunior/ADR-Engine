ADR ENGINE VISUALS SHADERS
==========================

These fragment shaders are loaded by ShaderLoader from:
assets/shared/shaders/visuals/

The Universe Within (universe_within.frag)
-----------------------------------------
This is a Flixel/OpenFL GLSL ES 1.00 conversion of the Shadertoy effect
The Universe Within by Martijn Steinrucken (BigWings), 2018. The original
work is licensed under Creative Commons Attribution-NonCommercial-ShareAlike
3.0 Unported (CC BY-NC-SA 3.0):
https://creativecommons.org/licenses/by-nc-sa/3.0/

The original Shadertoy texelFetch(iChannel0, ivec2(...), 0) FFT read was
replaced with the uniform uBass because texelFetch is not available in the
GLSL ES 1.00 profile used by the OpenFL runtime shader compiler, and the
Flixel bitmap sampler is not a Shadertoy audio FFT texture. VisualsRuntime
currently supplies uBass = 0; connect an audio spectrum analyser to make
the glow react to bass. uTime and uIntensity are supplied by the editor.
