package adr.noteforge;

import adr.noteforge.NoteForgeCache;
import adr.noteforge.NoteForgeCache.CacheEntry;
import flixel.math.FlxMath;
#if sys
import backend.ChartJsonStream;
#end

class NoteForgeChartLoader
{
	public static var status:String = null;
	public static var progress:Float = -1;

	public static function isChart(file:String):Bool
	{
		var lower:String = file.toLowerCase();
		if (!(StringTools.endsWith(lower, '.json') || NoteForgePackedChart.isAdr(lower) || NoteForgeAdrcFormat.isFormatPath(lower) || NoteForgeBinZstReader.isBinaryPath(lower) || NoteForgeADRCBINFReader.isPath(lower))) return false;
		var base:String = haxe.io.Path.withoutExtension(lower);
		return !(base == 'events' || StringTools.endsWith(base, '-events') || StringTools.endsWith(base, '-metadata') || base == 'metadata');
	}

	// Collect the main chart and compatible sidecar parts; native .adr bundles win over loose JSON.
	public static function splitFiles(main:String):Array<String>
	{
		var out:Array<String> = [main];
		// A binary bundle is already a complete chart; do not layer its JSON neighbours.
		if (NoteForgeBinZstReader.isBinaryPath(main) || NoteForgeADRCBINFReader.isPath(main) || NoteForgeAdrcFormat.isFormatPath(main)) return out;
		#if sys
		// A split JSON manifest already resolves and streams its numbered parts.
		// Do not layer those parts again as independent charts.
		if (ChartJsonStream.isSplitChart(NoteForgePackedChart.diskPath(main))) return out;
		#end
		var disk:String = NoteForgePackedChart.diskPath(main).split('\\').join('/');
		var dir:String = haxe.io.Path.directory(disk);
		// main can be spelled differently than dir + name, so match by name or it gets loaded twice lmao
		var mainBase:String = haxe.io.Path.withoutExtension(haxe.io.Path.withoutDirectory(disk)).toLowerCase();
		var mainPart:Int = NoteForgePackedChart.partOf(main);
		var mainAdr:Bool = NoteForgePackedChart.isAdr(main);
		try {
			var names:Array<String> = sys.FileSystem.readDirectory(dir);
			names.sort((a, b) -> Reflect.compare(a.toLowerCase(), b.toLowerCase()));
			var bundles:Map<String, Bool> = new Map();
			var packed:Map<String, Array<String>> = new Map();
			for (n in names) if(NoteForgePackedChart.isAdr(n)) {
				bundles.set(haxe.io.Path.withoutExtension(n).toLowerCase(), true);
				// bundles hold the other split jsons too, skip those or every note counts twice
				var pn:Array<String> = NoteForgePackedChart.partNames(dir + '/' + n);
				packed.set(n, pn);
				for (x in pn) if (x != '') bundles.set(x, true);
			}
			for(n in names) {
				if (!isChart(n) || StringTools.startsWith(n.toLowerCase(), 'dialogue')) continue;
				var p:String = dir + '/' + n;
				if(sys.FileSystem.isDirectory(p)) continue;
				var base:String = haxe.io.Path.withoutExtension(n).toLowerCase();
				if(!NoteForgePackedChart.isAdr(n)) {
					if (!bundles.exists(base) && base != mainBase) out.push(p);
					continue;
				}
				var pn:Array<String> = packed.get(n);
				for(i in 0...NoteForgePackedChart.partCount(p)) {
					if(base == mainBase && i == mainPart) continue;
					// bundles get named after the song too, its only a dupe if main is the loose json
					if(!mainAdr && base != mainBase && pn != null && i < pn.length && pn[i] == mainBase) continue;
					out.push(i == 0 ? p : p + '#' + (i + 1));
				}
			}
		} catch(e:Dynamic) {
			trace('couldnt list split charts in $dir: $e');
		}
		return out;
	}

	public static function stampOf(path:String):String
	{
		var date:Float = 0;
		var disk:String = NoteForgePackedChart.diskPath(path);
		try date = sys.FileSystem.stat(disk).mtime.getTime() catch(e:Dynamic) {}
		return adr.noteforge.NoteForgeNativeBridge.fileSize(disk) + ':' + date;
	}

