package adr.noteforge;

/**
 * NoteForge configuration loaded from manifest/Settings.json.
 * Settings can also be changed in the Options > Optimizations menu; changes
 * are written back to manifest/Settings.json. Legacy field names are still
 * read so older Settings.json files keep working.
 */
class NoteForgeConfig
{
    public static inline var FILE_NAME:String = 'manifest/Settings.json';
    static var isLoading:Bool = false;

    /** Settings controlled exclusively by manifest/Settings.json. */
    public static function isJsonSetting(variable:String):Bool
    {
        return switch (variable)
        {
            case 'enableNoteForge', 'gpuRendering', 'charsAndBG', 'noteForgeDensityPx', 'noteDrawSkip',
                'noteOverlapCulling', 'noteForgeLaneOffset', 'noteStreamMode', 'noteStreamAhead',
                'noteLoadThreads', 'jsonStreaming', 'disableNoteShaders': true;
            default: false;
        };
    }

    public static function exists():Bool
    {
        #if sys
        return sys.FileSystem.exists(FILE_NAME);
        #else
        return false;
        #end
    }

    public static function load(data:Dynamic):Void
    {
        #if sys
        if (isLoading || data == null) return;
        isLoading = true;
        try
        {
            var path:String = FILE_NAME;
            var directory:String = 'manifest';
            if (!sys.FileSystem.exists(directory)) sys.FileSystem.createDirectory(directory);

            if (!sys.FileSystem.exists(path))
            {
                // Seed the editable manifest with current defaults on first launch.
                writeDefaults(data);
                isLoading = false;
                return;
            }

            var root:Dynamic = haxe.Json.parse(sys.io.File.getContent(path));
            if (root == null || !Reflect.isObject(root))
                throw 'Settings.json root must be a JSON object';

            var settings:Dynamic = Reflect.field(root, 'NoteForge');
            if (settings == null || !Reflect.isObject(settings))
                throw 'Settings.json must contain a NoteForge object';

            Reflect.setField(data, 'enableNoteForge', readBool(settings, ['enableNoteCore', 'enabled'], Reflect.field(data, 'enableNoteForge')));
            Reflect.setField(data, 'gpuRendering', readBool(settings, ['gpuRendering', 'useGpuRendering'], Reflect.field(data, 'gpuRendering')));
            Reflect.setField(data, 'charsAndBG', readBool(settings, ['renderStageAssets', 'characterAndBackground'], Reflect.field(data, 'charsAndBG')));
            Reflect.setField(data, 'noteForgeDensityPx', clamp(readNumber(settings, ['laneCompaction', 'laneDensityCompaction'], Reflect.field(data, 'noteForgeDensityPx')), 0, 10));
            Reflect.setField(data, 'noteDrawSkip', clamp(readNumber(settings, ['noteRenderSkip', 'noteDrawSkip'], Reflect.field(data, 'noteDrawSkip')), 0, 4));
            Reflect.setField(data, 'noteOverlapCulling', readBool(settings, ['overlapCulling'], Reflect.field(data, 'noteOverlapCulling')));
            Reflect.setField(data, 'noteForgeLaneOffset', clamp(readNumber(settings, ['laneHorizontalOffset', 'noteLaneXOffset'], Reflect.field(data, 'noteForgeLaneOffset')), -16, 16));

            var streamMode:String = readString(settings, ['streamingMode', 'noteStreaming'], Std.string(Reflect.field(data, 'noteStreamMode')));
            if (streamMode != 'Auto' && streamMode != 'On' && streamMode != 'Off') streamMode = 'Auto';
            Reflect.setField(data, 'noteStreamMode', streamMode);

            Reflect.setField(data, 'noteStreamAhead', Std.int(clamp(readNumber(settings, ['preloadDistance', 'streamAhead'], Reflect.field(data, 'noteStreamAhead')), 3, 30)));
            Reflect.setField(data, 'noteLoadThreads', Std.int(clamp(readNumber(settings, ['chartLoadingThreads', 'chartLoadThreads'], Reflect.field(data, 'noteLoadThreads')), 0, 16)));
            Reflect.setField(data, 'jsonStreaming', readBool(settings, ['jsonStreamEnabled', 'jsonStreaming'], Reflect.field(data, 'jsonStreaming')));
            Reflect.setField(data, 'disableNoteShaders', readBool(settings, ['noteShaderDisabled', 'disableNoteShaders'], Reflect.field(data, 'disableNoteShaders')));
        }
        catch (error:Dynamic)
        {
            trace('NoteForge manifest settings could not be loaded: ' + Std.string(error));
        }
        isLoading = false;
        #end
    }

    /** Persist JSON-authoritative settings after they are changed in the options menu. */
    public static function save(data:Dynamic):Void
	{
		#if sys
		if (data == null || isLoading) return;
		try
		{
			var directory:String = 'manifest';
			if (!sys.FileSystem.exists(directory)) sys.FileSystem.createDirectory(directory);
			writeDefaults(data);
		}
		catch (error:Dynamic)
		{
			trace('NoteForge manifest settings could not be saved: ' + Std.string(error));
		}
		#end
	}

    #if sys
    static function writeDefaults(data:Dynamic):Void
    {
        var settings:Dynamic = {
            version: 1,
            NoteForge: {
                preloadDistance: Reflect.field(data, 'noteStreamAhead'),
                noteShaderDisabled: Reflect.field(data, 'disableNoteShaders'),
                noteRenderSkip: Reflect.field(data, 'noteDrawSkip'),
                laneCompaction: Reflect.field(data, 'noteForgeDensityPx'),
                overlapCulling: Reflect.field(data, 'noteOverlapCulling'),
                streamingMode: Reflect.field(data, 'noteStreamMode'),
                laneHorizontalOffset: Reflect.field(data, 'noteForgeLaneOffset'),
                chartLoadingThreads: Reflect.field(data, 'noteLoadThreads'),
                jsonStreamEnabled: Reflect.field(data, 'jsonStreaming'),
                renderStageAssets: Reflect.field(data, 'charsAndBG'),
                enableNoteCore: Reflect.field(data, 'enableNoteForge'),
                gpuRendering: Reflect.field(data, 'gpuRendering')
            }
        };
        sys.io.File.saveContent(FILE_NAME, haxe.Json.stringify(settings, null, '\t') + '\n');
        trace('Created NoteForge settings: ' + FILE_NAME);
    }

    static function readBool(source:Dynamic, keys:Array<String>, fallback:Dynamic):Bool
    {
        for (key in keys)
        {
            var value:Dynamic = Reflect.field(source, key);
            if (Std.isOfType(value, Bool)) return cast value;
        }
        return fallback == true;
    }

    static function readNumber(source:Dynamic, keys:Array<String>, fallback:Dynamic):Float
    {
        for (key in keys)
        {
            var value:Dynamic = Reflect.field(source, key);
            if (Std.isOfType(value, Int) || Std.isOfType(value, Float)) return cast value;
        }
        if (Std.isOfType(fallback, Int) || Std.isOfType(fallback, Float)) return cast fallback;
        return 0;
    }

    static function readString(source:Dynamic, keys:Array<String>, fallback:String):String
    {
        for (key in keys)
        {
            var value:Dynamic = Reflect.field(source, key);
            if (Std.isOfType(value, String)) return cast value;
        }
        return fallback;
    }

    static inline function clamp(value:Float, minimum:Float, maximum:Float):Float
        return Math.max(minimum, Math.min(maximum, value));
    #end
}
