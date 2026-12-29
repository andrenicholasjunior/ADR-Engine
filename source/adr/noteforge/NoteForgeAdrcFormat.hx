package adr.noteforge;

import haxe.io.Bytes;
import haxe.Json;
import sys.FileSystem;
import sys.io.File;
import adr.noteforge.NoteForgeBuilder;
import adr.noteforge.NoteForgeBuilder.BuilderLane;
import adr.noteforge.NoteForgeChartMeta;
import adr.noteforge.NoteForgeNativeBridge;
import adr.noteforge.NoteForgePackedChart.ZipReader;
import adr.noteforge.NoteForgePackedChart.ZipEntry;

/**
 * Readers for the Rust Editor chart containers:
 *  - .adrc    zip bundle (Stuff.json / Sections.json / Notes.json)
 *  - .adrcbin ADRCBIN1 header + JSON metadata + zstd FNFEBIN5 payload
 *  - .adrcx   ADRCX001 chunk table (META / SECT / NOTE zstd chunks)
 *
 * The note payload is always FNFEBIN5, which NoteForgeBinZstReader parses
 * straight into a NoteForgeBuilder.
 */
class NoteForgeAdrcFormat
{
	static inline var MAX_TOTAL_NOTES:Float = 9007199254740991.0;
	static inline var BATCHES_PER_ROW:Int = 64;
	static inline var MAX_PATTERN_ROWS:Int = 4096;
	static inline var MAX_SECTIONS:Int = 100000;
	static inline var MAX_PATTERNS:Int = 100000;

	public static inline function isAdrcPath(path:String):Bool
		return path != null && StringTools.endsWith(path.toLowerCase(), '.adrc');

	public static inline function isAdrcBinPath(path:String):Bool
		return path != null && StringTools.endsWith(path.toLowerCase(), '.adrcbin');

	public static inline function isAdrcXPath(path:String):Bool
		return path != null && StringTools.endsWith(path.toLowerCase(), '.adrcx');

	public static function isFormatPath(path:String):Bool
		return isAdrcPath(path) || isAdrcBinPath(path) || isAdrcXPath(path);

	public static function isFormatExtension(ext:String):Bool
	{
		if (ext == null) return false;
		var lower:String = ext.toLowerCase();
		return lower == '.adrc' || lower == '.adrcbin' || lower == '.adrcx';
	}

	public static function isFormatFile(name:String):Bool
		return isFormatPath(name);

	/** Find a format chart by song/folder name inside the project formats folder. */
	public static function findInFormats(folder:String, song:String, extension:String):String
	{
		if (extension == null || !isFormatExtension(extension)) return null;
		try
		{
			var targets:Array<String> = [];
			var lowerExt:String = extension.toLowerCase();
			if (song != null && song.length > 0) targets.push(song.toLowerCase() + lowerExt);
			if (folder != null && folder.length > 0)
			{
				targets.push(folder.toLowerCase() + lowerExt);
				if (folder.toLowerCase() != (song == null ? '' : song.toLowerCase()))
					targets.push(folder.toLowerCase() + '/' + (song == null ? '' : song.toLowerCase()) + lowerExt);
			}
			var roots:Array<String> = [];
			roots.push('formats');
			var cwd:String = null;
			try cwd = Sys.getCwd() catch (e:Dynamic) {}
			if (cwd != null && cwd.length > 0) roots.push(cwd.split('\\').join('/') + '/formats');
			var program:String = null;
			try program = Sys.programPath() catch (e:Dynamic) {}
			if (program != null && program.length > 0)
			{
				var exeDir:String = haxe.io.Path.directory(program.split('\\').join('/'));
				if (exeDir.length > 0)
				{
					roots.push(exeDir + '/formats');
					roots.push(exeDir + '/../formats');
					roots.push(exeDir + '/../../formats');
					roots.push(exeDir + '/../../../formats');
				}
			}
			for (root in roots)
			{
				var found:String = findCaseInsensitive(root, targets);
				if (found != null) return found;
			}
		}
		catch (e:Dynamic) {}
		return null;
	}