	public static function read(path:String):NoteForgeJsonReader.ChartResult
	{
		var lower:String = path.toLowerCase();
		status = 'reading chart';
		progress = 0;
		var report:Float->Void = p -> progress = p;
		var r:NoteForgeJsonReader.ChartResult = null;
		try {
			if(NoteForgeAdrcFormat.isFormatPath(lower)) r = NoteForgeAdrcFormat.load(path, report);
			else if(NoteForgeADRCBINFReader.isPath(lower)) r = NoteForgeADRCBINFReader.load(path, report);
			else if(NoteForgeBinZstReader.isBinaryPath(lower)) r = NoteForgeBinZstReader.load(path, report);
			else if(NoteForgePackedChart.isAdr(lower)) r = NoteForgePackedChart.load(path, report);
			#if sys
			else if (ChartJsonStream.isSplitChart(NoteForgePackedChart.diskPath(path))) r = readStreamed(path, report);
			#end
			else r = NoteForgeJsonReader.load(path, report);
			if(r.meta.customTypes) throw 'custom note types require the standard Note renderer';
		} catch(e:Dynamic) {
			// Haxe has no finally clause, so reset the loader state before rethrowing.
			status = null;
			progress = -1;
			throw e;
		}
		status = null;
		progress = -1;
		return r;
	}


	#if sys
	/**
	 * Convert ADR split-JSON/HSCB sidecars into the compact NoteForgeBuilder without
	 * materializing the source chart's sectionNotes arrays.
	 */
	static function readStreamed(path:String, report:Float->Void):NoteForgeJsonReader.ChartResult
	{
		var song:Dynamic = ChartJsonStream.loadSong(NoteForgePackedChart.diskPath(path));
		if (song == null) throw 'split chart stream returned no song metadata';
		var streamPath:String = Reflect.field(song, '__chartStreamPath');
		if (streamPath == null || streamPath.length == 0) throw 'split chart stream did not return a sidecar path';
		var reader:ChartJsonStream = null;
		var builder:NoteForgeBuilder = null;
		var meta:NoteForgeChartMeta = null;
		try
		{
			reader = ChartJsonStream.takePreparedReader(streamPath);
			var sections:Array<Dynamic> = Reflect.field(song, 'notes');
			if (sections == null) sections = [];
			meta = new NoteForgeChartMeta();
			meta.song = Reflect.field(song, 'song') == null ? haxe.io.Path.withoutExtension(haxe.io.Path.withoutDirectory(path)) : Std.string(Reflect.field(song, 'song'));
			meta.bpm = song.bpm == null ? 100 : song.bpm;
			meta.speed = song.speed == null ? 1 : song.speed;
			meta.keys = song.keyCount == null ? 4 : Std.int(song.keyCount);
			meta.format = song.format == null ? 'psych_v1 split json' : Std.string(song.format) + ' split json';
			builder = new NoteForgeBuilder(meta.keys);
			var psychV1:Bool = StringTools.startsWith(Std.string(Reflect.field(song, 'format')), 'psych_v1');
			var processed:Float = 0;
			while (true)
			{
				var record:Dynamic = reader.readNextRecord();
				if (record == null) break;
				var sectionIndex:Int = Std.int(Reflect.field(record, 'sectionIndex'));
				var row:Array<Dynamic> = cast Reflect.field(record, 'row');
				if (row == null || row.length < 2 || sectionIndex < 0 || sectionIndex >= sections.length) continue;
				var rawLane:Int = Std.int(row[1]);
				var noteType:Dynamic = row.length > 3 ? row[3] : null;
				if (noteType != null)
				{
					if (Std.string(noteType).toLowerCase() == 'hurt note')
					{
						builder.dropped++;
						continue;
					}
					meta.customTypes = true;
				}
				var section:Dynamic = sections[sectionIndex];
				var mustHit:Bool = section != null && Reflect.field(section, 'mustHitSection') == true;
				var firstHalf:Bool = rawLane % (meta.keys * 2) < meta.keys;
				var right:Bool = psychV1 ? firstHalf : firstHalf == mustHit;
				var time:Float = row[0] == null ? 0 : row[0];
				var sustain:Float = row.length > 2 && row[2] != null ? row[2] : 0;
				builder.add(time, builder.laneOf(rawLane, right), sustain);
				processed++;
				if (processed % 100000 == 0 && report != null) report(0.5);
			}
			builder.finish();
			meta.measure(builder);
			if (report != null) report(1);
		}
		catch (error:Dynamic)
		{
			if (reader != null) try reader.close() catch (closeError:Dynamic) {}
			ChartJsonStream.discardPreparedReader(streamPath);
			throw error;
		}
		ChartJsonStream.discardPreparedReader(streamPath);
		return {meta: meta, builder: builder};
	}
	#end

