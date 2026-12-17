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

Mirror Fold / Shine (mirror_fold.frag)
-------------------------------------
Reconstruction of the supplied 9-frame reference strip. A folded sheet sweeps
in from the right: its dark back fills a band, the bright crease and free edge
bracket that band, and the mirrored image shows at both edges. The crease
straightens into a band across the middle, then the frame blows out to white
and releases. uProgress (0..1) runs the sequence, so the clip's own start and
length set the timing. The effect returns the untouched image at 0 and 1.

Mirror Tile Zoom effects
------------------------
- mirror_zoom_in.frag animates the mirrored grid from its base framing toward
  a stronger center zoom.
- mirror_zoom_out.frag pulls the image outward while revealing more mirrored
  tiles.
- mirror_tile_sequence.frag is a frame-timed composite based on the user
  supplied 150-frame, 60 FPS reference clip (2.5 seconds): a normal lead-in,
  a mirrored/kaleidoscope section, a short radial RGB zoom burst, recovery, then
a final zoom-in / tilt with chromatic separation in frames 140-149.

These shaders use uProgress (0..1) for clip-local animation. VisualsRuntime
sets uProgress from the clip's own start and duration, so moving/resizing a
clip changes its timeline position without shifting the internal animation.

Lua Mirror event shader
-----------------------
- mirror_kaleidoscope.frag is the shared shader used by the three Lua-derived
  Visuals Editor effects: Mirror In, Mirror Out, and Screen Mirror. The FX2
  timeline runtime supplies its zoom and angle values and restores the relevant
  camera filters/black overlay at the end of the matching transition.

The other built-in .frag files in this directory are retained unchanged.