	static function findCaseInsensitive(dir:String, targets:Array<String>):String
	{
		if (dir == null || dir.length == 0 || !FileSystem.exists(dir) || !FileSystem.isDirectory(dir)) return null;
		var names:Array<String> = null;
		try names = FileSystem.readDirectory(dir) catch (e:Dynamic) return null;
		for (n in names)
		{
			var lower:String = n.toLowerCase();
			if (targets.contains(lower))
			{
				var p:String = dir + '/' + n;
				if (FileSystem.exists(p) && !FileSystem.isDirectory(p)) return p;
			}
			if (lower.indexOf('/') == -1)
			{
				for (t in targets)
				{
					if (t.indexOf('/') == lower.length + 1 && t.startsWith(lower + '/'))
					{
						var rest:String = t.substr(lower.length + 1);
						var sub:String = dir + '/' + n;
						if (FileSystem.exists(sub) && FileSystem.isDirectory(sub))
						{
							var subNames:Array<String> = null;
							try subNames = FileSystem.readDirectory(sub) catch (e:Dynamic) continue;
							for (sn in subNames)
								if (sn.toLowerCase() == rest)
								{
									var sp:String = sub + '/' + sn;
									if (FileSystem.exists(sp) && !FileSystem.isDirectory(sp)) return sp;
								}
						}
					}
				}
			}
		}
		return null;
	}

	public static function load(path:String, ?onProgress:Float->Void):NoteForgeJsonReader.ChartResult
	{
		var lower:String = path.toLowerCase();
		if (isAdrcBinPath(lower)) return loadAdrcBin(path, onProgress);
		if (isAdrcXPath(lower)) return loadAdrcX(path, onProgress);
		if (isAdrcPath(lower)) return loadAdrcZip(path, onProgress);
		throw 'Unsupported ADRC chart: ' + path;
	}

	// -------------------------------------------------------------------------
	// .adrc zip bundle
	// -------------------------------------------------------------------------

	static function zipEntryOf(zip:ZipReader, name:String):ZipEntry
	{
		var direct:ZipEntry = zip.get(name);
		if (direct != null) return direct;
		var want:String = name.toLowerCase();
		for (e in zip.entries)
			if (e.name.toLowerCase() == want) return e;
		return null;
	}

