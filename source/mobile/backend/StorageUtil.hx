package mobile.backend;

import lime.system.System as LimeSystem;
import haxe.io.Path;
import sys.FileSystem;
import sys.io.File;

/**
 * Simple storage helper for mobile. Kept compile-safe for all targets.
 * Based on the PE Mobile StorageUtil.
 */
class StorageUtil
{
	public static final rootDir:String = LimeSystem.applicationStorageDirectory;

	public static function getStorageDirectory(?force:Bool = false):String
	{
		#if android
		return Path.addTrailingSlash(LimeSystem.applicationStorageDirectory);
		#elseif ios
		return Path.addTrailingSlash(LimeSystem.documentsDirectory);
		#else
		return Path.addTrailingSlash(Sys.getCwd());
		#end
	}

	public static function saveContent(fileName:String, fileData:String, ?alert:Bool = true):Void
	{
		try
		{
			if (!FileSystem.exists('saves'))
				FileSystem.createDirectory('saves');

			File.saveContent('saves/$fileName', fileData);
			if (alert)
				trace('$fileName has been saved. Path: saves/$fileName');
		}
		catch (e:Dynamic)
			trace('$fileName could not be saved. (' + Std.string(e) + ')');
	}

	/** Available storage modes. External storage support is not wired in ADR Engine. */
	public static function checkExternalPaths(?splitStorage:Bool = false):Array<String>
	{
		#if android
		return ['INTERNAL', 'EXTERNAL'];
		#else
		return [];
		#end
	}

	public static function getExternalDirectory(externalDir:String):String
	{
		return '';
	}
}

#if android
@:runtimeValue
enum abstract StorageType(String) from String to String
{
	var INTERNAL = "INTERNAL";
	var EXTERNAL = "EXTERNAL";

	public static function fromStr(str:String):StorageType
	{
		return switch (str)
		{
			case "EXTERNAL": EXTERNAL;
			default: INTERNAL;
		}
	}

	public static function fromStrForce(str:String):StorageType
	{
		return fromStr(str);
	}
}
#end
