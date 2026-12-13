package adr.noteforge;

import haxe.crypto.Crc32;
import haxe.ds.IntMap;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;
import haxe.Json;

/**
 * ADRCBINF — ADR Chart Bin Format.
 *
 * Version 1 is a self-contained binary chart container. It stores chart/song
 * and section metadata as UTF-8 JSON, then encodes each individual note as:
 *   1) signed timestamp delta (zig-zag + Exp-Golomb bits),
 *   2) modular lane delta (fixed-width bits),
 *   3) unsigned sustain length (Exp-Golomb bits).
 *
 * The note bitstream is compressed by an adaptive binary arithmetic coder.
 * There are no RUN/PATTERN records, repeat counts, note multipliers, Zstandard,
 * gzip, or Python runtime dependencies. One decoded record always equals one
 * original note.
 *
 * Input: FNF-style chart JSON, either { song: {...} } or the song object itself.
 * Note arrays: [timestamp, lane, sustain, ...optionalExtraFields].
 */
class ADRCBINF {
    public static inline var MAGIC:String = "ADRCBINF";
    public static inline var VERSION:Int = 1;
    public static inline var FILE_EXTENSION:String = ".adrcbinf";

    static inline var FIXED_HEADER_BYTES:Int = 24;
    static inline var CRC_BYTES:Int = 4;
    static inline var MAX_SAFE_INTEGER:Float = 9007199254740991.0;
    static inline var MAX_MODEL_TOTAL:Int = 32768;
    static inline var FLAG_ARITHMETIC_CODING:Int = 1;
    static inline var FLAG_LANE_DELTA:Int = 2;
    static inline var SUPPORTED_FLAGS:Int = FLAG_ARITHMETIC_CODING | FLAG_LANE_DELTA;

