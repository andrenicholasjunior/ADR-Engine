package mobile.backend;

import haxe.ds.Map;
import haxe.Json;
import haxe.io.Path;
import flixel.util.FlxSave;

/**
 * Loads the PE Mobile touch pad layouts and action modes.
 * Files are read from disk when present (desktop/mods) and from the
 * packaged assets when the game runs from an APK on Android.
 */
class MobileData
{
	public static var actionModes:Map<String, TouchButtonsData> = new Map();
	public static var dpadModes:Map<String, TouchButtonsData> = new Map();
	public static var extraActions:Map<String, ExtraActions> = new Map();

	public static var save:FlxSave;
	public static var loaded:Bool = false;

	static final DPAD_FILES:Array<String> = [
		'ALT_LEFT_RIGHT', 'DIALOGUE_PORTRAIT', 'LEFT_FULL', 'LEFT_RIGHT',
		'MENU_CHARACTER', 'RIGHT_FULL', 'UP_DOWN'
	];

	static final ACTION_FILES:Array<String> = [
		'A', 'A_B', 'A_B_C', 'A_B_C_D_V_X_Y_Z', 'A_B_C_F', 'A_B_C_X_Y_F', 'A_B_E',
		'A_B_F', 'A_B_X_F', 'A_B_X_Y', 'A_B_X_Y_P', 'B', 'B_C', 'B_TOP',
		'CHARACTER_EDITOR', 'CHAR_SELECT', 'CHART_EDITOR', 'DIALOGUE_PORTRAIT', 'E', 'F',
		'FREEPLAY_EDIT', 'MENU_CHARACTER', 'NOTE_SPLASH_EDITOR', 'P', 'RESULTS_EDITOR'
	];

	public static function init():Void
	{
		if (loaded) return;
		loaded = true;

		try
		{
			save = new FlxSave();
			save.bind('MobileControls', CoolUtil.getSavePath());
		}
		catch (e:Dynamic)
		{
			save = null;
			trace('[PE Mobile] Could not bind MobileControls save: ' + Std.string(e));
		}

		loadModes('DPadModes', DPAD_FILES, dpadModes);
		loadModes('ActionModes', ACTION_FILES, actionModes);

		var extraNames:Array<String> = ['SINGLE', 'DOUBLE', 'ARROWS', 'NONE'];
		var extraValues:Array<ExtraActions> = [ExtraActions.SINGLE, ExtraActions.DOUBLE, ExtraActions.ARROWS, ExtraActions.NONE];
		for (i in 0...extraValues.length)
			extraActions.set(extraNames[i], extraValues[i]);
	}

	static function loadModes(folderName:String, names:Array<String>, map:Map<String, TouchButtonsData>):Void
	{
		var sharedFolder:String = Paths.getSharedPath('mobile/' + folderName);
		var diskFolder:String = sharedFolder.contains(':') ? sharedFolder.split(':')[1] : sharedFolder;
		var folderExists:Bool = false;

		try
		{
			folderExists = sys.FileSystem.exists(diskFolder) && sys.FileSystem.isDirectory(diskFolder);
		}
		catch (e:Dynamic)
		{
			folderExists = false;
		}

		for (name in names)
		{
			var raw:String = null;

			if (folderExists)
			{
				try
				{
					var filePath:String = Path.join([diskFolder, name + '.json']);
					if (sys.FileSystem.exists(filePath))
						raw = sys.io.File.getContent(filePath);
				}
				catch (e:Dynamic) {}
			}

			if (raw == null)
			{
				var assetPath:String = Paths.getSharedPath('mobile/' + folderName + '/' + name + '.json');
				try
				{
					if (openfl.utils.Assets.exists(assetPath))
						raw = openfl.utils.Assets.getText(assetPath);
				}
				catch (e:Dynamic) {}
			}

			if (raw == null || raw.length == 0) continue;

			try
			{
				var json:TouchButtonsData = cast Json.parse(raw);
				if (json != null && json.buttons != null)
					map.set(name, json);
			}
			catch (e:Dynamic)
			{
				trace('[PE Mobile] Could not parse ' + folderName + '/' + name + '.json: ' + Std.string(e));
			}
		}
	}

	public static function getButtonsColors():Array<FlxColor>
	{
		// Dynamic Controls Color
		var data:Dynamic = ClientPrefs.data;
		if (ClientPrefs.data.dynamicColors)
			return [data.arrowRGB[0][0], data.arrowRGB[1][0], data.arrowRGB[2][0], data.arrowRGB[3][0], 0xFF0066FF, 0xA6FF00];
		else
			return [0xFFC24B99, 0xFF00FFFF, 0xFF12FA05, 0xFFF9393F, 0xFF0066FF, 0xA6FF00];
	}
}

typedef TouchButtonsData =
{
	buttons:Array<ButtonsData>
}

typedef ButtonsData =
{
	button:String, // what TouchButton should be used, must be a valid TouchButton var from TouchPad as a string.
	graphic:String, // the graphic of the button, usually can be located in the TouchPad xml.
	x:Float, // the button's X position on screen.
	y:Float, // the button's Y position on screen.
	color:String // the button color, default color is white.
}

enum ExtraActions
{
	SINGLE;
	DOUBLE;
	ARROWS;
	NONE;
}
