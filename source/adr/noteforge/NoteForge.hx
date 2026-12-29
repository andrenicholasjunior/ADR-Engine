package adr.noteforge;

import adr.noteforge.NoteForgeCache;
import adr.noteforge.NoteForgeCache.CacheEntry;
import adr.noteforge.NoteForgeBlock;
import adr.noteforge.NoteForgeBlock.LaneData;
import adr.noteforge.NoteForgeChartLoader;
import adr.noteforge.NoteForgeLanes;
import adr.noteforge.NoteForgeRenderLayer;
import adr.noteforge.NoteForgeNoteSkin;
import adr.noteforge.NoteForgeStore;
import objects.Character;
import backend.Song;

/**
 * NoteForge gameplay coordinator.
 *
 * This class deliberately does not parse chart formats or own the packed
 * storage implementation. Its responsibilities are:
 *  - prepare/cache a chart through NoteForgeChartLoader;
 *  - own the per-song NoteForgeStore and NoteForgeRenderLayer;
 *  - perform manual player judgement and automatic opponent/botplay hits;
 *  - publish chart progress to PlayState and Lua/HScript;
 *  - release every per-song resource exactly once.
 *
 * Public static and instance members used by Song, LoadingState, PlayState,
 * and ChartingState are retained for source compatibility.
 */
class NoteForge
{
	static inline var MAX_EXACT_FLOAT:Float = 9007199254740991.0;
	static inline var CURSOR_KEEP_BEHIND_MS:Float = 3000;
	// Dense botplay charts can hit a row every frame. Limit popup sprite creation
	// by frames so slow frames still skip popup work.
	static inline var POPUP_VISUAL_COOLDOWN_FRAMES:Int = 6;
	static inline var STATS_REFRESH_FRAMES:Int = 6;
	static var SINGS:Array<String> = ['singLEFT', 'singDOWN', 'singUP', 'singRIGHT'];

	/** Most recently selected cache, retained for older integrations. */
	public static var cache:NoteForgeCache;

	/** Editor charts are built from an in-memory song after sectionNotes are stashed. */
	public static var memEntry:CacheEntry = null;
	public static var stash:Array<Array<Dynamic>> = null;
	static var pendingSong:Dynamic = null;
	static var pendingExtra:NoteForgeBuilder->Void = null;
	static var memCache:NoteForgeCache = null;
	static var cachesByPath:Map<String, NoteForgeCache> = new Map<String, NoteForgeCache>();
	#if sys
	static var cacheMutex:sys.thread.Mutex = new sys.thread.Mutex();
	#end

	public var store:NoteForgeStore;
	public var layer:NoteForgeRenderLayer;

	public var chartNotesPassed:Float = 0;
	public var oppChartNotesPassed:Float = 0;
	public var chartNPS:Float = 0;
	public var oppChartNPS:Float = 0;
	public var chartMaxNPS:Float = 0;
	public var oppChartMaxNPS:Float = 0;

	var game:PlayState;
	var statsHud:NoteForgeStatsOverlay;
	var statsTimer:Float = 1;
	var statsFrames:Int = STATS_REFRESH_FRAMES;
	var popupCooldownFrames:Int = 0;
	var playerCursors:Array<NoteForgeLaneCursor> = [];
	var autoCursors:Array<NoteForgeLaneCursor> = [];
	var holdEnd:Array<Float> = [];
	var destroyed:Bool = false;
	var wasBot:Bool = false;

	// Script compatibility objects. Some older mods inspect these fields.
	var luaNotes:Dynamic = {first: 0, written: 0, length: 0, capacity: 0};
	var luaStream:Dynamic = {madeUntil: 0, finished: false};

	// -------------------------------------------------------------------------
	// Chart preparation and cache lifecycle
	// -------------------------------------------------------------------------

	public static function threads():Int
	{
		var configured:Int = 0;
		if (ClientPrefs.data != null) configured = ClientPrefs.data.noteLoadThreads;
		if (configured > 0) return configured > 16 ? 16 : configured;

		#if sys
		var detected:Null<Int> = Std.parseInt(Sys.getEnv('NUMBER_OF_PROCESSORS'));
		if (detected == null || detected < 1) detected = 4;
		return detected > 16 ? 16 : detected;
		#else
		return 1;
		#end
	}

	static inline function normalizePath(path:String):String
		return path == null ? '' : StringTools.replace(StringTools.trim(path), '\\', '/');