	static function loadAdrcZip(path:String, ?onProgress:Float->Void):NoteForgeJsonReader.ChartResult
	{
		var zip:ZipReader = new ZipReader(NoteForgePackedChart.diskPath(path));
		try
		{
			var stuffEntry:ZipEntry = zipEntryOf(zip, 'Stuff.json');
			var notesEntry:ZipEntry = zipEntryOf(zip, 'Notes.json');
			var sectionsEntry:ZipEntry = zipEntryOf(zip, 'Sections.json');
			if (stuffEntry == null) throw 'ADRC bundle has no Stuff.json: ' + path;
			if (notesEntry == null) throw 'ADRC bundle has no Notes.json: ' + path;

			var stuff:Dynamic = haxe.Json.parse(zip.readEntry(stuffEntry).toString());
			var song:Dynamic = stuff != null && stuff.song != null && Reflect.isObject(stuff.song) ? stuff.song : stuff;
			if (song == null) throw 'ADRC bundle has empty Stuff.json: ' + path;

			var sectionsRoot:Dynamic = sectionsEntry != null ? haxe.Json.parse(zip.readEntry(sectionsEntry).toString()) : null;
			var notesRoot:Dynamic = haxe.Json.parse(zip.readEntry(notesEntry).toString());

			var meta:NoteForgeChartMeta = new NoteForgeChartMeta();
			meta.format = 'ADRC v1';
			meta.song = song.song != null ? Std.string(song.song) : haxe.io.Path.withoutExtension(haxe.io.Path.withoutDirectory(path));
			meta.bpm = numOf(song.bpm, 150);
			if (!(meta.bpm > 0) || !Math.isFinite(meta.bpm)) meta.bpm = 150;
			meta.speed = numOf(song.speed, 1);
			meta.needsVoices = song.needsVoices == null ? true : song.needsVoices == true;
			meta.player1 = song.player1 != null ? Std.string(song.player1) : 'bf';
			meta.player2 = song.player2 != null ? Std.string(song.player2) : 'dad';
			meta.gfVersion = song.gfVersion != null ? Std.string(song.gfVersion) : 'gf';
			meta.stage = song.stage != null ? Std.string(song.stage) : '';
			var keys:Int = 4;
			if (song.keyCount != null) keys = Std.int(numOf(song.keyCount, 4));
			else if (song.mania != null)
			{
				var mania:Float = numOf(song.mania, 8);
				if (mania >= 2 && mania <= 64 && mania % 2 == 0) keys = Std.int(mania / 2);
			}
			if (keys < 1 || keys > 32) keys = 4;
			meta.keys = keys;

			var sectionList:Array<Dynamic> = [];
			if (sectionsRoot != null && Std.isOfType(sectionsRoot.sections, Array))
				sectionList = cast sectionsRoot.sections;
			var sectionOffsets:Array<Float> = [];
			var sectionStart:Float = 0;
			for (s in sectionList)
			{
				var length:Int = s != null && s.lengthInSteps != null ? Std.int(numOf(s.lengthInSteps, 16)) : 16;
				if (length < 1 || length > 1000000) length = 16;
				var must:Bool = s != null && Reflect.field(s, 'mustHitSection') == true;
				meta.sectionLengths.push(length);
				meta.sectionMustHit.push(must);
				sectionOffsets.push(sectionStart);
				sectionStart += length * (15000.0 / meta.bpm);
			}
			if (sectionOffsets.length == 0)
			{
				meta.sectionLengths.push(16);
				meta.sectionMustHit.push(false);
				sectionOffsets.push(0);
			}

			var builder:NoteForgeBuilder = new NoteForgeBuilder(keys);
			var totalLanes:Int = keys * 2;
			var processed:Float = 0;

			// Individual notes: [time, lane, sustain, type?] or matching objects.
			if (notesRoot != null && Std.isOfType(notesRoot.notes, Array))
			{
				var list:Array<Dynamic> = cast notesRoot.notes;
				for (n in list)
				{
					if (n == null) continue;
					var time:Float = Math.NaN;
					var lane:Int = -1;
					var sustain:Float = 0;
					var type:Dynamic = null;
					var sec:Int = -1;
					if (Std.isOfType(n, Array))
					{
						var row:Array<Dynamic> = cast n;
						if (row.length < 2) { builder.dropped++; continue; }
						time = numOf(row[0], Math.NaN);
						lane = Std.int(numOf(row[1], -1));
						if (row.length > 2) sustain = clampSustain(numOf(row[2], 0));
						if (row.length > 3) type = row[3];
					}
					else if (Reflect.isObject(n))
					{
						time = firstNum(n, ['time', 'timeMs', 'startMs', 'startTime', 't'], Math.NaN);
						lane = Std.int(firstNum(n, ['lane', 'column', 'noteData', 'data'], -1));
						sustain = clampSustain(firstNum(n, ['sustain', 'length', 'sustainMs', 'hold', 'holdLength'], 0));
						type = fieldAny(n, ['type', 'noteType']);
						sec = Std.int(firstNum(n, ['sectionIndex', 'section'], -1));
					}
					else continue;
					if (type != null && Std.string(type).toLowerCase() == 'hurt note')
					{
						builder.dropped++;
						continue;
					}
					if (Math.isNaN(time))
					{
						if (sec >= 0 && sec < sectionOffsets.length) time = sectionOffsets[sec];
						else { builder.dropped++; continue; }
					}
					if (!Math.isFinite(time) || lane < 0 || lane >= totalLanes)
					{
						builder.dropped++;
						continue;
					}
					builder.add(time, lane, sustain);
					processed++;
					if (onProgress != null && processed % 100000 == 0) onProgress(0.5);
				}
			}

			// Compact patterns.
			if (notesRoot != null && Std.isOfType(notesRoot.patterns, Array))
			{
				var patterns:Array<Dynamic> = cast notesRoot.patterns;
				var runningNotes:Float = 0;
				for (p in patterns)
				{
					if (p == null) continue;
					runningNotes = expandPattern(builder, sectionOffsets, totalLanes, p, runningNotes);
				}
			}

			builder.finish();
			meta.measure(builder);
			if (onProgress != null) onProgress(1);
			zip.close();
			return {meta: meta, builder: builder};
		}
		catch (e:Dynamic)
		{
			zip.close();
			throw e;
		}
	}

