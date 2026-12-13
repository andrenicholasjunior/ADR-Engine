package adr.noteforge;

#if sys
import sys.io.File;
#end
import haxe.io.Bytes;

/**
 * ADRCBINF v1 reader for NoteForge.
 *
 * This format stores one record per note (unlike Rust Editor FNFEBIN4
 * compact patterns). decodeEach feeds records directly into NoteForgeBuilder,
 * so the full decoded sectionNotes arrays are never constructed.
 */
class NoteForgeADRCBINFReader
{
	public static inline function isPath(path:String):Bool
		return path != null && StringTools.endsWith(path.toLowerCase(), '.adrcbinf');

	public static function load(path:String, ?onProgress:Float->Void):NoteForgeJsonReader.ChartResult
	{
		#if !sys
		throw 'ADRCBINF loading requires a sys target';
		#else
		var disk:String = NoteForgePackedChart.diskPath(path).split('\\\\').join('/');
		var bytes:Bytes = File.getBytes(disk);
		var header:Dynamic = ADRCBINF.readHeader(bytes);
		var song:Dynamic = Reflect.field(header, 'song');
		if (song == null) throw 'ADRCBINF: missing song metadata';

		var sections:Array<Dynamic> = cast Reflect.field(header, 'sections');
		if (sections == null) throw 'ADRCBINF: missing section metadata';

		var keys:Int = 4;
		var keyCount:Dynamic = Reflect.field(song, 'keyCount');
		if (keyCount != null) keys = Std.int(keyCount);
		else {
			var mania:Dynamic = Reflect.field(song, 'mania');
			if (mania != null) {
				var maniaValue:Float = Std.parseFloat(Std.string(mania));
				if (Math.isFinite(maniaValue) && maniaValue >= 2 && maniaValue <= 64 && maniaValue % 2 == 0)
					keys = Std.int(maniaValue / 2);
			}
		}
		if (keys < 1 || keys > 32) keys = 4;

		var meta:NoteForgeChartMeta = new NoteForgeChartMeta();
		meta.song = song.song == null ? haxe.io.Path.withoutExtension(haxe.io.Path.withoutDirectory(path)) : Std.string(song.song);
		meta.bpm = song.bpm == null ? 100 : Std.parseFloat(Std.string(song.bpm));
		meta.speed = song.speed == null ? 1 : Std.parseFloat(Std.string(song.speed));
		meta.keys = keys;
		meta.format = 'ADRCBINF v1';
		var builder:NoteForgeBuilder = new NoteForgeBuilder(keys);
		var psychV1:Bool = StringTools.startsWith(Std.string(Reflect.field(song, 'format')), 'psych_v1');
		var processed:Float = 0;
		var expected:Float = Reflect.field(header, 'noteCount');
		try {
			ADRCBINF.decodeEach(bytes, function(sectionIndex:Int, noteIndex:Float, note:Array<Dynamic>) {
				if (sectionIndex < 0 || sectionIndex >= sections.length || note == null || note.length < 3) {
					builder.dropped++;
					return;
				}
				var section:Dynamic = sections[sectionIndex];
				var rawLane:Int = Std.int(note[1]);
				var noteType:Dynamic = note.length > 3 ? note[3] : null;
				if (noteType != null) {
					if (Std.string(noteType).toLowerCase() == 'hurt note') {
						builder.dropped++;
						processed++;
						return;
					}
					meta.customTypes = true;
				}
				var firstHalf:Bool = rawLane % (keys * 2) < keys;
				var mustHit:Bool = section != null && Reflect.field(section, 'mustHitSection') == true;
				var right:Bool = psychV1 ? firstHalf : firstHalf == mustHit;
				var sustain:Float = note[2] == null ? 0 : Std.parseFloat(Std.string(note[2]));
				builder.add(Std.parseFloat(Std.string(note[0])), builder.laneOf(rawLane, right), sustain);
				processed++;
				if (onProgress != null && processed % 100000 == 0 && expected > 0)
					onProgress(Math.min(0.99, processed / expected));
			});
		} catch (error:Dynamic) {
			throw 'ADRCBINF import failed: $error';
		}
		builder.finish();
		meta.measure(builder);
		if (onProgress != null) onProgress(1);
		return {meta: meta, builder: builder};
		#end
	}

	#if sys
	public static function songObject(path:String, fallbackName:String):Dynamic
	{
		var disk:String = NoteForgePackedChart.diskPath(path).split('\\\\').join('/');
		var header:Dynamic = ADRCBINF.readHeader(File.getBytes(disk));
		var sourceSong:Dynamic = Reflect.field(header, 'song');
		var sectionsMeta:Array<Dynamic> = cast Reflect.field(header, 'sections');
		var sections:Array<Dynamic> = [];
		if (sectionsMeta != null) for (sectionMeta in sectionsMeta) {
			var section:Dynamic = {};
			for (field in Reflect.fields(sectionMeta)) {
				if (field != 'noteCount') Reflect.setField(section, field, Reflect.field(sectionMeta, field));
			}
			Reflect.setField(section, 'sectionNotes', []);
			sections.push(section);
		}
		if (sections.length == 0) sections.push({sectionNotes: [], sectionBeats: 4, mustHitSection: false});
		var song:Dynamic = {};
		for (field in Reflect.fields(sourceSong)) Reflect.setField(song, field, Reflect.field(sourceSong, field));
		if (song.song == null || Std.string(song.song).length == 0) song.song = fallbackName;
		song.notes = sections;
		if (song.events == null) song.events = [];
		if (song.bpm == null) song.bpm = 100;
		if (song.speed == null) song.speed = 1;
		if (song.needsVoices == null) song.needsVoices = true;
		if (song.player1 == null) song.player1 = 'bf';
		if (song.player2 == null) song.player2 = 'dad';
		if (song.gfVersion == null) song.gfVersion = 'gf';
		if (song.format == null) song.format = 'psych_v1';
		return song;
	}
	#end
}