	/**
	 * Return the cache belonging to a chart's directory. Keeping a small map
	 * avoids accidentally using the last song's cache when charts are prepared
	 * by a loading worker and then consumed by PlayState.
	 */
	public static function cacheFor(chart:String):NoteForgeCache
	{
		#if sys
		var source:String = chart == null ? '' : normalizePath(NoteForgePackedChart.diskPath(chart));
		if (source.length == 0) source = normalizePath(chart);
		if (source.length == 0) throw 'NoteForge cannot create a cache for an empty chart path';

		var directory:String = haxe.io.Path.directory(source);
		if (directory == null || directory.length == 0) directory = '.';
		ensureDirectory(directory);

		var folderName:String = haxe.io.Path.withoutDirectory(directory);
		if (folderName == null || folderName.length == 0 || folderName == '.') folderName = 'chart';
		var cachePath:String = normalizePath(haxe.io.Path.join([directory, folderName + '.nfcache']));
		// Song loading can prepare a chart on a worker while PlayState asks for
		// the same cache on the main thread. Protect the shared path map.
		cacheMutex.acquire();
		var found:NoteForgeCache = cachesByPath.get(cachePath);
		if (found == null)
		{
			try
			{
				found = new NoteForgeCache(cachePath);
				cachesByPath.set(cachePath, found);
			}
			catch (error:Dynamic)
			{
				cacheMutex.release();
				throw error;
			}
		}
		cacheMutex.release();
		cache = found;
		return found;
		#else
		throw 'NoteForge disk caches require a sys-capable target';
		#end
	}

	#if sys
	static function ensureDirectory(path:String):Void
	{
		if (path == null || path.length == 0 || path == '.' || sys.FileSystem.exists(path)) return;
		var parent:String = haxe.io.Path.directory(path);
		if (parent != null && parent.length > 0 && parent != path) ensureDirectory(parent);
		try
		{
			sys.FileSystem.createDirectory(path);
		}
		catch (error:Dynamic)
		{
			if (!sys.FileSystem.exists(path)) throw error;
		}
	}
	#end

	static function prepareWith(cacheFile:NoteForgeCache, path:String):CacheEntry
	{
		var file:String = normalizePath(path);
		if (file.length == 0) throw 'NoteForge received an empty chart path';

		var files:Array<String> = ClientPrefs.data != null && ClientPrefs.data.jsonStreaming
			? NoteForgeChartLoader.splitFiles(file)
			: [file];
		if (files == null || files.length == 0) files = [file];

		var key:String = haxe.io.Path.withoutDirectory(file).toLowerCase();
		if (files.length > 1) key += '|layered';
		// Overlap removal changes the stored row layout; keep a separate
		// cache entry for each active millisecond window.
		var overlapKey:Int = ClientPrefs.data != null ? Std.int(Math.max(0, Math.min(100, ClientPrefs.data.noteOverlapMs))) : 0;
		if (overlapKey > 0) key += '|ov' + overlapKey;
		var entry:CacheEntry = NoteForgeChartLoader.entryFor(cacheFile, key, files, threads());
		if (entry == null) throw 'NoteForge could not prepare chart: ' + file;
		return entry;
	}

	/** Build or retrieve the disk cache for a chart. Safe to call from LoadingState's worker. */
	public static function prepare(path:String):CacheEntry
	{
		var cacheFile:NoteForgeCache = cacheFor(path);
		return prepareWith(cacheFile, path);
	}

	/**
	 * Take section note arrays from an editor song without expanding or copying
	 * every row. The original arrays are retained in `stash` and restored by
	 * giveBack() when the standard chart editor needs them again.
	 */
	public static function fromEditor(song:Dynamic, ?more:NoteForgeBuilder->Void):Void
	{
		if (song == null) throw 'NoteForge.fromEditor received a null song';
		if (pendingSong != null) throw 'NoteForge already has an editor chart waiting to be built';

		var sections:Array<Dynamic> = cast Reflect.field(song, 'notes');
		if (sections == null) sections = [];
		var saved:Array<Array<Dynamic>> = [];
		for (section in sections)
		{
			if (section == null)
			{
				saved.push(null);
				continue;
			}
			var rows:Array<Dynamic> = cast Reflect.field(section, 'sectionNotes');
			saved.push(rows);
			Reflect.setField(section, 'sectionNotes', []);
		}

		stash = saved;
		pendingSong = song;
		pendingExtra = more;
		memEntry = null;
		memCache = null;
	}

	public static inline function hasPending():Bool
		return pendingSong != null;