	static function expandPattern(builder:NoteForgeBuilder, sectionOffsets:Array<Float>, totalLanes:Int, p:Dynamic, runningNotes:Float):Float
	{
		var section:Int = Std.int(firstNum(p, ['sectionIndex', 'section'], -1));
		var startMs:Float = firstNum(p, ['startMs', 'startTime', 'time'], 0);
		var rowStepMs:Float = firstNum(p, ['rowStepMs', 'stepMs', 'rowStep'], 0);
		var rows:Int = Std.int(firstNum(p, ['rows', 'rowCount'], 0));
		var densityText:String = textOf(fieldAny(p, ['density']));
		var strengthRows:Float = firstNum(p, ['strengthRows', 'strength'], 0);
		var notesPerLaneText:String = textOf(fieldAny(p, ['noteCountPerLane', 'notesPerLane']));
		var laneFrom:Int = Std.int(firstNum(p, ['laneFrom'], -1));
		var laneTo:Int = Std.int(firstNum(p, ['laneTo'], -1));
		if (section < 0 || section >= sectionOffsets.length) throw 'ADRC compact pattern references missing section ' + section;
		if (!Math.isFinite(startMs) || startMs < 0 || !Math.isFinite(rowStepMs) || rowStepMs <= 0) throw 'Invalid ADRC compact pattern time range';
		if (rows < 1 || rows > MAX_PATTERN_ROWS || !Math.isFinite(strengthRows) || strengthRows <= 0 || strengthRows > rows || Math.ceil(strengthRows) != rows)
			throw 'Invalid ADRC compact pattern row count';
		if (laneFrom < 0 || laneTo < laneFrom || laneTo >= totalLanes) throw 'Invalid ADRC compact pattern lane range';
		var density:Float = parsePositiveInteger(densityText, 'pattern density');
		var declaredPerLane:Float = parsePositiveInteger(notesPerLaneText, 'pattern note count');
		if (declaredPerLane > density * rows || declaredPerLane <= density * (rows - 1))
			throw 'ADRC compact pattern note count is outside its density and row range';
		if (declaredPerLane * (laneTo - laneFrom + 1) > 9007199254740991.0)
			throw 'ADRC compact pattern total exceeds exact NoteForge count precision';

		var laneSpan:Int = laneTo - laneFrom + 1;
		var patternTotal:Float = declaredPerLane * laneSpan;
		if (runningNotes + patternTotal > MAX_TOTAL_NOTES) throw 'ADRC compact pattern total exceeds exact NoteForge count precision';
		runningNotes += patternTotal;

		var baseTime:Float = sectionOffsets[section] + startMs;
		var emittedPerLane:Float = 0;
		for (row in 0...rows)
		{
			var fraction:Float = Math.min(1, strengthRows - row);
			if (fraction <= 0) continue;
			var cumulativeTarget:Float = ceilFloat(declaredPerLane * Math.min(strengthRows, row + 1) / strengthRows);
			var rowNotes:Float = cumulativeTarget - emittedPerLane;
			emittedPerLane = cumulativeTarget;
			if (rowNotes <= 0) continue;
			var batches:Int = Std.int(Math.min(BATCHES_PER_ROW, rowNotes));
			var each:Float = Math.ffloor(rowNotes / batches);
			var extra:Float = rowNotes - each * batches;
			for (batch in 0...batches)
			{
				var batchCount:Float = each + (batch < extra ? 1 : 0);
				var timeMs:Float = baseTime + (row + (batch / batches) * fraction) * rowStepMs;
				for (lane in laneFrom...(laneTo + 1)) builder.addCount(timeMs, lane, 0, batchCount);
			}
		}
		return runningNotes;
	}

	// -------------------------------------------------------------------------
	// .adrcbin container
	// -------------------------------------------------------------------------