    /** Encode an FNF-style chart into ADRCBINF v1 bytes. */
    public static function encodeChart(chart:Dynamic):Bytes {
        if (chart == null) throw "ADRCBINF: chart is null";

        var song:Dynamic = chart;
        if (Reflect.hasField(chart, "song") && Reflect.field(chart, "song") != null) {
            song = Reflect.field(chart, "song");
        }

        var sectionsValue:Dynamic = Reflect.field(song, "notes");
        if (!Std.isOfType(sectionsValue, Array)) {
            throw "ADRCBINF: song.notes must be an array";
        }
        var sections:Array<Dynamic> = cast sectionsValue;

        var flat:Array<ADRCBINFNote> = [];
        var sectionMetadata:Array<Dynamic> = [];
        var extraFields:Array<Dynamic> = [];
        var maxLane:Int = 0;
        var timePlaces:Int = 0;
        var sustainPlaces:Int = 0;
        var globalIndex:Float = 0.0;

        for (sectionIndex in 0...sections.length) {
            var section:Dynamic = sections[sectionIndex];
            if (section == null) throw 'ADRCBINF: section $sectionIndex is null';

            var sectionNotesValue:Dynamic = Reflect.field(section, "sectionNotes");
            if (sectionNotesValue == null) sectionNotesValue = [];
            if (!Std.isOfType(sectionNotesValue, Array)) {
                throw 'ADRCBINF: section $sectionIndex sectionNotes must be an array';
            }
            var sectionNotes:Array<Dynamic> = cast sectionNotesValue;

            var sectionMeta:Dynamic = {};
            for (field in Reflect.fields(section)) {
                if (field != "sectionNotes") {
                    Reflect.setField(sectionMeta, field, Reflect.field(section, field));
                }
            }
            Reflect.setField(sectionMeta, "noteCount", sectionNotes.length);
            sectionMetadata.push(sectionMeta);

            for (noteIndex in 0...sectionNotes.length) {
                var noteValue:Dynamic = sectionNotes[noteIndex];
                if (!Std.isOfType(noteValue, Array)) {
                    throw 'ADRCBINF: note $sectionIndex:$noteIndex must be an array';
                }
                var note:Array<Dynamic> = cast noteValue;
                if (note.length < 3) {
                    throw 'ADRCBINF: note $sectionIndex:$noteIndex must contain [time, lane, sustain]';
                }

                var time = asFiniteNumber(note[0], 'timestamp $sectionIndex:$noteIndex');
                var laneValue = asFiniteNumber(note[1], 'lane $sectionIndex:$noteIndex');
                var sustain = asFiniteNumber(note[2], 'sustain $sectionIndex:$noteIndex');

                if (laneValue < 0 || laneValue > 65535 || laneValue != Math.ffloor(laneValue)) {
                    throw 'ADRCBINF: lane at $sectionIndex:$noteIndex must be an integer from 0 to 65535';
                }
                if (sustain < 0) throw 'ADRCBINF: sustain at $sectionIndex:$noteIndex cannot be negative';

                var lane = Std.int(laneValue);
                if (lane > maxLane) maxLane = lane;
                timePlaces = maxInt(timePlaces, decimalPlaces(time));
                sustainPlaces = maxInt(sustainPlaces, decimalPlaces(sustain));
                flat.push({ time: time, lane: lane, sustain: sustain });

                if (note.length > 3) {
                    var rest:Array<Dynamic> = [];
                    for (extraIndex in 3...note.length) rest.push(note[extraIndex]);
                    extraFields.push([globalIndex, rest]);
                }
                globalIndex++;
            }
        }

        var laneModulus = chooseLaneModulus(song, maxLane);
        var laneBits = ceilLog2(laneModulus);
        var timeScale = Math.pow(10, timePlaces);
        var sustainScale = Math.pow(10, sustainPlaces);

        var songMetadata:Dynamic = {};
        for (field in Reflect.fields(song)) {
            if (field != "notes") Reflect.setField(songMetadata, field, Reflect.field(song, field));
        }

        var metadata:Dynamic = {
            format: "ADRC Chart Bin Format",
            formatId: "ADRCBINF",
            version: VERSION,
            timeScale: timeScale,
            sustainScale: sustainScale,
            laneModulus: laneModulus,
            laneBits: laneBits,
            sections: sectionMetadata,
            song: songMetadata,
            extraFields: extraFields
        };

        var metadataBytes = Bytes.ofString(Json.stringify(metadata));
        if (metadataBytes.length > 4294967295.0) {
            throw "ADRCBINF: metadata header exceeds uint32 length";
        }

        var arithmetic = new ADRCBINFArithmeticEncoder();
        var previousTime:Float = 0.0;
        var previousLane:Int = 0;

        for (note in flat) {
            var scaledTime = toScaledInteger(note.time, timeScale, "timestamp");
            var scaledSustain = toScaledInteger(note.sustain, sustainScale, "sustain");
            var deltaTime = scaledTime - previousTime;
            var zigzag = zigZagEncode(deltaTime);
            if (zigzag < 0 || zigzag > MAX_SAFE_INTEGER || zigzag != Math.ffloor(zigzag)) {
                throw "ADRCBINF: timestamp delta is outside the exact integer range";
            }

            encodeUnsigned(arithmetic, zigzag, 0);

            var laneDelta = (note.lane - previousLane) % laneModulus;
            if (laneDelta < 0) laneDelta += laneModulus;
            encodeFixed(arithmetic, laneDelta, laneBits, 1);
            encodeUnsigned(arithmetic, scaledSustain, 2);

            previousTime = scaledTime;
            previousLane = note.lane;
        }

        var payload = arithmetic.finish();
        var bodyBuffer = new BytesBuffer();
        bodyBuffer.add(Bytes.ofString(MAGIC));
        addUInt16(bodyBuffer, VERSION);
        addUInt16(bodyBuffer, SUPPORTED_FLAGS);
        addUInt32(bodyBuffer, metadataBytes.length);
        addUInt64(bodyBuffer, flat.length);
        bodyBuffer.addBytes(metadataBytes, 0, metadataBytes.length);
        bodyBuffer.addBytes(payload, 0, payload.length);
        var body = bodyBuffer.getBytes();

        var output = new BytesBuffer();
        output.addBytes(body, 0, body.length);
        addUInt32(output, unsignedInt(Crc32.make(body)));
        return output.getBytes();
    }