	/** Build the editor's stashed chart on LoadingState's background thread. */
	public static function buildPending():Void
	{
		var song:Dynamic = pendingSong;
		if (song == null) return;

		// Detach the pending work before building so a second caller cannot build
		// the same chart twice. Keep `stash` alive for ChartingState/giveBack().
		var saved:Array<Array<Dynamic>> = stash;
		var extra:NoteForgeBuilder->Void = pendingExtra;
		pendingSong = null;
		pendingExtra = null;
		memEntry = null;
		memCache = null;

		try
		{
			var path:String = normalizePath(Song.chartPath);
			if (path.length == 0)
			{
				var songName:Dynamic = Reflect.field(song, 'song');
				path = Paths.getSharedPath('data/' + Paths.formatToSongPath(songName == null ? 'editor-chart' : Std.string(songName)) + '/chart.json');
			}

			var cacheFile:NoteForgeCache = cacheFor(path);
			var result:NoteForgeJsonReader.ChartResult = NoteForgeChartLoader.fromSong(song, saved, extra);
			if (result.meta.customTypes)
				throw 'custom note types require the standard Note renderer';

			NoteForgeChartLoader.status = 'making cache';
			var stamp:String = Std.string(Date.now().getTime());
			var entry:CacheEntry = cacheFile.store('editor-chart', stamp, result.meta, result.builder, threads());
			if (entry == null) throw 'NoteForge could not cache the editor chart';
			memCache = cacheFile;
			memEntry = entry;
			NoteForgeChartLoader.status = null;
		}
		catch (error:Dynamic)
		{
			NoteForgeChartLoader.status = null;
			throw error;
		}
	}

	/** Restore stashed editor rows, or clear all pending in-memory chart state. */
	public static function giveBack(song:Dynamic):Void
	{
		if (stash != null && song != null)
		{
			var sections:Array<Dynamic> = cast Reflect.field(song, 'notes');
			if (sections != null)
			{
				var limit:Int = sections.length < stash.length ? sections.length : stash.length;
				for (i in 0...limit)
					if (sections[i] != null) Reflect.setField(sections[i], 'sectionNotes', stash[i] == null ? [] : stash[i]);
			}
		}

		stash = null;
		pendingSong = null;
		pendingExtra = null;
		memEntry = null;
		memCache = null;
	}

	// -------------------------------------------------------------------------
	// Instance construction and render setup
	// -------------------------------------------------------------------------

	public function new(game:PlayState, path:String)
	{
		if (game == null) throw 'NoteForge requires an active PlayState';
		this.game = game;

		var entry:CacheEntry = null;
		var activeCache:NoteForgeCache = null;
		if (path == null)
		{
			entry = memEntry;
			activeCache = memCache != null ? memCache : cache;
		}
		else
		{
			activeCache = cacheFor(path);
			entry = prepareWith(activeCache, path);
		}
		if (entry == null) throw 'NoteForge has no prepared chart to play';
		if (activeCache == null) throw 'NoteForge has no cache attached to the prepared chart';
		if (entry.keys != 4) throw 'NoteForge currently supports 4-key charts only';

		try
		{
			var speed:Float = PlayState.SONG != null ? PlayState.SONG.speed : 1;
			switch (ClientPrefs.getGameplaySetting('scrolltype'))
			{
				case 'multiplicative': speed *= ClientPrefs.getGameplaySetting('scrollspeed');
				case 'constant': speed = ClientPrefs.getGameplaySetting('scrollspeed');
			}

			store = new NoteForgeStore(activeCache, entry, densityWindowFor(speed));
			configureStore(Conductor.songPosition);
			configureRenderLayer();
			initializeCursors();
			wasBot = game.cpuControlled;
			game.maxScore = safeScoreTotal(store.chartNoteCount);
			game.opponentScore = 0;
			createStatsOverlay();

			// The editor-generated entry is single-use. `stash` is intentionally
			// retained until ChartingState or the fallback path calls giveBack().
			if (path == null)
			{
				memEntry = null;
				memCache = null;
			}
		}
		catch (error:Dynamic)
		{
			cleanupPartialConstruction();
			throw error;
		}
	}

	static function safeScoreTotal(notes:Float):Float
	{
		if (Math.isNaN(notes) || notes <= 0) return 0;
		if (notes == Math.POSITIVE_INFINITY) return MAX_EXACT_FLOAT;
		return Math.min(MAX_EXACT_FLOAT, notes * 350);
	}

	static function densityWindowFor(speed:Float):Float
	{
		// Explicit overlap removal controls row spacing; do not merge rows a
		// second time by pixels while it is active.
		if (ClientPrefs.data != null && ClientPrefs.data.noteOverlapMs > 0) return 0;
		var pixels:Float = ClientPrefs.data != null ? ClientPrefs.data.noteForgeDensityPx : 0;
		var pxPerMs:Float = Math.abs(speed) * 0.45;
		return pxPerMs > 0.0001 ? Math.max(0, pixels) / pxPerMs : 0;
	}