	static function loadAdrcBin(path:String, ?onProgress:Float->Void):NoteForgeJsonReader.ChartResult
	{
		var disk:String = NoteForgePackedChart.diskPath(path).split('\\').join('/');
		var data:Bytes = File.getBytes(disk);
		if (data.length < 32 || data.getString(0, 8) != 'ADRCBIN1') throw 'Not an ADRCBIN v1 chart: ' + path;
		var version:Float = u64(data, 8);
		if (version != 1) throw 'Unsupported ADRCBIN version ' + version + ' in ' + path;
		var metaLen:Int = Std.int(u32(data, 16));
		var payloadLen:Int = Std.int(u32(data, 20));
		if (metaLen <= 0 || 32 + metaLen + payloadLen > data.length) throw 'ADRCBIN header sizes are invalid: ' + path;
		var metaJson:Dynamic = haxe.Json.parse(data.getString(32, metaLen));
		var compression:String = metaJson != null && metaJson.compression != null ? Std.string(metaJson.compression).toLowerCase() : 'zstd';
		var payload:Bytes = data.sub(32 + metaLen, payloadLen);
		var rawPayload:Bytes = (compression == 'none' || compression == 'raw' || compression.length == 0)
			? payload : decompressZstdPayload(payload);
		var result:NoteForgeJsonReader.ChartResult = NoteForgeBinZstReader.loadBytes(rawPayload, path, onProgress);
		result.meta.format = 'ADRCBIN v1';
		applyContainerMeta(result.meta, metaJson);
		return result;
	}

	static function decompressZstdPayload(src:Bytes):Bytes
	{
		var tempRoot:String = Sys.getEnv('TEMP');
		if (tempRoot == null || tempRoot.length == 0) tempRoot = Sys.getEnv('TMPDIR');
		if (tempRoot == null || tempRoot.length == 0) tempRoot = Sys.getCwd();
		var token:String = Std.string(Std.int(Date.now().getTime())) + '-' + Std.string(Std.random(1000000));
		var zstPath:String = haxe.io.Path.join([tempRoot, 'adr-adrc-' + token + '.zst']);
		var rawPath:String = haxe.io.Path.join([tempRoot, 'adr-adrc-' + token + '.bin']);
		try
		{
			File.saveBytes(zstPath, src);
			if (!NoteForgeNativeBridge.zstdDecompressFile(zstPath, rawPath))
				throw 'Zstandard decompression failed for ADRC payload';
			var out:Bytes = File.getBytes(rawPath);
			removeTemp(zstPath);
			removeTemp(rawPath);
			return out;
		}
		catch (e:Dynamic)
		{
			removeTemp(zstPath);
			removeTemp(rawPath);
			throw e;
		}
	}

	static function removeTemp(path:String):Void
	{
		if (path != null && FileSystem.exists(path))
		{
			try FileSystem.deleteFile(path) catch (e:Dynamic) {}
		}
	}

	// -------------------------------------------------------------------------
	// .adrcx container
	// -------------------------------------------------------------------------