    /** Decode the complete file into an FNF-style { song: ... } chart object. */
    public static function decodeChart(bytes:Bytes):Dynamic {
        var container = readContainer(bytes);
        var metadata:Dynamic = container.metadata;
        var sectionMetadata:Array<Dynamic> = cast Reflect.field(metadata, "sections");
        var notesBySection:Array<Array<Dynamic>> = [];
        for (_ in 0...sectionMetadata.length) notesBySection.push([]);

        decodePayload(metadata, container.noteCount, container.payload,
            function(sectionIndex:Int, _noteIndex:Float, note:Array<Dynamic>) {
                notesBySection[sectionIndex].push(note);
            });

        var sections:Array<Dynamic> = [];
        for (sectionIndex in 0...sectionMetadata.length) {
            var originalMeta:Dynamic = sectionMetadata[sectionIndex];
            var section:Dynamic = {};
            for (field in Reflect.fields(originalMeta)) {
                if (field != "noteCount") {
                    Reflect.setField(section, field, Reflect.field(originalMeta, field));
                }
            }
            Reflect.setField(section, "sectionNotes", notesBySection[sectionIndex]);
            sections.push(section);
        }

        var song:Dynamic = {};
        var songMetadata:Dynamic = Reflect.field(metadata, "song");
        for (field in Reflect.fields(songMetadata)) {
            Reflect.setField(song, field, Reflect.field(songMetadata, field));
        }
        Reflect.setField(song, "notes", sections);
        return { song: song };
    }

    /**
     * Decode notes one at a time. No decoded note list is retained by this method.
     * The callback receives (sectionIndex, noteIndexWithinSection, noteArray).
     *
     * Note: this v1 API accepts a Bytes buffer, so the compressed file itself is
     * already in memory. A future streaming-I/O API can feed the arithmetic
     * decoder directly from sys.io.Input without changing the on-disk format.
     */
    public static function decodeEach(bytes:Bytes, onNote:Int->Float->Array<Dynamic>->Void):Dynamic {
        if (onNote == null) throw "ADRCBINF: decodeEach callback is null";
        var container = readContainer(bytes);
        decodePayload(container.metadata, container.noteCount, container.payload, onNote);
        var result:Dynamic = container.metadata;
        Reflect.setField(result, "noteCount", container.noteCount);
        return result;
    }

    /** Return validated metadata and the fixed-header note count without decoding notes. */
    public static function readHeader(bytes:Bytes):Dynamic {
        var container = readContainer(bytes);
        var result:Dynamic = container.metadata;
        Reflect.setField(result, "noteCount", container.noteCount);
        return result;
    }

    static function decodePayload(metadata:Dynamic, noteCount:Float, payload:Bytes,
        onNote:Int->Float->Array<Dynamic>->Void):Void {
        if (noteCount < 0 || noteCount > MAX_SAFE_INTEGER || noteCount != Math.ffloor(noteCount)) {
            throw "ADRCBINF: invalid note count";
        }

        var timeScale = asFiniteNumber(Reflect.field(metadata, "timeScale"), "timeScale");
        var sustainScale = asFiniteNumber(Reflect.field(metadata, "sustainScale"), "sustainScale");
        var laneModulusValue = asFiniteNumber(Reflect.field(metadata, "laneModulus"), "laneModulus");
        var laneBitsValue = asFiniteNumber(Reflect.field(metadata, "laneBits"), "laneBits");
        if (timeScale <= 0 || sustainScale <= 0) throw "ADRCBINF: invalid decimal scale";
        if (laneModulusValue < 1 || laneModulusValue > 65536 || laneModulusValue != Math.ffloor(laneModulusValue)) {
            throw "ADRCBINF: invalid lane modulus";
        }
        if (laneBitsValue < 0 || laneBitsValue > 16 || laneBitsValue != Math.ffloor(laneBitsValue)) {
            throw "ADRCBINF: invalid lane bit width";
        }
        var laneModulus = Std.int(laneModulusValue);
        var laneBits = Std.int(laneBitsValue);
        if (laneBits != ceilLog2(laneModulus)) throw "ADRCBINF: lane bit width does not match lane modulus";

        var sectionsValue:Dynamic = Reflect.field(metadata, "sections");
        if (!Std.isOfType(sectionsValue, Array)) throw "ADRCBINF: missing section metadata";
        var sections:Array<Dynamic> = cast sectionsValue;
        var sectionCounts:Array<Float> = [];
        var sum:Float = 0.0;
        for (sectionIndex in 0...sections.length) {
            var count = asFiniteNumber(Reflect.field(sections[sectionIndex], "noteCount"), 'section $sectionIndex noteCount');
            if (count < 0 || count != Math.ffloor(count)) throw 'ADRCBINF: invalid note count in section $sectionIndex';
            sectionCounts.push(count);
            sum += count;
        }
        if (sum != noteCount) throw "ADRCBINF: section note counts do not equal file note count";

        var extrasByIndex = new haxe.ds.StringMap<Array<Dynamic>>();
        var extrasValue:Dynamic = Reflect.field(metadata, "extraFields");
        if (Std.isOfType(extrasValue, Array)) {
            for (pairValue in (cast extrasValue:Array<Dynamic>)) {
                if (!Std.isOfType(pairValue, Array)) continue;
                var pair:Array<Dynamic> = cast pairValue;
                if (pair.length >= 2 && Std.isOfType(pair[1], Array)) {
                    extrasByIndex.set(Std.string(pair[0]), cast pair[1]);
                }
            }
        }

        var arithmetic = new ADRCBINFArithmeticDecoder(payload);
        var previousTime:Float = 0.0;
        var previousLane:Int = 0;
        var globalIndex:Float = 0.0;

        for (sectionIndex in 0...sections.length) {
            var noteIndex:Float = 0.0;
            while (noteIndex < sectionCounts[sectionIndex]) {
                var deltaTime = zigZagDecode(decodeUnsigned(arithmetic, 0));
                var laneDelta = decodeFixed(arithmetic, laneBits, 1);
                if (laneDelta >= laneModulus) throw "ADRCBINF: decoded lane delta exceeds lane modulus";
                var sustain = decodeUnsigned(arithmetic, 2);

                var currentTime = previousTime + deltaTime;
                if (Math.abs(currentTime) > MAX_SAFE_INTEGER) throw "ADRCBINF: decoded timestamp exceeds exact integer range";
                var lane = Std.int((previousLane + laneDelta) % laneModulus);
                var note:Array<Dynamic> = [currentTime / timeScale, lane, sustain / sustainScale];
                var extra = extrasByIndex.get(Std.string(globalIndex));
                if (extra != null) for (value in extra) note.push(value);

                onNote(sectionIndex, noteIndex, note);
                previousTime = currentTime;
                previousLane = lane;
                globalIndex++;
                noteIndex++;
            }
        }
    }