	function configureStore(startTime:Float):Void
	{
		var mode:String = ClientPrefs.data.noteStreamMode;
		if (!store.blocksReady() || mode == 'On' || (mode == 'Auto' && store.entry.blocks.length > 1))
		{
			var ahead:Float = Math.max(3, ClientPrefs.data.noteStreamAhead) * 1000;
			store.startStream(Math.max(0, startTime), ahead);
		}
		else store.loadAll();
	}

	function configureRenderLayer():Void
	{
		var down:Bool = ClientPrefs.data.downScroll;
		var middle:Bool = ClientPrefs.data.middleScroll;
		var splashes:Bool = ClientPrefs.data.splashAlpha > 0;
		var keys:Int = store.keys;

		layer = new NoteForgeRenderLayer(store, new NoteForgeNoteSkin(keys, splashes));
		for (side in 0...2)
			for (lane in 0...keys)
				layer.strumX.push(NoteForgeLanes.strumX(keys, lane, side, middle));

		layer.downscroll = down;
		layer.strumY = down ? FlxG.height - 150 : 50;
		layer.farY = down ? 0 : FlxG.height;
		layer.nearY = down ? FlxG.height : 0;
		layer.pxPerMs = Math.max(0.001, Math.abs(game.songSpeed) * 0.45);
		layer.skipPx = Math.max(0, ClientPrefs.data.noteDrawSkip);
		layer.overlapMs = ClientPrefs.data != null ? Math.max(0, Math.min(100, ClientPrefs.data.noteOverlapMs)) : 0;
		layer.denseOptimizer = ClientPrefs.data.noteForgeDenseOptimizer && layer.overlapMs <= 0;
		layer.overlapCull = ClientPrefs.data.noteOverlapCulling;
		layer.smooth = ClientPrefs.data.antialiasing;
		layer.showOpponent = ClientPrefs.data.opponentStrums;
		layer.setOpponentAlpha(middle ? 0.35 : 1);
		layer.stepMs = Conductor.stepCrochet;
		layer.splashPlayer = splashes;
		layer.splashOpp = splashes;
		layer.gpuRendering = ClientPrefs.data.gpuRendering;
		layer.cameras = [game.camHUD];

		if (game.noteGroup == null) throw 'PlayState noteGroup is not initialized';
		game.noteGroup.add(layer);
		// The GPU path uses a RenderEvent sprite inside camHUD.
		// If the GPU can not be attached, keep the CPU note path active.
		if (layer.gpuRendering && !layer.attachGpu(game.camHUD)) {
			layer.gpuRendering = false;
		}
	}

	function initializeCursors():Void
	{
		for (lane in 0...store.laneCount)
		{
			playerCursors.push(new NoteForgeLaneCursor());
			autoCursors.push(new NoteForgeLaneCursor());
			holdEnd.push(Math.NEGATIVE_INFINITY);
		}
	}

	function createStatsOverlay():Void
	{
		if (!ClientPrefs.data.showNoteStats && ClientPrefs.data.noteOverlapMs <= 0) return;
		statsHud = new NoteForgeStatsOverlay();
		// Same clean overlay camera as the top HUD panels, above the note layer.
		statsHud.cameras = [game.camOverlay != null ? game.camOverlay : game.camHUD];
		game.add(statsHud);
	}

	function cleanupPartialConstruction():Void
	{
		if (statsHud != null)
		{
			try
			{
				if (game != null) game.remove(statsHud, true);
			}
			catch (error:Dynamic) {}
			try { statsHud.destroy(); } catch (error:Dynamic) {}
			statsHud = null;
		}
		if (layer != null)
		{
			try
			{
				if (game != null && game.noteGroup != null) game.noteGroup.remove(layer, true);
			}
			catch (error:Dynamic) {}
			try { layer.destroy(); } catch (error:Dynamic) {}
			layer = null;
		}
		if (store != null)
		{
			try { store.dispose(); } catch (error:Dynamic) {}
			store = null;
		}
	}

	// -------------------------------------------------------------------------
	// Lane cursors
	// -------------------------------------------------------------------------