	static function readLayered(paths:Array<String>):NoteForgeJsonReader.ChartResult
	{
		var meta:NoteForgeChartMeta = null;
		var builder:NoteForgeBuilder = null;
		var parts:Array<NoteForgeChartMeta.SplitPart> = [];
		var dropped:Float = 0;
		for (i in 0...paths.length) {
			var r:NoteForgeJsonReader.ChartResult = null;
			try {
				r = read(paths[i]);
				fourKeys(r.meta.keys, null);
			} catch(e:Dynamic) {
				// one busted chart shouldnt kill the whole song
				if (i == 0) throw e;
				trace('skipped split chart ${paths[i]}: $e');
				continue;
			}
			dropped += r.builder.dropped;
			if(r.meta.entries > 0) parts.push({speed: r.meta.speed, bpm: r.meta.bpm, startMs: r.meta.firstMs, endMs: r.meta.lastMs});
			if(builder == null) {
				meta = r.meta;
				builder = r.builder;
				continue;
			}
			for (l in 0...builder.laneCount) builder.lanes[l].takeFrom(r.builder.lanes[l]);
		}
		builder.dropped = dropped;
		builder.finish();
		meta.measure(builder);
		meta.parts = parts;
		meta.format = 'layered split (' + paths.length + ' charts)';
		return {meta: meta, builder: builder};
	}

	static function fourKeys(keys:Int, e:CacheEntry):CacheEntry
	{
		if(keys != 4) throw '$keys key chart, only 4k works for now';
		return e;
	}