	static function loadAdrcX(path:String, ?onProgress:Float->Void):NoteForgeJsonReader.ChartResult
	{
		var disk:String = NoteForgePackedChart.diskPath(path).split('\\').join('/');
		var data:Bytes = File.getBytes(disk);
		if (data.length < 20 || data.getString(0, 8) != 'ADRCX001') throw 'Not an ADRCX v1 chart: ' + path;
		var version:Int = Std.int(u32(data, 8));
		if (version != 1) throw 'Unsupported ADRCX version ' + version + ' in ' + path;
		var headerSize:Int = Std.int(u32(data, 12));
		var count:Int = Std.int(u32(data, 16));
		if (headerSize < 20 || count < 1 || count > 64) throw 'ADRCX header is invalid: ' + path;

		var noteData:Bytes = null;
		var metaJson:Dynamic = null;
		var sectJson:Dynamic = null;
		var at:Int = headerSize;
		for (i in 0...count)
		{
			if (at + 40 > data.length) throw 'ADRCX chunk table ended early: ' + path;
			var name:String = data.getString(at, 4);
			var off:Float = u64(data, at + 8);
			var compSize:Float = u64(data, at + 16);
			var rawSize:Float = u64(data, at + 24);
			at += 40;
			if (off < 0 || compSize <= 0 || rawSize <= 0 || off + compSize > data.length || rawSize > 2147483000.0)
				throw 'ADRCX chunk size is invalid for ' + name + ' in ' + path;
			var raw:Bytes = zstdDecodeChunk(data, Std.int(off), Std.int(compSize), Std.int(rawSize));
			switch (name)
			{
				case 'META': metaJson = haxe.Json.parse(raw.toString());
				case 'SECT': sectJson = haxe.Json.parse(raw.toString());
				case 'NOTE': noteData = raw;
				default:
			}
		}
		if (noteData == null) throw 'ADRCX chart has no NOTE chunk: ' + path;
		var result:NoteForgeJsonReader.ChartResult = NoteForgeBinZstReader.loadBytes(noteData, path, onProgress);
		result.meta.format = 'ADRCX v1';
		applyContainerMeta(result.meta, metaJson);
		applySectionsJson(result.meta, sectJson);
		return result;
	}

	static function zstdDecodeChunk(src:Bytes, off:Int, compSize:Int, rawSize:Int):Bytes
	{
		var dst:Bytes = Bytes.alloc(rawSize);
		if (!NoteForgeNativeBridge.zstdDecode(src, off, compSize, dst, 0, rawSize))
			throw 'ADRCX chunk Zstandard decode failed';
		return dst;
	}

	// -------------------------------------------------------------------------
	// Metadata helpers / song object
	// -------------------------------------------------------------------------

	static function applyContainerMeta(meta:NoteForgeChartMeta, obj:Dynamic):Void
	{
		if (obj == null) return;
		if (obj.song != null && Std.isOfType(obj.song, String))
		{
			if (meta.song == null || meta.song.length == 0) meta.song = Std.string(obj.song);
		}
		if (obj.stage != null && Std.isOfType(obj.stage, String)) meta.stage = Std.string(obj.stage);
		if (obj.bpm != null && (!(meta.bpm > 0) || meta.bpm == 100)) meta.bpm = numOf(obj.bpm, meta.bpm);
		if (obj.speed != null && meta.speed == 1) meta.speed = numOf(obj.speed, meta.speed);
		if (obj.player1 != null && Std.isOfType(obj.player1, String)) meta.player1 = Std.string(obj.player1);
		if (obj.player2 != null && Std.isOfType(obj.player2, String)) meta.player2 = Std.string(obj.player2);
		if (obj.gfVersion != null && Std.isOfType(obj.gfVersion, String)) meta.gfVersion = Std.string(obj.gfVersion);
	}

	static function applySectionsJson(meta:NoteForgeChartMeta, obj:Dynamic):Void
	{
		if (obj == null || !Std.isOfType(obj.sections, Array)) return;
		var sections:Array<Dynamic> = cast obj.sections;
		if (sections.length == 0) return;
		meta.sectionLengths = [];
		meta.sectionMustHit = [];
		meta.sectionBpm = [];
		for (s in sections)
		{
			var length:Int = s != null && s.lengthInSteps != null ? Std.int(numOf(s.lengthInSteps, 16)) : 16;
			if (length < 1 || length > 1000000) length = 16;
			meta.sectionLengths.push(length);
			meta.sectionMustHit.push(s != null && Reflect.field(s, 'mustHitSection') == true);
			var change:Bool = s != null && Reflect.field(s, 'changeBPM') == true;
			var bpm:Float = change ? numOf(Reflect.field(s, 'bpm'), 0) : 0;
			meta.sectionBpm.push(bpm > 0 && Math.isFinite(bpm) ? bpm : 0);
		}
	}