	/** Return the loaded data block containing the cursor's next entry. */
	function cursorLane(cursor:NoteForgeLaneCursor, lane:Int):LaneData
	{
		if (cursor == null || store == null || lane < 0 || lane >= store.laneCount) return null;
		var blocks:Array<NoteForgeBlock> = store.blocks;
		while (cursor.block < blocks.length)
		{
			var block:NoteForgeBlock = blocks[cursor.block];
			// A streamed block may not be decoded yet. Do not advance past it;
			// the next frame can retry after the stream worker makes it available.
			if (block.lanes == null)
			{
				// NoteForgeStore intentionally evicts decoded blocks several seconds
				// behind playback. A cursor must step over those stale blocks, or it
				// would remain stuck on a null lane forever after the first eviction.
				if (block.endMs < store.songTime - CURSOR_KEEP_BEHIND_MS)
				{
					cursor.block++;
					cursor.index = 0;
					cursor.needsSeek = false;
					continue;
				}
				return null; // a future/current stream block is still being decoded
			}
			if (lane >= block.lanes.length) return null;
			var data:LaneData = block.lanes[lane];
			if (data == null)
			{
				cursor.block++;
				cursor.index = 0;
				continue;
			}

			if (cursor.needsSeek)
			{
				cursor.index = data.lowerBound(cursor.seekTime);
				cursor.needsSeek = false;
				cursor.seekTime = Math.NEGATIVE_INFINITY;
			}

			if (cursor.index < data.n) return data;
			cursor.block++;
			cursor.index = 0;
		}
		return null;
	}


	function cursorAdvance(cursor:NoteForgeLaneCursor):Void
		if (cursor != null) cursor.index++;

	function seekCursor(cursor:NoteForgeLaneCursor, lane:Int, time:Float):Void
	{
		if (cursor == null) return;
		if (store.blocks.length == 0)
		{
			cursor.block = 0;
			cursor.index = 0;
			cursor.seekTime = Math.NEGATIVE_INFINITY;
			cursor.needsSeek = false;
			return;
		}
		cursor.block = store.blockAt(time);
		if (cursor.block < 0) cursor.block = 0;
		if (cursor.block >= store.blocks.length) cursor.block = store.blocks.length - 1;
		cursor.index = 0;
		cursor.seekTime = time;
		cursor.needsSeek = true;
	}

	function seekPlayerSide(time:Float):Void
	{
		for (lane in store.keys...store.laneCount)
		{
			seekCursor(playerCursors[lane], lane, time);
			seekCursor(autoCursors[lane], lane, time);
			holdEnd[lane] = Math.NEGATIVE_INFINITY;
			layer.hitLen[lane] = 0;
			layer.pressed[lane] = false;
		}
	}

	// -------------------------------------------------------------------------
	// Gameplay update and input judgement
	// -------------------------------------------------------------------------

	public function update(elapsed:Float, time:Float):Void
	{
		if (destroyed || game == null || store == null || layer == null) return;
		if (Math.isNaN(time) || time == Math.POSITIVE_INFINITY || time == Math.NEGATIVE_INFINITY) return;

		store.songTime = time;
		if (popupCooldownFrames > 0) popupCooldownFrames--;
		var bot:Bool = game.cpuControlled;
		if (bot != wasBot)
		{
			wasBot = bot;
			// When switching control mode, do not replay notes that already passed.
			seekPlayerSide(time);
			if (!bot) game.updateScore(false, false);
		}

		layer.manual = !bot;
		if (bot)
		{
			// Botplay still advances the visual cutoff, but the judgement cursors
			// remain independent so they do not get reset on every frame.
			layer.skipBefore = time;
		}
		else if (!game.endingSong)
		{
			processManualInput(elapsed, time);
		}

		var pxPerMs:Float = Math.max(0.001, Math.abs(game.songSpeed) * 0.45);
		layer.pxPerMs = pxPerMs;
		store.densityWindowMs = densityWindowFor(game.songSpeed);
		layer.stepMs = Conductor.stepCrochet;
		layer.render(time);

		var opponentHeadHit:Bool = processAutomaticHits(time, bot);
		statsTimer += elapsed;
		statsFrames++;
		if (statsFrames >= STATS_REFRESH_FRAMES) {
			statsFrames = 0;
			statsTimer = 0;
			refreshStats(time, true);
		}
		if (game.pendingCombinedCountPopup) game.popUpCombinedCountNumber();
		else if (opponentHeadHit && popupCooldownFrames == 0) {
			popupCooldownFrames = POPUP_VISUAL_COOLDOWN_FRAMES;
			game.pendingCombinedCountPopup = true;
			game.popUpCombinedCountNumber();
		}
	}

