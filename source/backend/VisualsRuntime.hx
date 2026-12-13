package backend;

import openfl.filters.BitmapFilter;
import openfl.filters.ShaderFilter;
import shaders.ErrorHandledShader.ErrorHandledRuntimeShader;
import states.PlayState;

/** Applies saved Visuals Editor effect clips while their PlayState is running. */
class VisualsRuntime
{
    static var owner:PlayState;
    static var clips:Array<Dynamic> = [];
    static var baseGameFilters:Array<BitmapFilter> = [];
    static var baseHudFilters:Array<BitmapFilter> = [];
    static var clipShaders:Map<Int, ErrorHandledRuntimeShader> = new Map();
    static var clipFilters:Map<Int, ShaderFilter> = new Map();
    static var lastFingerprint:String = '';

    public static function install(state:PlayState, effectClips:Array<Dynamic>, gameFilters:Array<BitmapFilter>, hudFilters:Array<BitmapFilter>):Void
    {
        owner = state;
        clips = effectClips != null ? effectClips.copy() : [];
        baseGameFilters = gameFilters != null ? gameFilters.copy() : [];
        baseHudFilters = hudFilters != null ? hudFilters.copy() : [];
        clipShaders = new Map();
        clipFilters = new Map();
        lastFingerprint = '';
        update(state, Conductor.songPosition / 1000);
    }

    public static function update(state:PlayState, songTime:Float):Void
    {
        if (state == null || owner != state) return;
        if (!ClientPrefs.data.shaders)
        {
            if (lastFingerprint != 'shaders-disabled')
            {
                if (state.camGame != null) state.camGame.setFilters(baseGameFilters.copy());
                if (state.camHUD != null) state.camHUD.setFilters(baseHudFilters.copy());
                lastFingerprint = 'shaders-disabled';
            }
            return;
        }

        var gameStack:Array<BitmapFilter> = baseGameFilters.copy();
        var hudStack:Array<BitmapFilter> = baseHudFilters.copy();
        var activeIds:Array<String> = [];

        for (i in 0...clips.length)
        {
            var clip:Dynamic = clips[i];
            if (clip == null) continue;
            var enabled:Dynamic = Reflect.field(clip, 'enabled');
            if (enabled == false) continue;
            var start:Float = numberOr(Reflect.field(clip, 'start'), 0);
            var duration:Float = numberOr(Reflect.field(clip, 'duration'), 0);
            if (songTime < start || songTime >= start + duration) continue;

            var shaderName:String = Std.string(Reflect.field(clip, 'shader'));
            if (shaderName == null || shaderName.length == 0 || shaderName == 'null') continue;

            var shader = clipShaders.get(i);
            if (shader == null)
            {
                var shaderData = ShaderLoader.load('visuals/' + shaderName);
                if (shaderData == null || shaderData.length == 0 || shaderData[0] == null)
                {
                    trace('[VisualsRuntime] Missing shader: $shaderName.frag');
                    continue;
                }
                shader = new ErrorHandledRuntimeShader('visuals/$shaderName', shaderData[0], shaderData.length > 1 ? shaderData[1] : null);
                clipShaders.set(i, shader);
                clipFilters.set(i, new ShaderFilter(shader));
            }

            shader.setFloat('uTime', songTime);
            shader.setFloat('uIntensity', numberOr(Reflect.field(clip, 'intensity'), 1));
            shader.setFloat('uBass', 0);
            var filter = clipFilters.get(i);
            var target:String = Std.string(Reflect.field(clip, 'target'));
            switch (target)
            {
                case 'HUD Camera':
                    hudStack.push(filter);
                case 'Both Cameras':
                    gameStack.push(filter);
                    hudStack.push(filter);
                default:
                    gameStack.push(filter);
            }
            activeIds.push(Std.string(i) + ':' + shaderName + ':' + target);
        }

        var fingerprint:String = activeIds.join('|');
        if (fingerprint != lastFingerprint)
        {
            if (state.camGame != null) state.camGame.setFilters(gameStack);
            if (state.camHUD != null) state.camHUD.setFilters(hudStack);
            lastFingerprint = fingerprint;
        }
        else
        {
            // Uniforms are updated above every frame without rebuilding camera filters.
        }
    }

    public static function clear(state:PlayState):Void
    {
        if (state == null || owner != state) return;
        if (state.camGame != null) state.camGame.setFilters(baseGameFilters.copy());
        if (state.camHUD != null) state.camHUD.setFilters(baseHudFilters.copy());
        owner = null;
        clips = [];
        clipShaders = new Map();
        clipFilters = new Map();
        lastFingerprint = '';
    }

    static function numberOr(value:Dynamic, fallback:Float):Float
    {
        if (value == null) return fallback;
        var parsed = Std.parseFloat(Std.string(value));
        return Math.isNaN(parsed) ? fallback : parsed;
    }
}