	/** Build the Psych song object for a new ADRC container after NoteForge prepared its cache entry. */
	public static function songObject(path:String, meta:NoteForgeChartMeta, fallbackName:String):Dynamic
	{
		var song:Dynamic = NoteForgeBinZstReader.songObject(meta, fallbackName);
		var src:Dynamic = containerSong(path);
		if (src != null)
		{
			for (f in Reflect.fields(src))
			{
				if (f == 'song' && !Std.isOfType(Reflect.field(src, f), String)) continue;
				if (Reflect.field(song, f) == null) Reflect.setField(song, f, Reflect.field(src, f));
			}
		}
		if (song.song == null || Std.string(song.song).length == 0) song.song = fallbackName;
		if (song.events == null) song.events = [];
		if (song.bpm == null || !(song.bpm > 0)) song.bpm = meta.bpm > 0 ? meta.bpm : 150;
		if (song.speed == null || !(song.speed > 0)) song.speed = meta.speed > 0 ? meta.speed : 1;
		if (song.player1 == null) song.player1 = meta.player1;
		if (song.player2 == null) song.player2 = meta.player2;
		if (song.gfVersion == null) song.gfVersion = meta.gfVersion;
		if (song.format == null) song.format = 'psych_v1';
		return song;
	}

	/** Expand the chart into ordinary Psych sectionNotes for editors or non-NoteForge mode. */
	public static function fullSongJson(path:String):String
	{
		var r:NoteForgeJsonReader.ChartResult = load(path, null);
		var meta:NoteForgeChartMeta = r.meta;
		var b:NoteForgeBuilder = r.builder;
		if (meta.notes > 2000000) throw 'ADRC chart is too dense to expand into editor note arrays';
		var song:Dynamic = songObject(path, meta, haxe.io.Path.withoutExtension(haxe.io.Path.withoutDirectory(path)));
		var sections:Array<Dynamic> = [];
		var starts:Array<Float> = [];
		var start:Float = 0;
		var bpm:Float = meta.bpm > 0 ? meta.bpm : 150;
		for (i in 0...meta.sectionLengths.length)
		{
			var sec:Dynamic = {sectionNotes: [], sectionBeats: meta.sectionLengths[i] / 4.0, mustHitSection: i < meta.sectionMustHit.length ? meta.sectionMustHit[i] : false};
			if (i < meta.sectionBpm.length && meta.sectionBpm[i] > 0)
			{
				bpm = meta.sectionBpm[i];
				sec.changeBPM = true;
				sec.bpm = bpm;
			}
			sections.push(sec);
			starts.push(start);
			start += meta.sectionLengths[i] * (15000.0 / bpm);
		}
		if (sections.length == 0)
		{
			sections.push({sectionNotes: [], sectionBeats: 4, mustHitSection: false});
			starts.push(0);
		}
		for (l in 0...b.lanes.length)
		{
			var lane:BuilderLane = b.lanes[l];
			var rawLane:Int = l >= b.keys ? l - b.keys : b.keys + l;
			var sec:Int = 0;
			for (i in 0...lane.length)
			{
				var timeMs:Float = lane.times[i] / 1000.0;
				while (sec + 1 < sections.length && timeMs >= starts[sec + 1]) sec++;
				var lenMs:Float = lane.lens[i] / 1000.0;
				var count:Int = Std.int(Math.max(1, lane.counts[i]));
				for (k in 0...count) sections[sec].sectionNotes.push([timeMs, rawLane, lenMs]);
			}
		}
		song.notes = sections;
		song.format = 'psych_v1';
		return haxe.Json.stringify({song: song});
	}