	function processManualInput(elapsed:Float, time:Float):Void
	{
		var keys:Int = store.keys;
		var late:Float = time - Conductor.safeZoneOffset;
		var bindings:Array<String> = @:privateAccess game.keysArray;

		for (key in 0...keys)
		{
			var lane:Int = keys + key;
			var down:Bool = key < bindings.length && Controls.instance.pressed(bindings[key]);
			layer.pressed[lane] = down;

			if (holdEnd[lane] > time)
			{
				if (down)
				{
					if (game.boyfriend != null) game.boyfriend.holdTimer = 0;
					game.health += 0.023 * game.healthGain * elapsed * 1000 * game.playbackRate / Math.max(1, Conductor.stepCrochet);
				}
				else
				{
					if (holdEnd[lane] - time > Conductor.stepCrochet) miss(key, 1);
					holdEnd[lane] = Math.NEGATIVE_INFINITY;
					layer.hitLen[lane] = 0;
				}
			}

			// Skip every overdue row in one binary-search operation per loaded
			// block. This avoids a per-note loop on extremely dense missed sections.
			var missed:Float = 0;
			while (true)
			{
				var cursor:NoteForgeLaneCursor = playerCursors[lane];
				var data:LaneData = cursorLane(cursor, lane);
				if (data == null) break;
				var noteTime:Float = data.times[cursor.index];
				if (!(noteTime < late)) break;
				var next:Int = data.lowerBound(late);
				if (next <= cursor.index) break;
				// `cum` stores logical note multiplicities. Count those rather than
				// the compacted render rows, or packed patterns under-report misses.
				missed += data.notesBefore(next) - data.notesBefore(cursor.index);
				cursor.index = next;
			}
			if (missed > 0) miss(key, missed);
		}
	}

	/**
	 * Advance the automatic-side cursors using binary searches. The renderer
	 * stores one row per unique lane/time pair, so a dense frame can be consumed
	 * without looping once for every logical note. One animation/script callback
	 * is emitted for the newest head per lane per frame, matching the previous
	 * NoteForge behavior while ensuring the cursor never replays stale rows.
	 */
	function processAutomaticHits(time:Float, bot:Bool):Bool
	{
		var opponentHeadHit:Bool = false;
		var activeLaneCount:Int = bot ? store.laneCount : store.keys;
		// On dense botplay charts several lanes can hit in the same frame. Only
		// the first player hit builds popup sprites; the other hits still score.
		var popupVisualUsed:Bool = false;

		for (lane in 0...activeLaneCount)
		{
			var cursor:NoteForgeLaneCursor = autoCursors[lane];
			var newestHit:Float = Math.NEGATIVE_INFINITY;
			var foundHead:Bool = false;

			// Consume every loaded row that has reached this timestamp. A stream
			// block that is not ready leaves the cursor in place for the next frame.
			while (true)
			{
				var data:LaneData = cursorLane(cursor, lane);
				if (data == null) break;
				var end:Int = data.lowerBound(time + 0.0001);
				if (end <= cursor.index) break;
				newestHit = data.times[end - 1];
				foundHead = true;
				cursor.index = end;
			}

			if (foundHead)
			{
				var isOpponent:Bool = lane < store.keys;
				if (isOpponent)
				{
					opponentHeadHit = true;
					@:privateAccess game.recordNoteCount(true);
					if (game.popupNoteCount < MAX_EXACT_FLOAT) game.popupNoteCount++;
				}

				var character:Character = isOpponent ? game.dad : game.boyfriend;
				if (character != null)
				{
					character.playAnim(SINGS[lane % store.keys % SINGS.length], true);
					character.holdTimer = 0;
				}

				if (bot && !isOpponent)
				{
					if (game.combo < MAX_EXACT_FLOAT) game.combo++;
					var suppressVisual:Bool = popupVisualUsed || popupCooldownFrames > 0;
					popupVisualUsed = true;
					if (!suppressVisual) popupCooldownFrames = POPUP_VISUAL_COOLDOWN_FRAMES;
					var rating:backend.Rating = @:privateAccess game.popUpScore(null,
						Math.abs(newestHit - time + ClientPrefs.data.ratingOffset), suppressVisual);
					if (rating != null && rating.noteSplash) layer.splashT[lane] = newestHit;
				}

				@:privateAccess game.strumPlayAnim(isOpponent, lane % store.keys,
					Conductor.stepCrochet * 1.25 / 1000 / Math.max(0.001, game.playbackRate));
				game.callOnScripts(isOpponent ? 'opponentNoteHit' : 'goodNoteHit', [-1, lane % store.keys, '', false]);
			}

			// Keep sustain characters held even on frames with no new note head.
			var previous:Float = store.lastBefore(lane, time);
			var previousLength:Float = store.lastLen;
			if (previousLength > 0 && previous + previousLength > time)
			{
				var holding:Character = lane < store.keys ? game.dad : game.boyfriend;
				if (holding != null) holding.holdTimer = 0;
			}
		}
		return opponentHeadHit;
	}