	// editor chart straight from memory
	public static function fromSong(song:Dynamic, ?stash:Array<Array<Dynamic>>, ?more:NoteForgeBuilder->Void):NoteForgeJsonReader.ChartResult
	{
		status = 'reading chart';
		var meta:NoteForgeChartMeta = new NoteForgeChartMeta();
		meta.format = 'psych 1.0 json';
		meta.song = song.song != null ? Std.string(song.song) : '';
		meta.bpm = song.bpm != null ? song.bpm : 100;
		meta.speed = song.speed != null ? song.speed : 1;
		meta.keys = 4;
		var b:NoteForgeBuilder = new NoteForgeBuilder(4);
		var secs:Array<Dynamic> = song.notes;
		if (secs == null) secs = [];
		var packedMap:Dynamic = Reflect.field(song, '__packedSpamSections');
		if (packedMap == null)
		{
			for(i in 0...secs.length) {
				var list:Array<Dynamic> = stash != null && i < stash.length ? stash[i] : secs[i].sectionNotes;
				if(list == null) continue;
				for(n in list) {
					if(n == null) continue;
					if(Std.isOfType(n[3], String) && (n[3] : String).toLowerCase() == 'hurt note') {
						b.dropped++;
						continue;
					}
					if(n.length > 3 && n[3] != null) meta.customTypes = true;
					var lane:Int = Std.int(n[1]);
					var len:Float = n[2] != null ? n[2] : 0;
					b.add(n[0], b.laneOf(lane, lane % 8 < 4), Math.isNaN(len) ? 0 : len);
				}
			}
		}
		else
		{
			// Compact editor-generated sections are run descriptors. Emit only
			// rows inside the playable song window, merge hidden counts into the
			// kept rows, and carry the rest in one tail row so totals stay exact.
			var pm:Map<Int, backend.PackedNoteBuffer> = cast packedMap;
			var overlap:Float = backend.ClientPrefs.data != null
				? FlxMath.bound(backend.ClientPrefs.data.noteOverlapMs, 0, 100) : 0;
			var endMs:Float = 600000;
			var rawEnd:Dynamic = Reflect.field(song, '__chartEndMs');
			if (rawEnd != null) {
				var parsedEnd:Float = rawEnd;
				if (parsedEnd > 0) endMs = parsedEnd;
			}
			var cutoffMs:Float = endMs + 5000;
			var statsLast:Array<Float> = [for (_ in 0...8) Math.NEGATIVE_INFINITY];
			var emitLast:Array<Float> = [for (_ in 0...8) Math.NEGATIVE_INFINITY];
			var totalNotes:Float = 0;
			var removedNotes:Float = 0;
			var handledNotes:Float = 0;
			var emittedRows:Int = 0;
			var maxRows:Int = 1200000;
			var budgetHit:Bool = false;
			for (i in 0...secs.length) {
				var section:Dynamic = secs[i];
				var list:Array<Dynamic> = stash != null && i < stash.length ? stash[i]
					: (section != null ? section.sectionNotes : null);
				if (list != null) {
					for (n in list) {
						if (n == null) continue;
						totalNotes += 1;
						var rawLane:Int = n[1] == null ? 0 : Std.int(n[1]);
						var statLane:Int = rawLane % 8;
						if (statLane < 0) statLane += 8;
						if (overlap > 0) {
							var nt:Float = n[0] == null ? 0 : n[0];
							if (nt - statsLast[statLane] < overlap) removedNotes += 1;
							else statsLast[statLane] = nt;
						}
						if(Std.isOfType(n[3], String) && (n[3] : String).toLowerCase() == 'hurt note') {
							b.dropped++;
							continue;
						}
						if(n.length > 3 && n[3] != null) meta.customTypes = true;
						var len:Float = n[2] != null ? n[2] : 0;
						b.add(n[0], b.laneOf(rawLane, rawLane % 8 < 4), Math.isNaN(len) ? 0 : len);
						handledNotes += 1;
					}
				}
				var packed:backend.PackedNoteBuffer = pm.get(i);
				if (packed != null) {
					totalNotes += backend.PackedNoteBuffer.toFloat64(packed.length64);
					if (overlap > 0) {
						var removedCount = packed.countOverlapRemoved(overlap, statsLast);
						removedNotes += backend.PackedNoteBuffer.toFloat64(removedCount);
					}
					if (!budgetHit) {
						var addedRows:Int = packed.appendOverlappedRowsBefore(cutoffMs, overlap, emitLast,
							maxRows - emittedRows, function(t:Float, emittedLane:Int, len:Float, count:Float) {
								b.addCount(t, b.laneOf(emittedLane, emittedLane % 8 < 4), len, count);
								emittedRows++;
								handledNotes += count;
							});
						if (addedRows < 0) budgetHit = true;
					}
				}
			}
			var remaining:Float = totalNotes - handledNotes;
			if (remaining > 0)
				b.addCount(cutoffMs + 1000, b.laneOf(7, true), 0, remaining);
			if (more != null) more(b);
			b.finish();
			var actualTotal:Float = 0;
			for (l in b.lanes) actualTotal += l.notes;
			b.keptOverride = Math.max(0, Math.min(actualTotal, actualTotal - removedNotes));
			meta.measure(b);
			status = null;
			return {meta: meta, builder: b};
		}
		if(more != null) more(b);
		b.finish();
		meta.measure(b);
		status = null;
		return {meta: meta, builder: b};
	}

	public static function stampOfAll(paths:Array<String>):String
		return paths.length == 1 ? stampOf(paths[0]) : [for (p in paths) haxe.io.Path.withoutDirectory(p) + '=' + stampOf(p)].join('|');

	public static function entryFor(cache:NoteForgeCache, key:String, paths:Array<String>, threads:Int):CacheEntry
	{
		var stamp:String = stampOfAll(paths);
		var hit:CacheEntry = cache.find(key, stamp);
		if (hit != null) return fourKeys(hit.keys, hit);
		var r = paths.length == 1 ? read(paths[0]) : readLayered(paths);
		fourKeys(r.meta.keys, null);
		status = 'making cache';
		var e:CacheEntry = cache.store(key, stamp, r.meta, r.builder, threads);
		status = null;
		return e;
	}
}