	static function containerSong(path:String):Dynamic
	{
		try
		{
			var lower:String = path.toLowerCase();
			if (isAdrcPath(lower))
			{
				var zip:ZipReader = new ZipReader(NoteForgePackedChart.diskPath(path));
				try
				{
					var e:ZipEntry = zipEntryOf(zip, 'Stuff.json');
					if (e == null) { zip.close(); return null; }
					var stuff:Dynamic = haxe.Json.parse(zip.readEntry(e).toString());
					zip.close();
					if (stuff != null && stuff.song != null && Reflect.isObject(stuff.song)) return stuff.song;
					return null;
				}
				catch (err:Dynamic)
				{
					zip.close();
					throw err;
				}
			}
			var disk:String = NoteForgePackedChart.diskPath(path).split('\\').join('/');
			var data:Bytes = File.getBytes(disk);
			if (isAdrcBinPath(lower))
			{
				if (data.length < 32 || data.getString(0, 8) != 'ADRCBIN1') return null;
				var metaLen:Int = Std.int(u32(data, 16));
				if (metaLen <= 0 || 32 + metaLen > data.length) return null;
				return haxe.Json.parse(data.getString(32, metaLen));
			}
			if (isAdrcXPath(lower))
			{
				if (data.length < 20 || data.getString(0, 8) != 'ADRCX001') return null;
				var headerSize:Int = Std.int(u32(data, 12));
				var count:Int = Std.int(u32(data, 16));
				var at:Int = headerSize;
				for (i in 0...count)
				{
					if (at + 40 > data.length) return null;
					var name:String = data.getString(at, 4);
					var off:Float = u64(data, at + 8);
					var compSize:Float = u64(data, at + 16);
					var rawSize:Float = u64(data, at + 24);
					at += 40;
					if (name != 'META') continue;
					if (off < 0 || compSize <= 0 || rawSize <= 0 || off + compSize > data.length || rawSize > 2147483000.0) return null;
					return haxe.Json.parse(zstdDecodeChunk(data, Std.int(off), Std.int(compSize), Std.int(rawSize)).toString());
				}
			}
		}
		catch (e:Dynamic) {}
		return null;
	}

	// -------------------------------------------------------------------------
	// Number/text helpers
	// -------------------------------------------------------------------------

	static inline function numOf(v:Dynamic, fallback:Float):Float
	{
		if (v == null) return fallback;
		if (Std.isOfType(v, String))
		{
			var s:String = (v : String).split(',').join('');
			var f:Float = Std.parseFloat(s);
			return Math.isNaN(f) ? fallback : f;
		}
		if (Std.isOfType(v, Float) || Std.isOfType(v, Int))
		{
			var f:Float = v;
			return Math.isNaN(f) ? fallback : f;
		}
		return fallback;
	}

	static function firstNum(o:Dynamic, names:Array<String>, fallback:Float):Float
	{
		for (n in names)
		{
			var v:Dynamic = Reflect.field(o, n);
			if (v != null)
			{
				var f:Float = numOf(v, Math.NaN);
				if (!Math.isNaN(f)) return f;
			}
		}
		return fallback;
	}

	static function fieldAny(o:Dynamic, names:Array<String>):Dynamic
	{
		for (n in names)
		{
			var v:Dynamic = Reflect.field(o, n);
			if (v != null) return v;
		}
		return null;
	}

	static function textOf(v:Dynamic):String
	{
		if (v == null) return '';
		if (Std.isOfType(v, String)) return v;
		if (Std.isOfType(v, Float) || Std.isOfType(v, Int))
		{
			var f:Float = v;
			if (Math.isFinite(f) && Math.floor(f) == f && Math.abs(f) < 9007199254740992.0)
				return Std.string(Std.int(f));
		}
		return Std.string(v);
	}

	static inline function clampSustain(v:Float):Float
		return v > 0 ? v : 0;

	/** Float ceiling for counts above the 32-bit Int range. */
	static inline function ceilFloat(v:Float):Float
	{
		var f:Float = Math.ffloor(v);
		return f < v ? f + 1.0 : f;
	}

	static function parsePositiveInteger(value:String, label:String):Float
	{
		if (value == null || value.length == 0) throw 'Missing ADRC ' + label;
		for (i in 0...value.length)
		{
			var c:Int = value.charCodeAt(i);
			if (c < 48 || c > 57) throw 'Invalid ADRC ' + label + ': ' + value;
		}
		var n:Float = Std.parseFloat(value);
		if (!Math.isFinite(n) || n < 1 || n > 9007199254740991.0) throw 'ADRC ' + label + ' is outside the supported numeric range';
		return n;
	}

	static inline function u32(b:Bytes, p:Int):Float
	{
		var v:Int = b.getInt32(p);
		return v < 0 ? v + 4294967296.0 : v;
	}

	static inline function u64(b:Bytes, p:Int):Float
		return u32(b, p) + u32(b, p + 4) * 4294967296.0;
}