    static function readContainer(bytes:Bytes):ADRCBINFContainer {
        if (bytes == null || bytes.length < FIXED_HEADER_BYTES + CRC_BYTES + 1) {
            throw "ADRCBINF: file is truncated";
        }
        if (bytes.getString(0, 8) != MAGIC) throw "ADRCBINF: invalid magic identifier";

        var expectedCrc = readUInt32(bytes, bytes.length - CRC_BYTES);
        var body = bytes.sub(0, bytes.length - CRC_BYTES);
        var actualCrc = unsignedInt(Crc32.make(body));
        if (expectedCrc != actualCrc) throw "ADRCBINF: CRC-32 mismatch (file damaged or truncated)";

        var version = readUInt16(bytes, 8);
        if (version != VERSION) throw 'ADRCBINF: unsupported version $version';
        var flags = readUInt16(bytes, 10);
        if ((flags & SUPPORTED_FLAGS) != SUPPORTED_FLAGS || (flags & ~SUPPORTED_FLAGS) != 0) {
            throw 'ADRCBINF: unsupported flags $flags';
        }

        var metadataLengthValue = readUInt32(bytes, 12);
        if (metadataLengthValue > bytes.length - FIXED_HEADER_BYTES - CRC_BYTES - 1) {
            throw "ADRCBINF: metadata length exceeds file bounds";
        }
        var noteCount = readUInt64(bytes, 16);
        if (noteCount > MAX_SAFE_INTEGER) throw "ADRCBINF: note count exceeds exact integer range";

        var metadataLength = Std.int(metadataLengthValue);
        var metadataStart = FIXED_HEADER_BYTES;
        var metadataText = bytes.getString(metadataStart, metadataLength);
        var metadata:Dynamic;
        try {
            metadata = Json.parse(metadataText);
        } catch (error:Dynamic) {
            throw 'ADRCBINF: invalid metadata JSON: $error';
        }
        if (Reflect.field(metadata, "formatId") != "ADRCBINF" || Reflect.field(metadata, "version") != VERSION) {
            throw "ADRCBINF: metadata format/version mismatch";
        }
        if (Reflect.field(metadata, "song") == null) throw "ADRCBINF: missing song metadata";
        if (!Std.isOfType(Reflect.field(metadata, "sections"), Array)) throw "ADRCBINF: missing sections metadata";

        var payloadStart = metadataStart + metadataLength;
        var payloadLength = bytes.length - payloadStart - CRC_BYTES;
        if (payloadLength < 1) throw "ADRCBINF: missing note bitstream";
        return {
            metadata: metadata,
            noteCount: noteCount,
            payload: bytes.sub(payloadStart, payloadLength)
        };
    }

