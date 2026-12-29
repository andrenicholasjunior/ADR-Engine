package backend;

import flixel.FlxG;
import flixel.FlxSprite;
import flixel.util.FlxColor;
import openfl.filters.BitmapFilter;
import openfl.filters.ShaderFilter;
import openfl.utils.AssetType;
import openfl.utils.Assets as OpenFlAssets;
#if sys
import sys.FileSystem;
import sys.io.File;
#end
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
    static var clipShaderAssets:Map<Int, String> = new Map();
    static var clipFilters:Map<Int, ShaderFilter> = new Map();
    // OpenFL expects a separate filter wrapper per camera. Reusing one wrapper
    // between camGame and camHUD can leave one render pass without the shader.
    static var clipHudFilters:Map<Int, ShaderFilter> = new Map();
    // Screen Mirror uses separate ShaderFilter objects for Game and HUD just
    // like the supplied Lua event's two camera setFilters calls.
    static var screenMirrorGameFilters:Map<Int, ShaderFilter> = new Map();
    static var screenMirrorHudFilters:Map<Int, ShaderFilter> = new Map();
    static var lastFingerprint:String = '';

    // Mirror In / Mirror Out use the original Lua event's full-screen black
    // overlay on camOther. It intentionally covers the HUD as well as the game.
    static var mirrorBlackOverlay:FlxSprite;
    static var mirrorOverlayOwner:PlayState;

    // Blackout Silhouette character/backdrop effect.
    static var blackoutBackdrop:FlxSprite;
    static var blackoutOwner:PlayState;
    static var blackoutActive:Bool = false;

    // Additive camera zoom offset applied by the timeline on the previous frame.
    static var lastCameraZoomOffset:Float = 0;

    // Captured camera values are used as fallbacks when an AVP omits a field.
    // They are intentionally not written back during PlayState destruction:
    // HaxeFlixel may already have destroyed the camera internals by then.
    static var projectCameraOwner:PlayState;
    static var projectOriginalGameZoom:Float = 1;
    static var projectOriginalHudZoom:Float = 1;
    static var projectOriginalGameAngle:Float = 0;
    static var projectOriginalHudVisible:Bool = true;
    static var projectOriginalFollowX:Float = 0;
    static var projectOriginalFollowY:Float = 0;

    public static function install(state:PlayState, effectClips:Array<Dynamic>, gameFilters:Array<BitmapFilter>, hudFilters:Array<BitmapFilter>):Void
    {
        if (owner != null && owner != state)
        {
            // The previous PlayState is being replaced. Do not touch its
            // cameras or display objects here; FlxGame owns their teardown.
            if (blackoutOwner == owner)
            {
                blackoutBackdrop = null;
                blackoutOwner = null;
                blackoutActive = false;
            }
            if (mirrorOverlayOwner == owner)
            {
                mirrorBlackOverlay = null;
                mirrorOverlayOwner = null;
            }
            if (projectCameraOwner == owner) projectCameraOwner = null;
        }

        lastCameraZoomOffset = 0;
        owner = state;
        clips = effectClips != null ? effectClips.copy() : [];
        baseGameFilters = gameFilters != null ? gameFilters.copy() : [];
        baseHudFilters = hudFilters != null ? hudFilters.copy() : [];
        clipShaders = new Map();
        clipShaderAssets = new Map();
        clipFilters = new Map();
        clipHudFilters = new Map();
        screenMirrorGameFilters = new Map();
        screenMirrorHudFilters = new Map();
        lastFingerprint = '';
        update(state, Conductor.songPosition / 1000);
    }

    /**
     * Automatically load the AVP saved for a song. Mod data takes priority
     * over bundled assets. Both the usual data/<song>-visuals.avp layout and
     * per-song data/<song>/<song>-visuals.avp folders are supported.
     */
    public static function loadForSong(state:PlayState, songTitle:String, chartFolder:String = null):Bool
    {
        if (state == null) return false;

        var songKeys:Array<String> = [];
        addSongKey(songKeys, songTitle);
        addSongKey(songKeys, chartFolder);
        if (songKeys.length == 0) return false;

        var projectPath:String = findProjectPath(songKeys);
        if (projectPath == null)
        {
            trace('[VisualsRuntime] No AVP found for ' + songKeys.join(' / ') + '. Checked mod data/ and assets/data/.');
            return false;
        }

        var raw:String = readProjectText(projectPath);
        if (raw == null || raw.length == 0)
        {
            trace('[VisualsRuntime] Could not read AVP: ' + projectPath);
            return false;
        }

        try
        {
            var project:Dynamic = haxe.Json.parse(raw);
            if (project == null || Reflect.field(project, 'format') != 'ADRVisualsProject')
                throw 'Unsupported AVP project format';

            // Newer AVPs can contain both timeline `clips` and event-style
            // records in `events`. Read both and normalize them into runtime
            // clips, while de-duplicating records exported in both arrays.
            var projectClips:Array<Dynamic> = readProjectClips(project);

            // shaderPreview is the editor's persistent selected shader/target.
            // Restore it even when timeline clips or event records also exist.
            // Previously the preview was imported only for empty timelines, so
            // adding any unrelated event silently dropped the saved camera target.
            var preview:Dynamic = Reflect.field(project, 'shaderPreview');
            var previewEnabled:Dynamic = preview != null ? Reflect.field(preview, 'enabled') : null;
            var previewShader:String = preview != null ? normalizeShaderField(safeString(Reflect.field(preview, 'shader'))) : '';
            var previewTarget:String = preview != null
                ? normalizeCameraTarget(safeStringOr(Reflect.field(preview, 'target'), 'Game Camera'))
                : 'Game Camera';
            if (preview != null && isEnabledValue(previewEnabled) && previewShader.length > 0 && previewShader != 'null'
                && !isLuaMirrorEffect(previewShader) && previewShader != 'blackout_silhouette')
            {
                // Avoid duplicating an already-persistent clip with the same
                // shader and target. Other scheduled clips must not suppress it.
                var hasPersistentPreview:Bool = false;
                for (existing in projectClips)
                {
                    if (existing == null) continue;
                    var existingShader:String = normalizeShaderField(safeString(Reflect.field(existing, 'shader')));
                    var existingTarget:String = normalizeCameraTarget(safeString(Reflect.field(existing, 'target')));
                    var existingStart:Float = numberOr(Reflect.field(existing, 'start'), 0);
                    var existingDuration:Float = numberOr(Reflect.field(existing, 'duration'), 0);
                    if (existingShader == previewShader && existingTarget == previewTarget
                        && existingStart <= 0 && existingDuration >= 2147483
                        && Reflect.field(existing, 'enabled') != false)
                    {
                        hasPersistentPreview = true;
                        break;
                    }
                }
                if (!hasPersistentPreview)
                {
                    var previewClip:Dynamic = {
                        shader: previewShader,
                        target: previewTarget,
                        start: 0,
                        duration: 2147483,
                        intensity: numberOr(Reflect.field(preview, 'intensity'), 1),
                        track: 'FX 1',
                        enabled: true,
                        cameraZoomMode: 'Off',
                        cameraZoomAmount: 0.15
                    };
                    normalizeClipDefaults(previewClip, previewShader);
                    projectClips.push(previewClip);
                }
            }
            install(state, projectClips, readCameraFilters(state.camGame), readCameraFilters(state.camHUD));

            var cameraData:Dynamic = Reflect.field(project, 'camera');
            if (cameraData != null)
            {
                applyProjectCamera(state, cameraData);
                update(state, Conductor.songPosition / 1000);
            }

            trace('[VisualsRuntime] Loaded ' + projectClips.length + ' AVP clips/events from ' + projectPath);
            return true;
        }
        catch (e:Dynamic)
        {
            trace('[VisualsRuntime] AVP load failed (' + projectPath + '): ' + Std.string(e));
            return false;
        }
    }

    /**
     * Read both timeline clips and event records from an AVP project.
     * Event records may be native ADR objects (with `shader`) or FNF-style
     * records (name/event + strumTime/time + value1/value2).
     */
    public static function readProjectClips(project:Dynamic):Array<Dynamic>
    {
        var result:Array<Dynamic> = [];
        if (project == null) return result;

        appendClipArray(result, Reflect.field(project, 'clips'));
        appendClipArray(result, Reflect.field(project, 'effects'));
        appendEventArray(result, Reflect.field(project, 'events'));
        return result;
    }

    static function appendClipArray(result:Array<Dynamic>, source:Dynamic):Void
    {
        if (source == null || !Std.isOfType(source, Array)) return;
        var items:Array<Dynamic> = cast source;
        for (item in items)
        {
            var clip:Dynamic = normalizeImportedClip(item);
            if (clip != null) appendUniqueClip(result, clip);
        }
    }

    static function appendEventArray(result:Array<Dynamic>, source:Dynamic):Void
    {
        if (source == null || !Std.isOfType(source, Array)) return;
        var items:Array<Dynamic> = cast source;
        var pendingBlackouts:Array<Dynamic> = [];
        for (item in items)
        {
            if (item == null) continue;

            // Psych Engine v1 event groups are compact arrays:
            // [timeMs, [[eventName, value1, value2], ...]].
            if (Std.isOfType(item, Array))
            {
                var group:Array<Dynamic> = cast item;
                if (group.length >= 2 && Std.isOfType(group[1], Array))
                {
                    var timeMs:Float = parseNumber(Std.string(group[0]));
                    var eventTime:Float = !Math.isNaN(timeMs) ? timeMs / 1000 : 0;
                    var entries:Array<Dynamic> = cast group[1];
                    for (entry in entries)
                    {
                        if (entry == null || !Std.isOfType(entry, Array)) continue;
                        var values:Array<Dynamic> = cast entry;
                        if (values.length == 0) continue;
                        var record:Dynamic = {
                            event: Std.string(values[0]),
                            value1: values.length > 1 && values[1] != null ? Std.string(values[1]) : '',
                            value2: values.length > 2 && values[2] != null ? Std.string(values[2]) : '',
                            strumTime: !Math.isNaN(timeMs) ? timeMs : eventTime * 1000
                        };
                        appendSingleImportedEvent(result, pendingBlackouts, record, eventTime);
                    }
                }
                continue;
            }

            // Psych Engine v2 event groups use {t: milliseconds, e: [...]}.
            var nested:Dynamic = Reflect.field(item, 'e');
            if (nested == null) nested = Reflect.field(item, 'events');
            if (nested != null && Std.isOfType(nested, Array))
            {
                var inheritedTime:Float = eventTimeSeconds(item, 0);
                var nestedItems:Array<Dynamic> = cast nested;
                for (nestedEvent in nestedItems)
                {
                    var eventRecord:Dynamic = nestedEvent;
                    if (nestedEvent != null && Std.isOfType(nestedEvent, Array))
                    {
                        var values:Array<Dynamic> = cast nestedEvent;
                        if (values.length > 0)
                            eventRecord = {
                                event: Std.string(values[0]),
                                value1: values.length > 1 && values[1] != null ? Std.string(values[1]) : '',
                                value2: values.length > 2 && values[2] != null ? Std.string(values[2]) : '',
                                start: inheritedTime
                            };
                    }
                    appendSingleImportedEvent(result, pendingBlackouts, eventRecord, inheritedTime);
                }
            }
            else
            {
                appendSingleImportedEvent(result, pendingBlackouts, item, Math.NaN);
            }
        }

        // If an AVP contains an "on" without a matching "off", keep the
        // silhouette active for the rest of the song, matching the Lua event.
        for (pending in pendingBlackouts)
        {
            Reflect.setField(pending, 'holdUntil', 2147483.0);
            Reflect.setField(pending, 'fadeOutDuration', 0.0);
            Reflect.setField(pending, 'duration', 2147483.0);
            appendUniqueClip(result, pending);
        }
    }

    static function appendSingleImportedEvent(result:Array<Dynamic>, pendingBlackouts:Array<Dynamic>, event:Dynamic, inheritedTime:Float):Void
    {
        if (event == null) return;
        var nativeShader:String = normalizeShaderField(safeString(Reflect.field(event, 'shader')));
        var eventName:String = firstStringField(event, ['event', 'eventName', 'name', 'n', 'type', 'effect', 'effectName', 'id']);

        // BlackoutSilhouette is a stateful on/off event, not a short shader
        // pulse. Pair the on/off records so the character tint remains active
        // until the matching off event, with separate fade durations.
        if (nativeShader.length == 0 && normalizeEventToken(eventName) == 'blackoutsilhouette')
        {
            var value1:String = firstStringField(event, ['value1', 'v1']);
            var value2:String = firstStringField(event, ['value2', 'v2']);
            var values:Dynamic = Reflect.field(event, 'values');
            if (values == null) values = Reflect.field(event, 'v');
            if (values != null && Std.isOfType(values, Array))
            {
                var valueArray:Array<Dynamic> = cast values;
                if (valueArray.length > 0)
                {
                    if (value1.length == 0) value1 = firstStringField(valueArray[0], ['value1', 'v1']);
                    if (value2.length == 0) value2 = firstStringField(valueArray[0], ['value2', 'v2']);
                }
            }
            var eventTime:Float = eventTimeSeconds(event, inheritedTime);
            if (Math.isNaN(eventTime)) eventTime = 0;
            var fade:Float = parseNumber(value2);
            if (Math.isNaN(fade) || fade < 0) fade = 0;

            if (value1.toLowerCase() == 'on' || value1 == '1')
            {
                pendingBlackouts.push({
                    shader: 'blackout_silhouette',
                    target: 'Game Camera',
                    start: eventTime,
                    duration: 2147483.0,
                    holdUntil: 2147483.0,
                    fadeInDuration: fade,
                    fadeOutDuration: 0.0,
                    intensity: 1.0,
                    track: 'FX 1',
                    enabled: true,
                    cameraZoomMode: 'Off',
                    cameraZoomAmount: 0.15
                });
            }
            else if (value1.toLowerCase() == 'off' || value1 == '0')
            {
                if (pendingBlackouts.length > 0)
                {
                    var pending:Dynamic = pendingBlackouts.pop();
                    var start:Float = numberOr(Reflect.field(pending, 'start'), eventTime);
                    Reflect.setField(pending, 'holdUntil', Math.max(start, eventTime));
                    Reflect.setField(pending, 'fadeOutDuration', fade);
                    Reflect.setField(pending, 'duration', Math.max(0.001, eventTime - start + fade));
                    appendUniqueClip(result, pending);
                }
            }
            return;
        }

        var clip:Dynamic = eventToClip(event, inheritedTime);
        if (clip != null) appendUniqueClip(result, clip);
    }

    static function normalizeEventToken(value:String):String
    {
        return value == null ? '' : new EReg('[^a-z0-9]', 'g').replace(value.toLowerCase(), '');
    }

    static function normalizeImportedClip(source:Dynamic):Dynamic
    {
        if (source == null) return null;
        var shader:String = normalizeShaderField(safeString(Reflect.field(source, 'shader')));
        if (shader.length == 0 || Reflect.field(source, 'start') == null || Reflect.field(source, 'duration') == null)
            return eventToClip(source, Math.NaN);

        var clip:Dynamic = Reflect.copy(source);
        Reflect.setField(clip, 'shader', shader);
        normalizeClipDefaults(clip, shader);
        return clip;
    }

    static function eventToClip(event:Dynamic, inheritedTime:Float):Dynamic
    {
        if (event == null) return null;

        var shader:String = normalizeShaderField(safeString(Reflect.field(event, 'shader')));
        var eventName:String = '';
        if (shader.length == 0)
        {
            eventName = firstStringField(event, ['event', 'eventName', 'name', 'n', 'type', 'effect', 'effectName', 'id']);
            shader = shaderFromEventName(eventName);
        }
        if (shader.length == 0) return null;

        var values:Dynamic = Reflect.field(event, 'values');
        if (values == null) values = Reflect.field(event, 'v');
        var valueRecord:Dynamic = null;
        if (values != null && Std.isOfType(values, Array))
        {
            var valueArray:Array<Dynamic> = cast values;
            if (valueArray.length > 0) valueRecord = valueArray[0];
        }
        var value1:String = firstNonEmptyString([
            fieldString(event, 'value1'), fieldString(event, 'v1'), fieldString(valueRecord, 'value1'), fieldString(valueRecord, 'v1')
        ]);
        var value2:String = firstNonEmptyString([
            fieldString(event, 'value2'), fieldString(event, 'v2'), fieldString(valueRecord, 'value2'), fieldString(valueRecord, 'v2')
        ]);

        var start:Float = eventTimeSeconds(event, inheritedTime);
        var duration:Float = firstNumericField(event, ['duration', 'durationSeconds', 'length']);
        if (Math.isNaN(duration))
        {
            var durationMs:Float = firstNumericField(event, ['durationMs', 'lengthMs']);
            if (!Math.isNaN(durationMs)) duration = durationMs / 1000;
        }
        var value2Number:Float = parseNumber(value2);

        var hasNativeShaderField:Bool = normalizeShaderField(safeString(Reflect.field(event, 'shader'))).length > 0;
        switch (shader)
        {
            case 'mirror_kaleidoscope', 'reverse_mirror_kaleidoscope':
                // FNF custom events only trigger for Value 1 = "on". Native
                // AVP clip records already represent an authored timeline item.
                if (!hasNativeShaderField && value1.toLowerCase() != 'on' && value1 != '1') return null;
                if (Math.isNaN(duration) || duration <= 0)
                    duration = !Math.isNaN(value2Number) && value2Number > 0 ? value2Number : 2.0;
            case 'screen_mirror_kaleidoscope':
                // Screen Mirror's Value 1 is target zoom; Value 2 is the
                // duration of EACH tween leg. AVP stores the complete in+out
                // pulse as one clip, hence its total duration is doubled.
                var eventTargetZoom:Float = parseNumber(value1);
                if (Math.isNaN(eventTargetZoom)) eventTargetZoom = firstNumericField(event, ['mirrorTargetZoom', 'targetZoom', 'zoom']);
                if (Math.isNaN(eventTargetZoom)) eventTargetZoom = 1.0;
                if (eventTargetZoom <= 1.0) return null;
                if (Math.isNaN(duration) || duration <= 0)
                {
                    var legDuration:Float = !Math.isNaN(value2Number) && value2Number > 0 ? value2Number : 1.0;
                    duration = legDuration * 2.0;
                }
            default:
                if (Math.isNaN(duration) || duration <= 0) duration = 4.0;
        }

        if (Math.isNaN(start)) start = 0;
        var target:String = firstStringField(event, ['target', 'camera', 'cameraTarget']);
        if (target.length == 0)
            target = shader == 'screen_mirror_kaleidoscope' ? 'Both Cameras' : 'Game Camera';
        target = normalizeCameraTarget(target);
        var track:String = firstStringField(event, ['track', 'lane']);
        if (track.length == 0) track = isLuaMirrorEffect(shader) ? 'FX 2' : 'FX 1';

        var intensity:Float = firstNumericField(event, ['intensity', 'strength']);
        if (Math.isNaN(intensity)) intensity = 1;
        var enabledValue:Dynamic = Reflect.field(event, 'enabled');
        var enabled:Bool = isEnabledValue(enabledValue);
        var clipTargetZoom:Float = parseNumber(value1);
        if (Math.isNaN(clipTargetZoom)) clipTargetZoom = firstNumericField(event, ['mirrorTargetZoom', 'targetZoom', 'zoom']);
        if (shader == 'screen_mirror_kaleidoscope' && Math.isNaN(clipTargetZoom)) clipTargetZoom = 2;

        var clip:Dynamic = {
            shader: shader,
            target: target,
            start: start,
            duration: duration,
            intensity: intensity,
            mirrorTargetZoom: shader == 'screen_mirror_kaleidoscope' ? clipTargetZoom : 2.0,
            track: track,
            enabled: enabled,
            cameraZoomMode: safeStringOr(Reflect.field(event, 'cameraZoomMode'), 'Off'),
            cameraZoomAmount: numberOr(Reflect.field(event, 'cameraZoomAmount'), 0.15)
        };
        // Stateful events such as BlackoutSilhouette carry extra timing fields
        // which are required to reproduce their on/hold/off transitions.
        for (field in ['holdUntil', 'fadeInDuration', 'fadeOutDuration'])
        {
            var value:Dynamic = Reflect.field(event, field);
            if (value != null) Reflect.setField(clip, field, value);
        }
        normalizeClipDefaults(clip, shader);
        return clip;
    }

    static function normalizeClipDefaults(clip:Dynamic, shader:String):Void
    {
        if (clip == null) return;
        Reflect.setField(clip, 'enabled', isEnabledValue(Reflect.field(clip, 'enabled')));
        if (Reflect.field(clip, 'start') == null) Reflect.setField(clip, 'start', 0.0);
        var duration:Float = numberOr(Reflect.field(clip, 'duration'), 0);
        if (duration <= 0)
            Reflect.setField(clip, 'duration', shader == 'screen_mirror_kaleidoscope' ? 2.0 : 2.0);
        if (Reflect.field(clip, 'intensity') == null) Reflect.setField(clip, 'intensity', 1.0);
        if (Reflect.field(clip, 'target') == null || safeString(Reflect.field(clip, 'target')).length == 0)
            Reflect.setField(clip, 'target', shader == 'screen_mirror_kaleidoscope' ? 'Both Cameras' : 'Game Camera');
        else
            Reflect.setField(clip, 'target', normalizeCameraTarget(safeString(Reflect.field(clip, 'target'))));
        if (Reflect.field(clip, 'track') == null || safeString(Reflect.field(clip, 'track')).length == 0)
            Reflect.setField(clip, 'track', isLuaMirrorEffect(shader) ? 'FX 2' : 'FX 1');
        if (Reflect.field(clip, 'cameraZoomMode') == null) Reflect.setField(clip, 'cameraZoomMode', 'Off');
        if (Reflect.field(clip, 'cameraZoomAmount') == null) Reflect.setField(clip, 'cameraZoomAmount', 0.15);
        if (Reflect.field(clip, 'mirrorTargetZoom') == null) Reflect.setField(clip, 'mirrorTargetZoom', 2.0);
        // Preserve the Lua-derived event lanes/targets even in legacy AVPs
        // whose event rows were saved before the dedicated FX2 mapping.
        if (isLuaMirrorEffect(shader))
        {
            Reflect.setField(clip, 'track', 'FX 2');
            Reflect.setField(clip, 'target', shader == 'screen_mirror_kaleidoscope' ? 'Both Cameras' : 'Game Camera');
        }
    }

    static function appendUniqueClip(result:Array<Dynamic>, clip:Dynamic):Void
    {
        var key:String = clipKey(clip);
        for (existing in result)
            if (clipKey(existing) == key) return;
        result.push(clip);
    }

    static function clipKey(clip:Dynamic):String
    {
        if (clip == null) return '';
        return safeString(Reflect.field(clip, 'shader')) + '|'
            + Std.string(numberOr(Reflect.field(clip, 'start'), 0)) + '|'
            + Std.string(numberOr(Reflect.field(clip, 'duration'), 0)) + '|'
            + safeString(Reflect.field(clip, 'target')) + '|'
            + safeString(Reflect.field(clip, 'track'));
    }

    static function normalizeShaderField(value:String):String
    {
        if (value == null) return '';
        var result:String = StringTools.replace(StringTools.trim(value), '\\', '/');
        var alias:String = shaderFromEventName(result);
        if (alias.length > 0) return alias;
        var slash:Int = result.lastIndexOf('/');
        if (slash >= 0) result = result.substr(slash + 1);
        if (StringTools.endsWith(result.toLowerCase(), '.frag'))
            result = result.substr(0, result.length - 5);
        if (result.toLowerCase().startsWith('visuals_')) result = result.substr(8);
        return result;
    }

    static function shaderFromEventName(name:String):String
    {
        if (name == null || name.length == 0) return '';
        var token:String = new EReg('[^a-z0-9]', 'g').replace(name.toLowerCase(), '');
        return switch (token)
        {
            case 'mirrorin', 'mirrorkaleidoscope': 'mirror_kaleidoscope';
            case 'mirrorout', 'reversemirrorkaleidoscope': 'reverse_mirror_kaleidoscope';
            case 'screenmirror', 'screenmirrorkaleidoscope': 'screen_mirror_kaleidoscope';
            case 'blackoutsilhouette': 'blackout_silhouette';
            case 'mirrorgrid': 'mirrorgrid';
            case 'mirrorzoomin': 'mirror_zoom_in';
            case 'mirrorzoomout': 'mirror_zoom_out';
            case 'mirrortilesequence': 'mirror_tile_sequence';
            case 'mirrorfold', 'mirrorfoldshine': 'mirror_fold';
            case 'chromatic': 'chromatic';
            case 'rain': 'rain';
            case 'shake': 'shake';
            case 'glitch': 'glitch';
            case 'pixel': 'pixel';
            case 'kaleid', 'kaleidoscope': 'kaleid';
            case 'swirl': 'swirl';
            case 'warp': 'warp';
            case 'radblur': 'radblur';
            case 'halftone': 'halftone';
            case 'neon': 'neon';
            case 'vhs': 'vhs';
            case 'crt': 'crt';
            case 'hue': 'hue';
            case 'grey', 'grayscale', 'greyscale': 'grey';
            case 'invert': 'invert';
            case 'universewithin': 'universe_within';
            default: '';
        }
    }

    static function eventTimeSeconds(event:Dynamic, fallback:Float):Float
    {
        var seconds:Float = firstNumericField(event, ['start', 'startSeconds', 'startTime', 'timeSeconds', 'positionSeconds']);
        if (!Math.isNaN(seconds)) return seconds;
        var time:Float = firstNumericField(event, ['time']);
        if (!Math.isNaN(time)) return time;
        var milliseconds:Float = firstNumericField(event, ['strumTime', 'timeMs', 'startMs', 'positionMs', 't']);
        if (!Math.isNaN(milliseconds)) return milliseconds / 1000;
        return fallback;
    }

    static function firstNumericField(object:Dynamic, fields:Array<String>):Float
    {
        for (field in fields)
        {
            var value:Dynamic = object != null ? Reflect.field(object, field) : null;
            if (value == null) continue;
            var parsed:Float = parseNumber(Std.string(value));
            if (!Math.isNaN(parsed)) return parsed;
        }
        return Math.NaN;
    }

    static function parseNumber(value:String):Float
    {
        if (value == null || StringTools.trim(value).length == 0) return Math.NaN;
        return Std.parseFloat(StringTools.trim(value));
    }

    static function fieldString(object:Dynamic, field:String):String
    {
        return object != null ? safeString(Reflect.field(object, field)) : '';
    }

    static function firstStringField(object:Dynamic, fields:Array<String>):String
    {
        for (field in fields)
        {
            var value:String = fieldString(object, field);
            if (value.length > 0 && value != 'null') return value;
        }
        return '';
    }

    static function firstNonEmptyString(values:Array<String>):String
    {
        for (value in values)
            if (value != null && value.length > 0 && value != 'null') return value;
        return '';
    }

    static function safeString(value:Dynamic):String
    {
        return value == null ? '' : Std.string(value);
    }

    static function isEnabledValue(value:Dynamic):Bool
    {
        if (value == null) return true;
        if (value == true || value == 1) return true;
        var text:String = Std.string(value).toLowerCase();
        return text == 'true' || text == '1' || text == 'on' || text == 'yes';
    }

    static function safeStringOr(value:Dynamic, fallback:String):String
    {
        var result:String = safeString(value);
        return result.length == 0 || result == 'null' ? fallback : result;
    }

    static function normalizeCameraTarget(value:String):String
    {
        var token:String = value == null ? '' : new EReg('[^a-z0-9]', 'g').replace(value.toLowerCase(), '');
        return switch (token)
        {
            case 'both', 'bothcam', 'bothcams', 'bothcameras', 'allcameras', 'gamehud', 'gameandhud', 'gamehudcameras': 'Both Cameras';
            case 'hud', 'hudcamera', 'camhud': 'HUD Camera';
            default: 'Game Camera';
        }
    }

    static function addSongKey(keys:Array<String>, value:String):Void
    {
        if (value == null || StringTools.trim(value).length == 0) return;
        var key:String = Paths.formatToSongPath(value);
        if (key != null && key.length > 0 && !keys.contains(key)) keys.push(key);
    }

    static function findProjectPath(songKeys:Array<String>):String
    {
        var relativePaths:Array<String> = [];
        for (key in songKeys)
        {
            var candidates:Array<String> = [
                'data/' + key + '-visuals.avp',
                'data/' + key + '/' + key + '-visuals.avp',
                'data/' + key + '.avp',
                'data/' + key + '/' + key + '.avp',
                'data/' + key + '/visuals.avp'
            ];
            for (candidate in candidates)
                if (!relativePaths.contains(candidate)) relativePaths.push(candidate);
        }

        // Search the active mod first, then enabled global mods, then the
        // shared mods directory. A mod AVP always overrides a bundled one.
        #if MODS_ALLOWED
        var modRoots:Array<String> = [];
        if (Mods.currentModDirectory != null && Mods.currentModDirectory.length > 0)
            modRoots.push(Paths.mods(Mods.currentModDirectory + '/'));
        for (mod in Mods.getGlobalMods())
        {
            var root:String = Paths.mods(mod + '/');
            if (!modRoots.contains(root)) modRoots.push(root);
        }
        modRoots.push(Paths.mods(''));
        for (root in modRoots)
        {
            for (relative in relativePaths)
            {
                var candidate:String = root + relative;
                if (projectFileExists(candidate)) return candidate;
            }
        }
        #end

        // Also support projects shipped directly with the game assets. Keep
        // assets/preload/data as a compatibility fallback for older layouts.
        for (assetRoot in ['assets/', 'assets/preload/'])
        {
            for (relative in relativePaths)
            {
                var candidate:String = assetRoot + relative;
                if (projectFileExists(candidate)) return candidate;
            }
        }
        return null;
    }

    static function projectFileExists(path:String):Bool
    {
        #if sys
        if (FileSystem.exists(path) && !FileSystem.isDirectory(path)) return true;
        #end
        return OpenFlAssets.exists(path, AssetType.TEXT) || OpenFlAssets.exists(path, AssetType.BINARY);
    }

    static function readProjectText(path:String):String
    {
        #if sys
        if (FileSystem.exists(path) && !FileSystem.isDirectory(path))
        {
            try
            {
                return File.getContent(path);
            }
            catch (e:Dynamic)
            {
                return null;
            }
        }
        #end
        try
        {
            if (OpenFlAssets.exists(path, AssetType.TEXT))
                return OpenFlAssets.getText(path);
            if (OpenFlAssets.exists(path, AssetType.BINARY))
            {
                var bytes:Dynamic = OpenFlAssets.getBytes(path);
                if (bytes != null) return bytes.toString();
            }
        }
        catch (e:Dynamic) {}
        return null;
    }

    static function readCameraFilters(camera:Dynamic):Array<BitmapFilter>
    {
        if (camera == null) return [];
        var value:Dynamic = Reflect.getProperty(camera, 'filters');
        if (value == null) return [];
        var filters:Array<BitmapFilter> = cast value;
        return filters != null ? filters.copy() : [];
    }

    static function applyProjectCamera(state:PlayState, cameraData:Dynamic):Void
    {
        if (state == null || cameraData == null) return;
        if (projectCameraOwner != state)
        {
            projectCameraOwner = state;
            projectOriginalGameZoom = state.camGame != null ? state.camGame.zoom : 1;
            projectOriginalHudZoom = state.camHUD != null ? state.camHUD.zoom : 1;
            projectOriginalGameAngle = state.camGame != null ? state.camGame.angle : 0;
            projectOriginalHudVisible = state.camHUD != null ? state.camHUD.visible : true;
            projectOriginalFollowX = state.camFollow != null ? state.camFollow.x : 0;
            projectOriginalFollowY = state.camFollow != null ? state.camFollow.y : 0;
        }

        if (state.camGame != null)
        {
            state.camGame.zoom = numberOr(Reflect.field(cameraData, 'gameZoom'), projectOriginalGameZoom);
            state.camGame.angle = numberOr(Reflect.field(cameraData, 'angle'), projectOriginalGameAngle);
        }
        if (state.camHUD != null)
        {
            state.camHUD.zoom = numberOr(Reflect.field(cameraData, 'hudZoom'), projectOriginalHudZoom);
            var visible:Dynamic = Reflect.field(cameraData, 'hudVisible');
            if (visible != null) state.camHUD.visible = visible == true;
        }
        if (state.camFollow != null)
        {
            var offsetX:Float = numberOr(Reflect.field(cameraData, 'offsetX'), 0);
            var offsetY:Float = numberOr(Reflect.field(cameraData, 'offsetY'), 0);
            state.camFollow.setPosition(projectOriginalFollowX + offsetX, projectOriginalFollowY + offsetY);
        }
        lastCameraZoomOffset = 0;
    }

    public static function update(state:PlayState, songTime:Float):Void
    {
        if (state == null || owner != state) return;

        // Character effects do not require GLSL.
        updateBlackoutSilhouette(state, songTime);

        // Camera zoom automation is separate from GLSL effects.
        updateCameraZoom(state, songTime);

        var gameStack:Array<BitmapFilter> = baseGameFilters.copy();
        var hudStack:Array<BitmapFilter> = baseHudFilters.copy();
        var activeIds:Array<String> = [];
        var shadersEnabled:Bool = ClientPrefs.data.shaders;

        // Mirror In / Mirror Out are state transitions. They keep the
        // camOther black cover after Mirror In, then Mirror Out removes it while
        // returning the game-camera kaleidoscope shader to its normal image.
        // Keep the cover synchronized even when GLSL is disabled.
        var mirrorTransitionRefreshing:Bool = updateMirrorTransition(state, songTime, gameStack, activeIds, shadersEnabled);
        var screenMirrorRefreshing:Bool = false;
        var bothCameraClipActive:Bool = false;

        if (shadersEnabled)
        {
            // Screen Mirror follows the supplied Lua timer exactly: one cubic
            // ease-out leg from 1x to the target, followed by a second leg back
            // to 1x. The same shader is attached to Game and HUD, then both
            // camera filter stacks are restored as soon as the clip completes.
            screenMirrorRefreshing = updateScreenMirror(songTime, gameStack, hudStack, activeIds);

            // Other Visuals Editor shader clips retain their normal clip-local
            // duration and target-camera behavior.
            for (i in 0...clips.length)
            {
                var clip:Dynamic = clips[i];
                if (clip == null || Reflect.field(clip, 'enabled') == false) continue;

                var effectName:String = Std.string(Reflect.field(clip, 'shader'));
                if (effectName == null || effectName.length == 0 || effectName == 'null') continue;
                if (isLuaMirrorEffect(effectName) || effectName == 'blackout_silhouette') continue;

                var start:Float = numberOr(Reflect.field(clip, 'start'), 0);
                var duration:Float = numberOr(Reflect.field(clip, 'duration'), 0);
                if (duration <= 0 || songTime < start || songTime >= start + duration) continue;

                var shader = getClipShader(i, effectName);
                if (shader == null) continue;

                shader.setFloat('uTime', songTime);
                var intensity:Float = numberOr(Reflect.field(clip, 'intensity'), 1);
                shader.setFloat('uIntensity', intensity);
                shader.setFloat('uBass', 0);

                var progress:Float = Math.max(0, Math.min(1, (songTime - start) / Math.max(0.001, duration)));
                if (effectName == 'mirror_zoom_in' || effectName == 'mirror_zoom_out' || effectName == 'mirror_tile_sequence'
                    || effectName == 'mirror_fold')
                    shader.setFloat('uProgress', progress);

                var target:String = normalizeCameraTarget(safeString(Reflect.field(clip, 'target')));
                switch (target)
                {
                    case 'HUD Camera':
                        hudStack.push(getHudClipFilter(i, shader));
                    case 'Both Cameras':
                        // Use independent ShaderFilter wrappers for the two
                        // camera render passes, while sharing the same uniforms.
                        gameStack.push(getGameClipFilter(i, shader));
                        hudStack.push(getHudClipFilter(i, shader));
                        bothCameraClipActive = true;
                    default:
                        gameStack.push(getGameClipFilter(i, shader));
                }
                activeIds.push(Std.string(i) + ':' + effectName + ':' + target);
            }
        }

        var fingerprint:String = shadersEnabled ? activeIds.join('|') : 'shaders-disabled';
        // Shader objects are shared by the filter clones, so uniform updates above
        // reach the active filters. Only rebuild the camera filter arrays when
        // the active effect set changes; rebuilding them every frame creates new
        // arrays and filter clones for the whole song.
        if (fingerprint != lastFingerprint)
        {
            if (state.camGame != null) state.camGame.setFilters(gameStack);
            if (state.camHUD != null) state.camHUD.setFilters(hudStack);
            lastFingerprint = fingerprint;
        }
    }

    static function updateMirrorTransition(state:PlayState, songTime:Float, gameStack:Array<BitmapFilter>, activeIds:Array<String>, shadersEnabled:Bool):Bool
    {
        var latestIndex:Int = -1;
        var latestStart:Float = -1;

        // These are state-changing events, not effects that simply disappear at
        // the end of a clip. The latest event that has started owns the state.
        for (i in 0...clips.length)
        {
            var clip:Dynamic = clips[i];
            if (clip == null || Reflect.field(clip, 'enabled') == false) continue;
            var effectName:String = Std.string(Reflect.field(clip, 'shader'));
            if (effectName != 'mirror_kaleidoscope' && effectName != 'reverse_mirror_kaleidoscope') continue;

            var start:Float = numberOr(Reflect.field(clip, 'start'), 0);
            if (songTime >= start && start >= latestStart)
            {
                latestIndex = i;
                latestStart = start;
            }
        }

        if (latestIndex < 0)
        {
            clearMirrorOverlay(state);
            return false;
        }

        var selected:Dynamic = clips[latestIndex];
        var effect:String = Std.string(Reflect.field(selected, 'shader'));
        var startTime:Float = numberOr(Reflect.field(selected, 'start'), 0);
        var duration:Float = Math.max(0.001, numberOr(Reflect.field(selected, 'duration'), 2));
        var progress:Float = Math.max(0, Math.min(1, (songTime - startTime) / duration));
        var eased:Float = progress * progress * (3 - 2 * progress); // Lua smoothstep easing.
        var zoom:Float;
        var angle:Float;
        var overlayAlpha:Float;

        if (effect == 'mirror_kaleidoscope')
        {
            // Mirror In: zoom 1 -> 2, angle 0 -> -15, black overlay 0 -> 1.
            zoom = 1 + eased;
            angle = -15 * eased;
            overlayAlpha = eased;
            if (progress >= 1) overlayAlpha = 1; // Keep the black frame until Mirror Out.
        }
        else
        {
            // Mirror Out: zoom 2 -> 1, angle -15 -> 0, black overlay 1 -> 0.
            zoom = 2 - eased;
            angle = -15 * (1 - eased);
            overlayAlpha = 1 - eased;
        }

        setMirrorOverlay(state, overlayAlpha);

        // Lua Mirror In/Out put the ShaderFilter on camGame only. The camOther
        // overlay is what also blacks out the HUD during the transition.
        var shaderAnimating:Bool = false;
        if (shadersEnabled && progress < 1)
        {
            var shader = getClipShader(latestIndex, 'mirror_kaleidoscope');
            if (shader != null)
            {
                shader.setFloat('zoom', zoom);
                shader.setFloat('angle', angle);
                var filter:ShaderFilter = clipFilters.get(latestIndex);
                gameStack.push(filter);
                activeIds.push('mirror-transition:' + latestIndex + ':' + effect);
                shaderAnimating = true;
            }
        }

        // Reverse completes with no overlay; Mirror In completes with an opaque
        // overlay and no active shader filter, matching the original Lua scripts.
        if (effect == 'reverse_mirror_kaleidoscope' && progress >= 1)
            clearMirrorOverlay(state);
        return shaderAnimating;
    }

    static function updateScreenMirror(songTime:Float, gameStack:Array<BitmapFilter>, hudStack:Array<BitmapFilter>, activeIds:Array<String>):Bool
    {
        var latestIndex:Int = -1;
        var latestStart:Float = -1;

        // A new Screen Mirror event replaces an in-progress one, as the Lua
        // timer cancellation does. A completed latest event must not revive an
        // older overlapping clip.
        for (i in 0...clips.length)
        {
            var clip:Dynamic = clips[i];
            if (clip == null || Reflect.field(clip, 'enabled') == false) continue;
            if (Std.string(Reflect.field(clip, 'shader')) != 'screen_mirror_kaleidoscope') continue;

            var start:Float = numberOr(Reflect.field(clip, 'start'), 0);
            if (songTime >= start && start >= latestStart)
            {
                latestIndex = i;
                latestStart = start;
            }
        }

        if (latestIndex < 0) return false;

        var clip:Dynamic = clips[latestIndex];
        var startTime:Float = numberOr(Reflect.field(clip, 'start'), 0);
        var totalDuration:Float = Math.max(0.1, numberOr(Reflect.field(clip, 'duration'), 2));
        var elapsed:Float = songTime - startTime;
        if (elapsed < 0 || elapsed >= totalDuration) return false;

        // Lua's Value 2 is the duration of EACH tween. The editor clip spans
        // both tweens, so its total length is two legs (default: 1s in + 1s out).
        var halfDuration:Float = Math.max(0.001, totalDuration * 0.5);
        // Lua's value1 defaults to 1.0 and only starts the effect for values
        // greater than 1. The editor supplies a 2x default so the effect is
        // visible when a new FX2 clip is created.
        var targetZoom:Float = numberOr(Reflect.field(clip, 'mirrorTargetZoom'), 2);
        if (targetZoom <= 1) return false;
        var zoom:Float = 1;

        if (elapsed < halfDuration)
        {
            var inProgress:Float = Math.max(0, Math.min(1, elapsed / halfDuration));
            var inEase:Float = 1 - Math.pow(1 - inProgress, 3); // Lua cubic ease-out.
            zoom = 1 + (targetZoom - 1) * inEase;
        }
        else
        {
            var outProgress:Float = Math.max(0, Math.min(1, (elapsed - halfDuration) / halfDuration));
            var outEase:Float = 1 - Math.pow(1 - outProgress, 3);
            zoom = targetZoom + (1 - targetZoom) * outEase;
        }

        // Screen Mirror applies the same shader to camGame AND camHUD.
        var shader = getClipShader(latestIndex, 'mirror_kaleidoscope');
        if (shader == null) return false;
        shader.setFloat('zoom', zoom);
        shader.setFloat('angle', 0);

        // Lua creates an independent ShaderFilter wrapper for each camera.
        var gameFilter:ShaderFilter = screenMirrorGameFilters.get(latestIndex);
        if (gameFilter == null)
        {
            gameFilter = new ShaderFilter(shader);
            screenMirrorGameFilters.set(latestIndex, gameFilter);
        }
        var hudFilter:ShaderFilter = screenMirrorHudFilters.get(latestIndex);
        if (hudFilter == null)
        {
            hudFilter = new ShaderFilter(shader);
            screenMirrorHudFilters.set(latestIndex, hudFilter);
        }
        gameStack.push(gameFilter);
        hudStack.push(hudFilter);
        activeIds.push('screen-mirror:' + latestIndex + ':Both Cameras');
        // The Lua timer explicitly reapplies both camera filter arrays after
        // changing the zoom uniform. Refreshing here preserves that behavior
        // on OpenFL builds where ShaderFilter parameters are cached per camera.
        return true;
    }

    static function isLuaMirrorEffect(effectName:String):Bool
    {
        return effectName == 'mirror_kaleidoscope'
            || effectName == 'reverse_mirror_kaleidoscope'
            || effectName == 'screen_mirror_kaleidoscope';
    }

    static function getClipShader(index:Int, asset:String):ErrorHandledRuntimeShader
    {
        var existingAsset:String = clipShaderAssets.get(index);
        var shader = clipShaders.get(index);
        if (shader != null && existingAsset == asset) return shader;

        var shaderData = ShaderLoader.load('visuals/' + asset);
        if (shaderData == null || shaderData.length == 0 || shaderData[0] == null || shaderData[0].length == 0)
        {
            trace('[VisualsRuntime] Missing shader: $asset.frag');
            return null;
        }

        shader = new ErrorHandledRuntimeShader('visuals/$asset', shaderData[0], shaderData.length > 1 ? shaderData[1] : null);
        clipShaders.set(index, shader);
        clipShaderAssets.set(index, asset);
        clipFilters.set(index, new ShaderFilter(shader));
        return shader;
    }

    static function getGameClipFilter(index:Int, shader:ErrorHandledRuntimeShader):ShaderFilter
    {
        var filter:ShaderFilter = clipFilters.get(index);
        if (filter == null)
        {
            filter = new ShaderFilter(shader);
            clipFilters.set(index, filter);
        }
        return filter;
    }

    static function getHudClipFilter(index:Int, shader:ErrorHandledRuntimeShader):ShaderFilter
    {
        var filter:ShaderFilter = clipHudFilters.get(index);
        if (filter == null)
        {
            filter = new ShaderFilter(shader);
            clipHudFilters.set(index, filter);
        }
        return filter;
    }

    static function setMirrorOverlay(state:PlayState, alpha:Float):Void
    {
        var safeAlpha:Float = Math.max(0, Math.min(1, alpha));
        if (safeAlpha <= 0.001)
        {
            clearMirrorOverlay(state);
            return;
        }

        if (mirrorBlackOverlay == null || mirrorOverlayOwner != state)
        {
            if (mirrorBlackOverlay != null && mirrorOverlayOwner != null)
                clearMirrorOverlay(mirrorOverlayOwner);

            mirrorBlackOverlay = new FlxSprite().makeGraphic(FlxG.width, FlxG.height, FlxColor.BLACK);
            mirrorBlackOverlay.scrollFactor.set(0, 0);
            if (state.camOther != null)
                mirrorBlackOverlay.cameras = [state.camOther];
            else if (state.camHUD != null)
                mirrorBlackOverlay.cameras = [state.camHUD];
            else if (state.camGame != null)
                mirrorBlackOverlay.cameras = [state.camGame];
            state.add(mirrorBlackOverlay);
            mirrorOverlayOwner = state;
        }

        mirrorBlackOverlay.alpha = safeAlpha;
    }

    static function clearMirrorOverlay(state:PlayState):Void
    {
        if (mirrorBlackOverlay != null && mirrorOverlayOwner == state)
        {
            state.remove(mirrorBlackOverlay, true);
            mirrorBlackOverlay.destroy();
            mirrorBlackOverlay = null;
        }
        if (mirrorOverlayOwner == state)
            mirrorOverlayOwner = null;
    }

    static function updateBlackoutSilhouette(state:PlayState, songTime:Float):Void
    {
        var strength:Float = 0;
        for (clip in clips)
        {
            if (clip == null || Reflect.field(clip, 'enabled') == false) continue;
            if (Std.string(Reflect.field(clip, 'shader')) != 'blackout_silhouette') continue;

            var start:Float = numberOr(Reflect.field(clip, 'start'), 0);
            var duration:Float = Math.max(0, numberOr(Reflect.field(clip, 'duration'), 0));
            if (duration <= 0 || songTime < start) continue;

            var holdUntilValue:Dynamic = Reflect.field(clip, 'holdUntil');
            var envelope:Float = 1;
            if (holdUntilValue != null)
            {
                var holdUntil:Float = numberOr(holdUntilValue, start + duration);
                var fadeInDuration:Float = Math.max(0, numberOr(Reflect.field(clip, 'fadeInDuration'), 0));
                var fadeOutDuration:Float = Math.max(0, numberOr(Reflect.field(clip, 'fadeOutDuration'), 0));
                var endTime:Float = holdUntil + fadeOutDuration;
                if (songTime >= endTime) continue;
                var fadeIn:Float = fadeInDuration > 0 ? (songTime - start) / fadeInDuration : 1;
                var fadeOut:Float = fadeOutDuration > 0 ? (endTime - songTime) / fadeOutDuration : 1;
                envelope = Math.max(0, Math.min(1, Math.min(fadeIn, fadeOut)));
            }
            else
            {
                if (songTime >= start + duration) continue;
                var fadeSeconds:Float = Math.min(0.5, duration * 0.25);
                var fadeIn:Float = fadeSeconds > 0 ? (songTime - start) / fadeSeconds : 1;
                var fadeOut:Float = fadeSeconds > 0 ? ((start + duration) - songTime) / fadeSeconds : 1;
                envelope = Math.max(0, Math.min(1, Math.min(fadeIn, fadeOut)));
            }
            var clipStrength:Float = Math.max(0, Math.min(1, numberOr(Reflect.field(clip, 'intensity'), 1))) * envelope;
            strength = Math.max(strength, clipStrength);
        }

        if (strength <= 0)
        {
            if (blackoutActive) clearBlackout(state);
            return;
        }

        if (blackoutOwner != state || blackoutBackdrop == null)
        {
            if (blackoutOwner != null && blackoutBackdrop != null) clearBlackout(blackoutOwner);
            blackoutBackdrop = new FlxSprite(-600, -300).makeGraphic(3000, 2000, FlxColor.WHITE);
            blackoutBackdrop.scrollFactor.set(0, 0);
            if (state.camGame != null) blackoutBackdrop.cameras = [state.camGame];
            blackoutBackdrop.alpha = 0;
            state.addBehindGF(blackoutBackdrop);
            blackoutOwner = state;
        }

        blackoutBackdrop.alpha = strength;
        var shade:Int = Std.int(255 * (1 - strength));
        var tint:FlxColor = FlxColor.fromRGB(shade, shade, shade);
        if (state.boyfriend != null) state.boyfriend.color = tint;
        if (state.dad != null) state.dad.color = tint;
        if (state.gf != null) state.gf.color = tint;
        blackoutActive = true;
    }

    static function clearBlackout(state:PlayState):Void
    {
        if (state == null) return;
        if (blackoutBackdrop != null && blackoutOwner == state)
        {
            state.remove(blackoutBackdrop, true);
            blackoutBackdrop.destroy();
            blackoutBackdrop = null;
        }
        if (blackoutOwner == state)
        {
            if (state.boyfriend != null) state.boyfriend.color = FlxColor.WHITE;
            if (state.dad != null) state.dad.color = FlxColor.WHITE;
            if (state.gf != null) state.gf.color = FlxColor.WHITE;
            blackoutOwner = null;
            blackoutActive = false;
        }
    }

    /** Rebase camera automation after the user changes the base camera zoom in the editor. */
    public static function rebaseCameraZoom(state:PlayState, songTime:Float):Void
    {
        if (state == null || owner != state || state.camGame == null) return;
        lastCameraZoomOffset = 0;
        updateCameraZoom(state, songTime);
    }

    static function updateCameraZoom(state:PlayState, songTime:Float):Void
    {
        if (state.camGame == null) return;

        // Remove only the offset applied on the previous frame. This preserves
        // the base camera zoom and ordinary PlayState beat-zoom changes.
        var baseZoom:Float = state.camGame.zoom - lastCameraZoomOffset;
        var totalOffset:Float = 0;

        for (clip in clips)
        {
            if (clip == null || Reflect.field(clip, 'enabled') == false) continue;

            var start:Float = numberOr(Reflect.field(clip, 'start'), 0);
            var duration:Float = Math.max(0.001, numberOr(Reflect.field(clip, 'duration'), 0));
            if (songTime < start || songTime >= start + duration) continue;

            var mode:String = Std.string(Reflect.field(clip, 'cameraZoomMode'));
            if (mode == null || mode == 'null' || mode == 'Off') continue;

            var amount:Float = Math.max(0, numberOr(Reflect.field(clip, 'cameraZoomAmount'), 0.15));
            var progress:Float = Math.max(0, Math.min(1, (songTime - start) / duration));
            var eased:Float = progress * progress * (3 - 2 * progress);

            switch (mode)
            {
                case 'Zoom In':
                    totalOffset += amount * eased;
                case 'Zoom Out':
                    totalOffset -= amount * eased;
                case 'Zoom In + Out':
                    totalOffset += amount * Math.sin(Math.PI * progress);
                case 'Zoom Out + In':
                    totalOffset -= amount * Math.sin(Math.PI * progress);
            }
        }

        totalOffset = Math.max(-0.85, Math.min(1.5, totalOffset));
        state.camGame.zoom = Math.max(0.05, baseZoom + totalOffset);
        lastCameraZoomOffset = state.camGame.zoom - baseZoom;
    }

    public static function clear(state:PlayState):Void
    {
        if (state == null || owner != state) return;

        // This is a teardown-only hook called from PlayState.destroy().
        // HaxeFlixel may already have destroyed the cameras (FlxCamera.destroy
        // releases scroll and flashSprite before PlayState cleanup). Therefore
        // do not read/write camera zoom, angle, filters, or follow points here.
        // The whole PlayState and its display members are being discarded, so
        // let FlxGame destroy the overlay/backdrop sprites with the state too.
        lastCameraZoomOffset = 0;
        if (projectCameraOwner == state) projectCameraOwner = null;
        if (blackoutOwner == state)
        {
            blackoutBackdrop = null;
            blackoutOwner = null;
            blackoutActive = false;
        }
        if (mirrorOverlayOwner == state)
        {
            mirrorBlackOverlay = null;
            mirrorOverlayOwner = null;
        }

        owner = null;
        clips = [];
        baseGameFilters = [];
        baseHudFilters = [];
        clipShaders = new Map();
        clipShaderAssets = new Map();
        clipFilters = new Map();
        clipHudFilters = new Map();
        screenMirrorGameFilters = new Map();
        screenMirrorHudFilters = new Map();
        lastFingerprint = '';
    }

    static function numberOr(value:Dynamic, fallback:Float):Float
    {
        if (value == null) return fallback;
        var parsed = Std.parseFloat(Std.string(value));
        return Math.isNaN(parsed) ? fallback : parsed;
    }
}