	public function press(key:Int, position:Float):Bool
	{
		if (destroyed || game == null || store == null || layer == null) return false;
		if (key < 0 || key >= store.keys) return false;
		if (game.strumsBlocked == null || key >= game.strumsBlocked.length || game.strumsBlocked[key] == true) return false;

		var lane:Int = store.keys + key;
		var cursor:NoteForgeLaneCursor = playerCursors[lane];
		var data:LaneData = cursorLane(cursor, lane);
		if (data == null || cursor.index >= data.n) return false;
		var noteTime:Float = data.times[cursor.index];
		layer.pressT[lane] = position;
		if (Math.abs(noteTime - position) > Conductor.safeZoneOffset) return false;

		var length:Float = data.lens != null ? data.lens[cursor.index] : 0;
		cursorAdvance(cursor);
		layer.hits[lane].push(noteTime);
		layer.hitT[lane] = position;
		layer.hitLen[lane] = length > 0 ? noteTime + length - position : 0;
		holdEnd[lane] = length > 0 ? noteTime + length : Math.NEGATIVE_INFINITY;

		if (game.combo < MAX_EXACT_FLOAT) game.combo++;
		var rating:backend.Rating = @:privateAccess game.popUpScore(null,
			Math.abs(noteTime - position + ClientPrefs.data.ratingOffset));
		if (rating != null && rating.noteSplash) layer.splashT[lane] = position;
		game.health += 0.023 * game.healthGain;

		var character:Character = game.boyfriend;
		if (character != null)
		{
			character.playAnim(SINGS[key % SINGS.length], true);
			character.holdTimer = 0;
		}
		game.callOnScripts('goodNoteHit', [-1, key, '', false]);
		return true;
	}

	function miss(key:Int, count:Float):Void
	{
		if (count <= 0 || game == null) return;
		if (game.instakillOnMiss)
		{
			if (game.vocals != null) game.vocals.volume = 0;
			if (game.opponentVocals != null) game.opponentVocals.volume = 0;
			@:privateAccess game.doDeathCheck(true);
		}

		var previousCombo:Float = game.combo;
		game.combo = 0;
		game.health -= 0.1 * count * game.healthLoss;
		game.songScore -= 10 * count;
		game.songMisses += count;
		game.totalPlayed += count;
		game.RecalculateRating(true);

		var character:Character = game.boyfriend;
		if (character != null && character.hasMissAnimations)
		{
			character.playAnim(SINGS[key % SINGS.length] + 'miss', true);
			if (previousCombo > 5 && game.gf != null && game.gf.hasAnimation('sad'))
			{
				game.gf.playAnim('sad');
				game.gf.specialAnim = true;
			}
		}
		if (game.vocals != null) game.vocals.volume = 0;
		game.callOnScripts('noteMiss', [-1, key, '', false]);
	}

	/** Seek every gameplay cursor and hide manual notes before the target time. */
	public function skipTo(time:Float):Void
	{
		if (destroyed || store == null || layer == null) return;
		if (Math.isNaN(time) || time == Math.POSITIVE_INFINITY || time == Math.NEGATIVE_INFINITY) return;
		layer.skipBefore = time;
		store.songTime = time;
		for (lane in 0...store.laneCount)
		{
			seekCursor(playerCursors[lane], lane, time);
			seekCursor(autoCursors[lane], lane, time);
			holdEnd[lane] = Math.NEGATIVE_INFINITY;
			layer.hitLen[lane] = 0;
			layer.pressed[lane] = false;
		}
	}

	// -------------------------------------------------------------------------
	// Stats and script compatibility
	// -------------------------------------------------------------------------

	function refreshStats(time:Float, refreshOverlay:Bool = true):Void
	{
		if (destroyed || game == null || store == null || layer == null) return;
		game.maxScore = safeScoreTotal(store.chartNoteCount);

		chartNotesPassed = store.passed(time, NoteForgeStore.PLAYER);
		oppChartNotesPassed = store.passed(time, NoteForgeStore.OPP);
		game.opponentScore = oppChartNotesPassed * 350;
		chartNPS = chartNotesPassed - store.passed(time - 1000, NoteForgeStore.PLAYER);
		oppChartNPS = oppChartNotesPassed - store.passed(time - 1000, NoteForgeStore.OPP);
		if (chartNPS > chartMaxNPS) chartMaxNPS = chartNPS;
		if (oppChartNPS > oppChartMaxNPS) oppChartMaxNPS = oppChartNPS;

		if (!ClientPrefs.data.disableScriptVariableSync)
		{
			game.setOnScripts('chartNotesPassed', chartNotesPassed);
			game.setOnScripts('oppChartNotesPassed', oppChartNotesPassed);
			game.setOnScripts('chartNPS', chartNPS);
			game.setOnScripts('oppChartNPS', oppChartNPS);
			game.setOnScripts('chartMaxNPS', chartMaxNPS);
			game.setOnScripts('oppChartMaxNPS', oppChartMaxNPS);
			game.setOnScripts('chartNotesLoaded', store.chartNotesLoaded);
			updateLuaVariables();
		}

		game.setChartNoteStats(chartNotesPassed, oppChartNotesPassed,
			store.totals[NoteForgeStore.PLAYER], store.totals[NoteForgeStore.OPP], chartNPS, oppChartNPS);
		if (refreshOverlay) updateStatsOverlay();
	}

