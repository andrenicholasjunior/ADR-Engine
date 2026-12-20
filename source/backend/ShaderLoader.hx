package backend;

import openfl.utils.AssetType;
import openfl.utils.Assets as OpenFlAssets;

#if (!flash && sys)
import sys.FileSystem;
import sys.io.File;
#end

/**
 * Shared runtime shader loader for PlayState, Lua, HScript and stage scripts.
 * Fragment shaders are required; a custom vertex shader is optional.
 *
 * Search order:
 *   1. Current mod and enabled global mods
 *   2. Shared mods shader folder
 *   3. Active asset directory (for example assets/week1/shaders)
 *   4. Legacy preload shader folder
 *   5. Shared shader folder
 *
 * Each root also checks its optional "visuals/" subfolder. This allows a
 * stage script to load a bundled visual shader by its short name while still
 * supporting explicit names such as "visuals/chromatic".
 */
class ShaderLoader
{
	/** The exact fragment paths checked by the most recent load() call. */
	public static var lastSearchPaths(default, null):Array<String> = [];

	/** The fragment path returned by the most recent successful load(). */
	public static var lastLoadedPath(default, null):String = null;

	public static function normalizeName(name:String):String
	{
		if (name == null) return '';
		var clean:String = StringTools.trim(name).split('\\').join('/');

		while (StringTools.startsWith(clean, './'))
			clean = clean.substr(2);

		// Accept both shader keys and paths passed by stage scripts, for example:
		//   chromatic
		//   visuals/chromatic.frag
		//   assets/preload/shaders/chromatic.frag
		//   mods/MyMod/shaders/stage/chromatic.frag
		var marker:String = '/shaders/';
		var markerIndex:Int = clean.lastIndexOf(marker);
		if (markerIndex >= 0)
			clean = clean.substr(markerIndex + marker.length);
		else if (StringTools.startsWith(clean, 'shaders/'))
			clean = clean.substr('shaders/'.length);

		var lower:String = clean.toLowerCase();
		if (StringTools.endsWith(lower, '.frag') || StringTools.endsWith(lower, '.vert')) clean = clean.substr(0, clean.length - 5);
		return clean;
	}

	#if (!flash && sys)
	public static function load(name:String):Array<String>
	{
		var shaderName:String = normalizeName(name);
		lastSearchPaths = [];
		lastLoadedPath = null;
		if (shaderName.length == 0) return null;

		var folders:Array<String> = [];
		function addFolder(path:String):Void
		{
			if (path == null || path.length == 0) return;
			path = path.split('\\').join('/');
			if (!StringTools.endsWith(path, '/')) path += '/';
			if (!folders.contains(path)) folders.push(path);
		}

		function addShaderRoot(path:String):Void
		{
			if (path == null || path.length == 0) return;
			if (!StringTools.endsWith(path, '/') && !StringTools.endsWith(path, '\\')) path += '/';
			addFolder(path);
			addFolder(path + 'visuals/');
		}

		#if MODS_ALLOWED
		if (Mods.currentModDirectory != null && Mods.currentModDirectory.length > 0)
			addShaderRoot(Paths.mods(Mods.currentModDirectory + '/shaders/'));

		for (mod in Mods.getGlobalMods())
			addShaderRoot(Paths.mods(mod + '/shaders/'));

		addShaderRoot(Paths.mods('shaders/'));

		// Stage shaders can also sit next to the stage .lua/.json files.
		if (Mods.currentModDirectory != null && Mods.currentModDirectory.length > 0)
			addFolder(Paths.mods(Mods.currentModDirectory + '/stages/'));

		for (mod in Mods.getGlobalMods())
			addFolder(Paths.mods(mod + '/stages/'));

		addFolder(Paths.mods('stages/'));
		#end

		// Stage/week-specific assets have priority over the built-in defaults.
		if (Paths.currentLevel != null && Paths.currentLevel != 'shared')
		{
			addShaderRoot(Paths.getFolderPath('shaders/', Paths.currentLevel));
			addFolder(Paths.getFolderPath('stages/', Paths.currentLevel));
		}

		// Psych Engine / legacy mod layouts commonly put built-in stage shaders
		// in assets/preload/shaders. The previous loader skipped this directory.
		addShaderRoot(Paths.getFolderPath('shaders/', 'preload'));

		// Shared defaults are the final fallback.
		addShaderRoot(Paths.getSharedPath('shaders/'));
		addFolder(Paths.getSharedPath('stages/'));

		for (folder in folders)
		{
			var expectedPath:String = folder + shaderName + '.frag';
			lastSearchPaths.push(expectedPath);
			var fragPath:String = findFile(folder, shaderName + '.frag');
			if (fragPath == null) continue;
			var fragment:String = readText(fragPath);
			if (fragment == null || fragment.length == 0) continue;

			// All runtime shader entry points (Lua, PlayState, stage scripts and
			// Visuals Editor) share the same OpenFL GLSL compatibility handling.
			fragment = ShaderCompatibility.prepareFragment(fragment);

			// FlxRuntimeShader supplies its default vertex shader when this is null.
			var vertPath:String = findFile(folder, shaderName + '.vert');
			var vertex:String = vertPath != null ? readText(vertPath) : null;
			if (vertex != null) vertex = ShaderCompatibility.prepareVertex(vertex);
			lastLoadedPath = fragPath;
			return [fragment, vertex];
		}
		return null;
	}

	/** Finds a file on disk, falling back to a case-insensitive name match. */
	static function findFile(folder:String, fileName:String):String
	{
		if (folder == null || folder.length == 0) return null;
		var exact:String = folder + fileName;
		if (FileSystem.exists(exact) && !FileSystem.isDirectory(exact)) return exact;
		if (!FileSystem.exists(folder) || !FileSystem.isDirectory(folder)) return null;
		try
		{
			var wanted:String = fileName.toLowerCase();
			for (entry in FileSystem.readDirectory(folder))
			{
				if (entry.toLowerCase() != wanted) continue;
				var path:String = folder + entry;
				if (!FileSystem.isDirectory(path)) return path;
			}
		}
		catch (e:Dynamic) {}
		return null;
	}

	static function readText(path:String):String
	{
		if (path != null && FileSystem.exists(path) && !FileSystem.isDirectory(path))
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
		if (OpenFlAssets.exists(path, AssetType.TEXT))
		{
			try
			{
				return OpenFlAssets.getText(path);
			}
			catch (e:Dynamic)
			{
				return null;
			}
		}
		return null;
	}
	#else
	public static function load(name:String):Array<String>
		return null;
	#end
}