    static function chooseLaneModulus(song:Dynamic, maxLane:Int):Int {
        var fallback = maxLane + 1;
        if (fallback < 1) fallback = 1;
        var maniaValue:Dynamic = Reflect.field(song, "mania");
        if (maniaValue != null) {
            var mania = asFiniteNumber(maniaValue, "mania");
            if (mania >= 1 && mania <= 65536 && mania == Math.ffloor(mania) && maxLane < mania) {
                return Std.int(mania);
            }
        }
        return fallback;
    }

    static function encodeFixed(coder:ADRCBINFArithmeticEncoder, value:Int, bits:Int, field:Int):Void {
        if (value < 0) throw "ADRCBINF: fixed-width value cannot be negative";
        var bitPosition = 0;
        var sourceBit = bits - 1;
        while (sourceBit >= 0) {
            var divisor = Math.pow(2, sourceBit);
            var bit = Std.int(Math.ffloor(value / divisor) % 2);
            coder.writeBit(bit, field, bitPosition);
            bitPosition++;
            sourceBit--;
        }
    }

    static function decodeFixed(coder:ADRCBINFArithmeticDecoder, bits:Int, field:Int):Int {
        var value = 0;
        for (position in 0...bits) value = value * 2 + coder.readBit(field, position);
        return value;
    }

    static function encodeUnsigned(coder:ADRCBINFArithmeticEncoder, value:Float, field:Int):Void {
        if (value < 0 || value > MAX_SAFE_INTEGER || value != Math.ffloor(value)) {
            throw "ADRCBINF: invalid unsigned integer field";
        }
        var n = value + 1.0;
        var width = 1;
        while (Math.pow(2, width) <= n && width < 54) width++;
        if (width > 54) throw "ADRCBINF: integer exceeds supported width";

        var position = 0;
        for (_ in 0...(width - 1)) {
            coder.writeBit(0, field, position);
            position++;
        }
        var bitPosition = width - 1;
        while (bitPosition >= 0) {
            var bit = Std.int(Math.ffloor(n / Math.pow(2, bitPosition)) % 2);
            coder.writeBit(bit, field, position);
            position++;
            bitPosition--;
        }
    }

    static function decodeUnsigned(coder:ADRCBINFArithmeticDecoder, field:Int):Float {
        var zeroCount = 0;
        var position = 0;
        while (coder.readBit(field, position) == 0) {
            zeroCount++;
            position++;
            if (zeroCount > 53) throw "ADRCBINF: invalid or oversized Exp-Golomb integer";
        }
        position++;
        var value:Float = 1.0;
        for (_ in 0...zeroCount) {
            value = value * 2.0 + coder.readBit(field, position);
            position++;
        }
        return value - 1.0;
    }

    static inline function zigZagEncode(value:Float):Float {
        return value >= 0 ? value * 2.0 : (-value * 2.0) - 1.0;
    }

    static inline function zigZagDecode(value:Float):Float {
        return value % 2.0 == 0.0 ? value / 2.0 : -((value - 1.0) / 2.0) - 1.0;
    }

    static function asFiniteNumber(value:Dynamic, label:String):Float {
        var number:Float;
        switch (Type.typeof(value)) {
            case TInt:
                number = cast value;
            case TFloat:
                number = cast value;
            default:
                number = Std.parseFloat(Std.string(value));
        }
        if (Math.isNaN(number) || !Math.isFinite(number)) throw 'ADRCBINF: $label must be a finite number';
        return number;
    }

    static function decimalPlaces(value:Float):Int {
        for (places in 0...10) {
            var scale = Math.pow(10, places);
            var scaled = value * scale;
            var rounded = roundFloat(scaled);
            if (Math.abs(scaled - rounded) < 0.0000001) return places;
        }
        throw "ADRCBINF: timestamps and sustains support at most 9 decimal places";
    }

    static function toScaledInteger(value:Float, scale:Float, label:String):Float {
        var scaled = value * scale;
        var rounded = roundFloat(scaled);
        if (Math.abs(scaled - rounded) > 0.0000001 || Math.abs(rounded) > MAX_SAFE_INTEGER) {
            throw 'ADRCBINF: $label cannot be represented exactly at its declared scale';
        }
        return rounded;
    }