	function updateStatsOverlay():Void
	{
		if (statsHud == null || store == null || layer == null) return;
		var streamText:String = null;
		if (store.streaming)
		{
			streamText = store.streamError != null ? 'stopped: ' + store.streamError
				: store.streamFinished ? 'all ahead ready' : 'ready until ' + Math.round(store.streamMadeUntil / 1000) + 's';
		}
		statsHud.updateStats(store.chartNoteCount, store.chartRemovedNotes, store.chartKeptNotes, streamText);
	}

	function updateLuaVariables():Void
	{
		if (game == null || game.variables == null || store == null || layer == null) return;
		luaNotes.written = luaNotes.length = store.chartNotesLoaded;
		luaNotes.capacity = store.chartNoteCount;
		luaStream.madeUntil = store.streamMadeUntil;
		luaStream.finished = store.streamFinished;
		game.variables.set('amountOfRenderedNotes', layer.drawnNotes);
		game.variables.set('skippedCount', layer.skippedNotes);
		game.variables.set('maxRenderedNotes', layer.maxDrawn);
		game.variables.set('maxSkipped', layer.maxSkipped);
		game.variables.set('compactedCount', layer.compactedNotes);
		// Older Lua/HScript projects still use the previous optimization names.
		game.variables.set('mergedCount', layer.compactedNotes);
		game.variables.set('maxCompacted', layer.maxCompacted);
		game.variables.set('maxMerged', layer.maxCompacted);
	}

	public function setupVars():Void
	{
		if (destroyed || game == null || store == null || layer == null || game.variables == null) return;
		game.variables.set('chartNotes', luaNotes);
		game.variables.set('chartStream', luaStream);
		game.variables.set('ffmpegMode', false);
		updateLuaVariables();
		game.setOnScripts('chartTotalNotes', store.totals[NoteForgeStore.PLAYER]);
		game.setOnScripts('oppChartTotalNotes', store.totals[NoteForgeStore.OPP]);
		game.setOnScripts('chartNoteCount', store.chartNoteCount);
		game.setOnScripts('chartStreaming', store.streaming);
		game.setOnScripts('keyCount', store.keys);
	}

	static function formatCount(value:Float):String
	{
		var whole:String = Std.string(Math.ffloor(Math.max(0, value)));
		var result:String = '';
		var group:Int = 0;
		var index:Int = whole.length;
		while (index > 0)
		{
			index--;
			result = whole.charAt(index) + result;
			group++;
			if (group % 3 == 0 && index > 0) result = ',' + result;
		}
		return result;
	}

	// -------------------------------------------------------------------------
	// Destruction
	// -------------------------------------------------------------------------

	function cleanup():Void
	{
		if (statsHud != null)
		{
			try
			{
				if (game != null) game.remove(statsHud, true);
			}
			catch (error:Dynamic) {}
			try { statsHud.destroy(); } catch (error:Dynamic) {}
			statsHud = null;
		}

		if (layer != null)
		{
			try
			{
				if (game != null && game.noteGroup != null) game.noteGroup.remove(layer, true);
			}
			catch (error:Dynamic) {}
			try { layer.destroy(); } catch (error:Dynamic) {}
			layer = null;
		}

		if (store != null)
		{
			try { store.dispose(); } catch (error:Dynamic) {}
			store = null;
		}
	}

	public function destroy():Void
	{
		if (destroyed) return;
		destroyed = true;
		cleanup();
		game = null;
		playerCursors = [];
		autoCursors = [];
		holdEnd = [];
	}
}

/** Per-lane position in the block store. A seek is resolved when its block is decoded. */
private class NoteForgeLaneCursor
{
	public var block:Int = 0;
	public var index:Int = 0;
	public var seekTime:Float = Math.NEGATIVE_INFINITY;
	public var needsSeek:Bool = false;

	public function new() {}
}