    static inline function roundFloat(value:Float):Float {
        return value < 0 ? Math.ffloor(value - 0.5) : Math.ffloor(value + 0.5);
    }

    static function ceilLog2(value:Int):Int {
        var bits = 0;
        var capacity:Float = 1.0;
        while (capacity < value) {
            capacity *= 2.0;
            bits++;
        }
        return bits;
    }

    static inline function maxInt(a:Int, b:Int):Int return a > b ? a : b;

    static function addUInt16(buffer:BytesBuffer, value:Int):Void {
        if (value < 0 || value > 65535) throw "ADRCBINF: uint16 out of range";
        buffer.addByte((value >> 8) & 255);
        buffer.addByte(value & 255);
    }

    static function readUInt16(bytes:Bytes, offset:Int):Int {
        if (offset < 0 || offset + 2 > bytes.length) throw "ADRCBINF: truncated uint16";
        return bytes.get(offset) * 256 + bytes.get(offset + 1);
    }

    static function addUInt32(buffer:BytesBuffer, value:Float):Void {
        if (value < 0 || value > 4294967295.0 || value != Math.ffloor(value)) {
            throw "ADRCBINF: uint32 out of range";
        }
        buffer.addByte(Std.int(Math.ffloor(value / 16777216.0)) & 255);
        buffer.addByte(Std.int(Math.ffloor(value / 65536.0)) & 255);
        buffer.addByte(Std.int(Math.ffloor(value / 256.0)) & 255);
        buffer.addByte(Std.int(value % 256.0) & 255);
    }

    static function readUInt32(bytes:Bytes, offset:Int):Float {
        if (offset < 0 || offset + 4 > bytes.length) throw "ADRCBINF: truncated uint32";
        return bytes.get(offset) * 16777216.0
            + bytes.get(offset + 1) * 65536.0
            + bytes.get(offset + 2) * 256.0
            + bytes.get(offset + 3);
    }

    static function addUInt64(buffer:BytesBuffer, value:Float):Void {
        if (value < 0 || value > MAX_SAFE_INTEGER || value != Math.ffloor(value)) {
            throw "ADRCBINF: uint64 value exceeds exact integer range";
        }
        var high = Math.ffloor(value / 4294967296.0);
        var low = value - high * 4294967296.0;
        addUInt32(buffer, high);
        addUInt32(buffer, low);
    }

    static function readUInt64(bytes:Bytes, offset:Int):Float {
        var high = readUInt32(bytes, offset);
        var low = readUInt32(bytes, offset + 4);
        var value = high * 4294967296.0 + low;
        if (value > MAX_SAFE_INTEGER) throw "ADRCBINF: uint64 exceeds exact integer range";
        return value;
    }

    static inline function unsignedInt(value:Int):Float {
        return value < 0 ? value + 4294967296.0 : value;
    }
}

private typedef ADRCBINFNote = {
    var time:Float;
    var lane:Int;
    var sustain:Float;
}

private typedef ADRCBINFContainer = {
    var metadata:Dynamic;
    var noteCount:Float;
    var payload:Bytes;
}

private class ADRCBINFArithmeticEncoder {
    static inline var HALF:Float = 2147483648.0;
    static inline var QUARTER:Float = 1073741824.0;
    static inline var THREE_QUARTER:Float = 3221225472.0;
    static inline var MAX_VALUE:Float = 4294967295.0;
    static inline var MAX_MODEL_TOTAL:Int = 32768;

    var low:Float = 0.0;
    var high:Float = MAX_VALUE;
    var pending:Int = 0;
    var output:BytesBuffer = new BytesBuffer();
    var currentByte:Int = 0;
    var usedBits:Int = 0;
    var models:IntMap<Array<Int>> = new IntMap();

    public function new() {}

    function model(field:Int, position:Int):Array<Int> {
        var contextPosition = position > 31 ? 31 : position;
        var key = field * 64 + contextPosition;
        var counts = models.get(key);
        if (counts == null) {
            counts = [1, 1];
            models.set(key, counts);
        }
        return counts;
    }

    function putBit(bit:Int):Void {
        currentByte = currentByte * 2 + (bit & 1);
        usedBits++;
        if (usedBits == 8) {
            output.addByte(currentByte);
            currentByte = 0;
            usedBits = 0;
        }
    }

    function putPending(bit:Int):Void {
        putBit(bit);
        var opposite = 1 - bit;
        while (pending > 0) {
            putBit(opposite);
            pending--;
        }
    }

    public function writeBit(bit:Int, field:Int, position:Int):Void {
        var counts = model(field, position);
        var zeros = counts[0];
        var ones = counts[1];
        var total = zeros + ones;
        var span = high - low + 1.0;
        var split = low + Math.ffloor(span * zeros / total) - 1.0;

        if (bit == 0) {
            high = split;
            counts[0]++;
        } else {
            low = split + 1.0;
            counts[1]++;
        }

        while (true) {
            if (high < HALF) {
                putPending(0);
            } else if (low >= HALF) {
                putPending(1);
                low -= HALF;
                high -= HALF;
            } else if (low >= QUARTER && high < THREE_QUARTER) {
                pending++;
                low -= QUARTER;
                high -= QUARTER;
            } else {
                break;
            }
            low *= 2.0;
            high = high * 2.0 + 1.0;
        }

        if (counts[0] + counts[1] >= MAX_MODEL_TOTAL) {
            counts[0] = Std.int(Math.ffloor((counts[0] + 1) / 2));
            counts[1] = Std.int(Math.ffloor((counts[1] + 1) / 2));
            if (counts[0] < 1) counts[0] = 1;
            if (counts[1] < 1) counts[1] = 1;
        }
    }

    public function finish():Bytes {
        pending++;
        putPending(low < QUARTER ? 0 : 1);
        if (usedBits > 0) {
            currentByte *= Std.int(Math.pow(2, 8 - usedBits));
            output.addByte(currentByte);
        }
        return output.getBytes();
    }
}

private class ADRCBINFArithmeticDecoder {
    static inline var HALF:Float = 2147483648.0;
    static inline var QUARTER:Float = 1073741824.0;
    static inline var THREE_QUARTER:Float = 3221225472.0;
    static inline var MAX_VALUE:Float = 4294967295.0;
    static inline var MAX_MODEL_TOTAL:Int = 32768;

    var data:Bytes;
    var bytePosition:Int = 0;
    var bitPosition:Int = 0;
    var code:Float = 0.0;
    var low:Float = 0.0;
    var high:Float = MAX_VALUE;
    var models:IntMap<Array<Int>> = new IntMap();

    public function new(source:Bytes) {
        data = source;
        for (_ in 0...32) code = code * 2.0 + readRawBit();
    }

    function readRawBit():Int {
        if (bytePosition >= data.length) return 0;
        var value = (data.get(bytePosition) >> (7 - bitPosition)) & 1;
        bitPosition++;
        if (bitPosition == 8) {
            bitPosition = 0;
            bytePosition++;
        }
        return value;
    }

    function model(field:Int, position:Int):Array<Int> {
        var contextPosition = position > 31 ? 31 : position;
        var key = field * 64 + contextPosition;
        var counts = models.get(key);
        if (counts == null) {
            counts = [1, 1];
            models.set(key, counts);
        }
        return counts;
    }

    public function readBit(field:Int, position:Int):Int {
        var counts = model(field, position);
        var zeros = counts[0];
        var ones = counts[1];
        var total = zeros + ones;
        var span = high - low + 1.0;
        var split = low + Math.ffloor(span * zeros / total) - 1.0;
        var bit:Int;

        if (code <= split) {
            bit = 0;
            high = split;
            counts[0]++;
        } else {
            bit = 1;
            low = split + 1.0;
            counts[1]++;
        }

        while (true) {
            if (high < HALF) {
                // E1: interval is in the lower half; no subtraction is needed.
            } else if (low >= HALF) {
                code -= HALF;
                low -= HALF;
                high -= HALF;
            } else if (low >= QUARTER && high < THREE_QUARTER) {
                code -= QUARTER;
                low -= QUARTER;
                high -= QUARTER;
            } else {
                break;
            }
            low *= 2.0;
            high = high * 2.0 + 1.0;
            code = code * 2.0 + readRawBit();
        }

        if (counts[0] + counts[1] >= MAX_MODEL_TOTAL) {
            counts[0] = Std.int(Math.ffloor((counts[0] + 1) / 2));
            counts[1] = Std.int(Math.ffloor((counts[1] + 1) / 2));
            if (counts[0] < 1) counts[0] = 1;
            if (counts[1] < 1) counts[1] = 1;
        }
        return bit;
    }
}
