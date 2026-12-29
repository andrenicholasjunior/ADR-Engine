package backend;

import haxe.Int64;

/**
 * Compact storage for chart-editor generated notes.
 *
 * Generated note spam is stored as a small list of runs (start time, time
 * step, decay, lane cycle, sustain, type, count) instead of one row per note.
 * A section with billions of spam notes therefore needs a few kilobytes
 * instead of hundreds of gigabytes. Individual rows are computed on demand
 * for rendering, selection and export, so existing editing and saving code
 * keeps working.
 */
class PackedNoteBuffer
{
	private static inline var INT_MAX_64:Int64 = Int64.ofInt(2147483647);
	private static var MAX_ROWS:Int64 = Int64.make(0x7FFFFFFF, -1); // Int64 maximum
	private static var LEGACY_MATERIALIZE_LIMIT:Int64 = Int64.ofInt(2000000);

	private var runs:Array<SpamRun> = [];
	// runStarts[r] is the global index of the first row in runs[r].
	private var runStarts:Array<Int64> = [];
	private var totalRows:Int64 = Int64.ofInt(0);
	private var typeValues:Array<Dynamic> = [];
	private var typeLookup:Map<String, Int> = new Map<String, Int>();
	private var extraFields:Map<String, Array<Dynamic>> = new Map<String, Array<Dynamic>>();
	private var nonDecreasingTime:Bool = true;
	private var lastTime:Float = -1.0e30;
	private var streamOpen:SpamRun = null;

	/** Legacy Int view. Saturates at Int.MAX_VALUE; never use for exact totals. */
	public var length(get, never):Int;
	/** Exact logical count, safe above 2,147,483,647. */
	public var length64(get, never):Int64;
	/** True while rows are in nondecreasing timestamp order. */
	public var timeOrdered(get, never):Bool;
	/** Number of rows removed by the last collectRowsInRange() overlap pass. */
	public var lastRangeRemoved:Int64 = Int64.ofInt(0);

	private inline function get_length():Int
		return totalRows > INT_MAX_64 ? 2147483647 : Int64.toInt(totalRows);

	private inline function get_length64():Int64
		return totalRows;

	private inline function get_timeOrdered():Bool
		return nonDecreasingTime;

	public function new() {}

	public static inline function toFloat64(v:Int64):Float
		return (v.high : Float) * 4294967296.0 + (v.low : Float);

	private static inline function wrapLane(v:Int):Int
	{
		var out:Int = v % 8;
		if (out < 0) out += 8;
		return out;
	}

	private function rebuildRunStarts():Void
	{
		runStarts = [];
		var at:Int64 = Int64.ofInt(0);
		for (r in runs)
		{
			runStarts.push(at);
			at += r.count;
		}
		totalRows = at;
	}

	private function rebuildRunStartsFrom(index:Int):Void
	{
		if (runStarts.length != runs.length) {
			rebuildRunStarts();
			return;
		}
		var at:Int64 = index <= 0 ? Int64.ofInt(0) : runStarts[index];
		for (i in index...runs.length)
		{
			runStarts[i] = at;
			at += runs[i].count;
		}
	}

	/** Kept for API compatibility. Runs need no capacity reservation. */
	public function reserve(requiredCapacity:Int64):Bool
	{
		if (requiredCapacity < totalRows || requiredCapacity < Int64.ofInt(0) || requiredCapacity > MAX_ROWS) return false;
		return true;
	}

	private function internType(value:Dynamic):Int
	{
		if (value == null) return -1;
		var key:String = (Std.isOfType(value, String) ? 's:' : 'v:') + Std.string(value);
		var existing:Null<Int> = typeLookup.get(key);
		if (existing != null) return existing;
		var index:Int = typeValues.length;
		typeValues.push(value);
		typeLookup.set(key, index);
		return index;
	}

	public function internTypeValue(value:Dynamic):Int
		return internType(value);

	private function locateRun(index:Int64):Int
	{
		var lo:Int = 0;
		var hi:Int = runStarts.length - 1;
		var found:Int = 0;
		while (lo <= hi)
		{
			var mid:Int = (lo + hi) >> 1;
			if (runStarts[mid] <= index)
			{
				found = mid;
				lo = mid + 1;
			}
			else hi = mid - 1;
		}
		return found;
	}

	private function appendRun(run:SpamRun):Void
	{
		runStarts.push(totalRows);
		runs.push(run);
		totalRows += run.count;
		if (run.firstTime < lastTime) nonDecreasingTime = false;
		lastTime = run.timeAt64(run.count - Int64.ofInt(1));
	}

	private static function rotatePattern(pattern:Array<Int>, offset:Int):Array<Int>
	{
		var len:Int = pattern.length;
		if (len <= 1) return pattern.copy();
		var shift:Int = offset % len;
		if (shift < 0) shift += len;
		var out:Array<Int> = [];
		for (i in 0...len) out.push(pattern[(i + shift) % len]);
		return out;
	}

	private static function arithmeticPattern(startLane:Int, laneStep:Int):Array<Int>
	{
		var firstLane:Int = wrapLane(startLane + laneStep);
		var step:Int = wrapLane(laneStep);
		if (step == 0) return [firstLane];
		var g:Int = step;
		var b:Int = 8;
		while (b != 0) { var t:Int = g % b; g = b; b = t; }
		var cycleLen:Int = Std.int(8 / g);
		var out:Array<Int> = [];
		var cur:Int = firstLane;
		for (i in 0...cycleLen)
		{
			out.push(cur);
			cur = wrapLane(cur + laneStep);
		}
		return out;
	}

	private static function decodeRow(run:SpamRun, local:Int64):Array<Dynamic>
	{
		var row:Array<Dynamic> = [run.timeAt64(local), run.laneAt64(local), run.sustain];
		if (run.typeId >= 0) row.push(run.typeId);
		return row;
	}

	public function appendValues(time:Float, lane:Int, sustain:Float, ?noteType:Dynamic):Void
	{
		appendEncoded(time, lane, sustain, internType(noteType));
	}

	/**
	 * Append one row while compressing constant-step lane-pattern runs. Used
	 * when loading split charts back into the editor without per-row runs.
	 */
	public function appendStreamRow(time:Float, lane:Int, sustain:Float, typeId:Int):Bool
	{
		if (totalRows >= MAX_ROWS) return false;
		lane = wrapLane(lane);
		var open:SpamRun = streamOpen;
		if (open != null && open.sustain == sustain && open.typeId == typeId) {
			if (open.count == Int64.ofInt(1)) {
				var gap:Float = time - open.firstTime;
				if (gap > 0) {
					open.step = gap;
					open.pattern = [open.pattern[0], lane];
					open.count = Int64.ofInt(2);
					if (time < lastTime) nonDecreasingTime = false;
					totalRows += Int64.ofInt(1);
					lastTime = time;
					return true;
				}
				if (gap == 0 && lane == open.pattern[0]) {
					open.count += Int64.ofInt(1);
					totalRows += Int64.ofInt(1);
					return true;
				}
			} else {
				var lastIdx:Int64 = open.count - Int64.ofInt(1);
				var expected:Float = open.firstTime + open.step * toFloat64(lastIdx);
				var tol:Float = Math.max(0.000001, Math.abs(open.step) * 0.0001);
				if (Math.abs(time - expected) <= tol) {
					var len:Int = open.pattern.length;
					var idx:Int = Int64.toInt(open.count % Int64.ofInt(len));
					if (lane == open.pattern[idx]) {
						open.count += Int64.ofInt(1);
						if (time < lastTime) nonDecreasingTime = false;
						totalRows += Int64.ofInt(1);
						lastTime = time;
						return true;
					}
					if (len < 8 && open.pattern.indexOf(lane) < 0) {
						open.pattern.push(lane);
						open.count += Int64.ofInt(1);
						if (time < lastTime) nonDecreasingTime = false;
						totalRows += Int64.ofInt(1);
						lastTime = time;
						return true;
					}
				}
			}
		}
		var run:SpamRun = new SpamRun();
		run.count = Int64.ofInt(1);
		run.firstTime = time;
		run.step = 0;
		run.decay = 1.0;
		run.pattern = [lane];
		run.sustain = sustain;
		run.typeId = typeId;
		appendRun(run);
		streamOpen = run;
		return true;
	}

	/** Append one single row without reserving per-row typed arrays. */
	public function appendEncoded(time:Float, lane:Int, sustain:Float, typeId:Int):Bool
	{
		if (totalRows >= MAX_ROWS) return false;
		var run:SpamRun = new SpamRun();
		run.count = Int64.ofInt(1);
		run.firstTime = time;
		run.step = 0;
		run.decay = 1.0;
		run.pattern = [wrapLane(lane)];
		run.sustain = sustain;
		run.typeId = typeId;
		appendRun(run);
		return true;
	}

	/**
	 * Append a generated batch as a single run descriptor. This is O(1) in the
	 * number of notes, so huge spam jobs no longer allocate per-note memory.
	 */
	public function appendGeneratedBatch(count:Int, startTime:Float, startLane:Int, timeStep:Float,
		laneStep:Int, sustain:Float, typeId:Int, lanePattern:Array<Int> = null, patternIndex:Int = 0,
		timeStepDecay:Float = 1.0):Int
	{
		if (count <= 0) return 0;
		var available:Int64 = MAX_ROWS - totalRows;
		if (available <= Int64.ofInt(0)) return 0;
		if (available < Int64.ofInt(count)) count = Int64.toInt(available);
		if (count <= 0) return 0;

		var decay:Float = (timeStepDecay > 0 && timeStepDecay < 1.0) ? timeStepDecay : 1.0;
		var firstTime:Float = startTime + timeStep;
		var normStep:Float = decay < 1.0 ? timeStep * decay : timeStep;
		var pattern:Array<Int>;
		if (lanePattern != null && lanePattern.length > 0)
		{
			var len:Int = lanePattern.length;
			var offset:Int = patternIndex % len;
			if (offset < 0) offset += len;
			pattern = rotatePattern(lanePattern, offset);
		}
		else pattern = arithmeticPattern(startLane, laneStep);

		// Merge consecutive arithmetic batches from the same spam job.
		if (runs.length > 0)
		{
			var last:SpamRun = runs[runs.length - 1];
			if (last.decay == decay && last.sustain == sustain && last.typeId == typeId
				&& sameRotatedPattern(last, pattern))
			{
				var lastTimeValue:Float = last.timeAt64(last.count - Int64.ofInt(1));
				var lastGap:Float = last.gapAfter(last.count - Int64.ofInt(1));
				if (approximatelyEqual(lastTimeValue + lastGap, firstTime))
				{
					var expectedStep:Float = decay == 1.0 ? last.step : last.step * safePow(decay, toFloat64(last.count));
					if (count < 2 || approximatelyEqual(expectedStep, normStep))
					{
						last.count += Int64.ofInt(count);
						totalRows += Int64.ofInt(count);
						lastTime = last.timeAt64(last.count - Int64.ofInt(1));
						return count;
					}
				}
			}
		}

		var run:SpamRun = new SpamRun();
		run.count = Int64.ofInt(count);
		run.firstTime = firstTime;
		run.step = normStep;
		run.decay = decay;
		run.pattern = pattern;
		run.sustain = sustain;
		run.typeId = typeId;
		appendRun(run);
		return count;
	}

	public static function safePow(base:Float, exponent:Float):Float
	{
		if (exponent == 0) return 1;
		if (base <= 0) return 0;
		if (base == 1) return 1;
		if (exponent > 100000.0) return 0;
		var out:Float = Math.pow(base, exponent);
		return Math.isNaN(out) ? 0 : out;
	}

	private static function approximatelyEqual(a:Float, b:Float):Bool
	{
		if (a == b) return true;
		var scale:Float = Math.max(1.0, Math.max(Math.abs(a), Math.abs(b)));
		return Math.abs(a - b) <= scale * 0.000001;
	}

	private static function sameRotatedPattern(last:SpamRun, next:Array<Int>):Bool
	{
		var len:Int = last.pattern.length;
		if (len != next.length) return false;
		var shift:Int = Int64.toInt(last.count % Int64.ofInt(len));
		for (i in 0...len)
			if (next[i] != last.pattern[(i + shift) % len]) return false;
		return true;
	}

	/** Last timestamp committed to this buffer, used to continue a generated batch. */
	public inline function getLastWrittenTime():Float
	{
		if (runs.length == 0) return 0;
		var run:SpamRun = runs[runs.length - 1];
		return run.timeAt64(run.count - Int64.ofInt(1));
	}

	/** Last lane committed to this buffer, used to continue a generated batch. */
	public function getLastWrittenLane():Int
	{
		if (runs.length == 0) return 0;
		var run:SpamRun = runs[runs.length - 1];
		return run.laneAt64(run.count - Int64.ofInt(1));
	}

	public function appendRow(row:Dynamic):Void
	{
		if (row == null || row.length < 2) return;
		var index:Int64 = totalRows;
		var time:Float = row[0] == null ? 0 : row[0];
		var lane:Int = row[1] == null ? 0 : Std.int(row[1]);
		var sustain:Float = row.length > 2 && row[2] != null ? row[2] : 0;
		var noteType:Dynamic = row.length > 3 ? row[3] : null;
		if (!appendEncoded(time, lane, sustain, internType(noteType))) return;
		if (row.length > 4)
		{
			var extras:Array<Dynamic> = [];
			for (i in 4...row.length) extras.push(row[i]);
			extraFields.set(Int64.toStr(index), extras);
		}
	}

	public function getTime64(index:Int64):Float
	{
		if (index < Int64.ofInt(0) || index >= totalRows || runs.length == 0) return 0;
		var r:Int = locateRun(index);
		return runs[r].timeAt64(index - runStarts[r]);
	}

	public function getLane64(index:Int64):Int
	{
		if (index < Int64.ofInt(0) || index >= totalRows || runs.length == 0) return 0;
		var r:Int = locateRun(index);
		return runs[r].laneAt64(index - runStarts[r]);
	}

	public function getSustain64(index:Int64):Float
	{
		if (index < Int64.ofInt(0) || index >= totalRows || runs.length == 0) return 0;
		var r:Int = locateRun(index);
		return runs[r].sustain;
	}

	public inline function getTime(index:Int):Float return getTime64(Int64.ofInt(index));
	public inline function getLane(index:Int):Int return getLane64(Int64.ofInt(index));
	public inline function getSustain(index:Int):Float return getSustain64(Int64.ofInt(index));

	public function getType64(index:Int64):Dynamic
	{
		if (index < Int64.ofInt(0) || index >= totalRows || runs.length == 0) return null;
		var r:Int = locateRun(index);
		var run:SpamRun = runs[r];
		var typeId:Int = run.typeId;
		return typeId >= 0 && typeId < typeValues.length ? typeValues[typeId] : null;
	}

	public function getType(index:Int):Dynamic return getType64(Int64.ofInt(index));

	public inline function hasExtraFields64(index:Int64):Bool
		return extraFields.exists(Int64.toStr(index));

	/** Materialize exactly one row; intended for selection/UI, not bulk export. */
	public function getRow64(index:Int64):Array<Dynamic>
	{
		if (index < Int64.ofInt(0) || index >= totalRows || runs.length == 0) return null;
		var r:Int = locateRun(index);
		var run:SpamRun = runs[r];
		var row:Array<Dynamic> = decodeRow(run, index - runStarts[r]);
		var typeValue:Dynamic = run.typeId >= 0 && run.typeId < typeValues.length ? typeValues[run.typeId] : null;
		if (typeValue != null) row[3] = typeValue;
		var extras:Array<Dynamic> = extraFields.get(Int64.toStr(index));
		if (extras != null) for (extra in extras) row.push(extra);
		return row;
	}

	public function getRow(index:Int):Array<Dynamic> return getRow64(Int64.ofInt(index));

	/**
	 * Find the first row with this time and lane. Returns -1 if not found.
	 * Unlike the old Int search this works above the 32-bit row limit.
	 */
	public function findIndex64(time:Float, lane:Int):Int64
	{
		var targetLane:Int = wrapLane(lane);
		for (r in 0...runs.length)
		{
			var run:SpamRun = runs[r];
			if (run.count <= Int64.ofInt(0)) continue;
			var first:Float = run.firstTime;
			var last:Float = run.timeAt64(run.count - Int64.ofInt(1));
			var eps:Float = 0.0005;
			if (time < first - eps || time > last + eps) continue;

			if (run.step == 0)
			{
				if (Math.abs(first - time) > eps) continue;
				var j:Int64 = firstOccurrenceAtOrAfter(run, targetLane, Int64.ofInt(0));
				if (j >= Int64.ofInt(0) && j < run.count) return runStarts[r] + j;
				continue;
			}

			// Check around the lower-bound index. Equal timestamps can span a
			// plateau in decaying runs, so stop after a bounded local scan.
			var start:Int64 = lowerBoundLocal(run, time - eps);
			var end:Int64 = lowerBoundLocal(run, time + eps);
			if (end <= start) continue;
			var scanEnd:Int64 = end;
			if (scanEnd - start > Int64.ofInt(4096)) scanEnd = start + Int64.ofInt(4096);
			var j:Int64 = start;
			while (j < scanEnd)
			{
				if (run.laneAt64(j) == targetLane && Math.abs(run.timeAt64(j) - time) <= 0.001)
					return runStarts[r] + j;
				j += Int64.ofInt(1);
			}
		}
		return Int64.ofInt(-1);
	}

	public function find(time:Float, lane:Int):Int
	{
		var index:Int64 = findIndex64(time, lane);
		if (index < Int64.ofInt(0) || index > INT_MAX_64) return -1;
		return Int64.toInt(index);
	}

	private function firstOccurrenceAtOrAfter(run:SpamRun, lane:Int, localStart:Int64):Int64
	{
		if (run.pattern.length == 0 || run.count <= Int64.ofInt(0)) return Int64.ofInt(-1);
		if (localStart < Int64.ofInt(0)) localStart = Int64.ofInt(0);
		if (localStart >= run.count) return Int64.ofInt(-1);
		var len:Int = run.pattern.length;
		var mod:Int = Int64.toInt(localStart % Int64.ofInt(len));
		for (d in 0...len)
		{
			if (run.pattern[(mod + d) % len] == lane)
			{
				var j:Int64 = localStart + Int64.ofInt(d);
				return j < run.count ? j : Int64.ofInt(-1);
			}
		}
		return Int64.ofInt(-1);
	}

	private function lowerBoundLocal(run:SpamRun, time:Float):Int64
	{
		if (run.count <= Int64.ofInt(0)) return Int64.ofInt(0);
		if (run.step == 0)
			return run.firstTime >= time ? Int64.ofInt(0) : run.count;
		if (run.decay == 1.0)
		{
			var offset:Float = (time - run.firstTime) / run.step;
			if (offset <= 0) return Int64.ofInt(0);
			var countF:Float = toFloat64(run.count);
			if (offset >= countF) return run.count;
			var j:Float = Math.fceil(offset - 1e-12);
			var jj:Int64 = Int64.fromFloat(j);
			if (jj < Int64.ofInt(0)) jj = Int64.ofInt(0);
			if (jj > run.count) jj = run.count;
			while (jj > Int64.ofInt(0) && run.timeAt64(jj - Int64.ofInt(1)) >= time) jj -= Int64.ofInt(1);
			while (jj < run.count && run.timeAt64(jj) < time) jj += Int64.ofInt(1);
			return jj;
		}
		var lo:Int64 = Int64.ofInt(0);
		var hi:Int64 = run.count;
		var two:Int64 = Int64.ofInt(2);
		while (lo < hi)
		{
			var mid:Int64 = lo + (hi - lo) / two;
			if (run.timeAt64(mid) < time) lo = mid + Int64.ofInt(1);
			else hi = mid;
		}
		return lo;
	}

	/** Find the first row at or after a timestamp; returns -1 if rows are not sorted. */
	public function lowerBoundTime(time:Float):Int64
	{
		if (!nonDecreasingTime) return Int64.ofInt(-1);
		var lo:Int64 = Int64.ofInt(0);
		var hi:Int64 = totalRows;
		var two:Int64 = Int64.ofInt(2);
		while (lo < hi)
		{
			var mid:Int64 = lo + (hi - lo) / two;
			if (getTime64(mid) < time) lo = mid + Int64.ofInt(1);
			else hi = mid;
		}
		return lo;
	}

	private function splitRunAt(runIndex:Int, localIndex:Int64):Bool
	{
		var run:SpamRun = runs[runIndex];
		if (localIndex <= Int64.ofInt(0) || localIndex >= run.count) return false;
		var suffix:SpamRun = new SpamRun();
		suffix.count = run.count - localIndex;
		suffix.firstTime = run.timeAt64(localIndex);
		suffix.step = run.decay == 1.0 ? run.step : run.step * safePow(run.decay, toFloat64(localIndex));
		suffix.decay = run.decay;
		suffix.pattern = rotatePattern(run.pattern, Int64.toInt(localIndex % Int64.ofInt(run.pattern.length)));
		suffix.sustain = run.sustain;
		suffix.typeId = run.typeId;
		run.count = localIndex;
		runs.insert(runIndex + 1, suffix);
		rebuildRunStartsFrom(runIndex);
		return true;
	}

	/** Remove one row at an exact 64-bit index. */
	public function removeAt64(index:Int64):Bool
	{
		if (index < Int64.ofInt(0) || index >= totalRows || runs.length == 0) return false;
		var r:Int = locateRun(index);
		var local:Int64 = index - runStarts[r];
		var run:SpamRun = runs[r];
		if (run.count == Int64.ofInt(1))
		{
			runs.splice(r, 1);
		}
		else if (local == Int64.ofInt(0))
		{
			var nextTime:Float = run.timeAt64(Int64.ofInt(1));
			var nextStep:Float = run.decay == 1.0 ? run.step : run.step * run.decay;
			run.pattern = rotatePattern(run.pattern, 1);
			run.firstTime = nextTime;
			run.step = nextStep;
			run.count -= Int64.ofInt(1);
		}
		else if (local == run.count - Int64.ofInt(1))
		{
			run.count -= Int64.ofInt(1);
		}
		else
		{
			var oldFirst:Float = run.firstTime;
			var oldStep:Float = run.step;
			var oldDecay:Float = run.decay;
			var oldPattern:Array<Int> = run.pattern;
			var oldSustain:Float = run.sustain;
			var oldType:Int = run.typeId;
			var suffixStart:Int64 = local + Int64.ofInt(1);
			var suffix:SpamRun = new SpamRun();
			suffix.count = run.count - suffixStart;
			suffix.firstTime = oldDecay == 1.0
				? oldFirst + oldStep * toFloat64(suffixStart)
				: oldFirst + oldStep * (safePow(oldDecay, toFloat64(suffixStart)) - 1) / (oldDecay - 1);
			suffix.step = oldDecay == 1.0 ? oldStep : oldStep * safePow(oldDecay, toFloat64(suffixStart));
			suffix.decay = oldDecay;
			suffix.pattern = rotatePattern(oldPattern, Int64.toInt(suffixStart % Int64.ofInt(oldPattern.length)));
			suffix.sustain = oldSustain;
			suffix.typeId = oldType;
			run.count = local;
			runs.insert(r + 1, suffix);
		}
		extraFields.remove(Int64.toStr(index));
		// Re-key extra fields that came after the removed row.
		var stale:Array<String> = [];
		for (key in extraFields.keys())
		{
			var oldIndex:Int64 = Int64.parseString(key);
			if (oldIndex > index) stale.push(key);
		}
		if (stale.length > 0)
		{
			var moved:Array<{key:String, value:Array<Dynamic>}> = [];
			for (key in stale)
			{
				var oldIndex:Int64 = Int64.parseString(key);
				moved.push({key: key, value: extraFields.get(key)});
				extraFields.remove(key);
			}
			for (item in moved)
			{
				var oldIndex:Int64 = Int64.parseString(item.key);
				extraFields.set(Int64.toStr(oldIndex - Int64.ofInt(1)), item.value);
			}
		}
		rebuildRunStarts();
		nonDecreasingTime = false;
		return true;
	}

	public function removeAt(index:Int):Bool
		return removeAt64(Int64.ofInt(index));

	public function takeAt64(index:Int64):Array<Dynamic>
	{
		var row:Array<Dynamic> = getRow64(index);
		if (row == null || !removeAt64(index)) return null;
		return row;
	}

	public function takeAt(index:Int):Array<Dynamic>
		return takeAt64(Int64.ofInt(index));

	/** Truncate to an earlier logical row count. */
	public function truncateTo(targetLength:Int64):Bool
	{
		if (targetLength < Int64.ofInt(0) || targetLength > totalRows) return false;
		if (targetLength == totalRows) return true;
		while (runs.length > 0)
		{
			var r:Int = runs.length - 1;
			var start:Int64 = runStarts[r];
			if (start >= targetLength)
			{
				runs.pop();
				runStarts.pop();
				continue;
			}
			var keep:Int64 = targetLength - start;
			runs[r].count = keep;
			break;
		}
		rebuildRunStarts();
		var stale:Array<String> = [];
		for (key in extraFields.keys())
		{
			var rowIndex:Int64 = Int64.parseString(key);
			if (rowIndex >= targetLength) stale.push(key);
		}
		for (key in stale) extraFields.remove(key);
		if (totalRows > Int64.ofInt(0)) lastTime = getTime64(totalRows - Int64.ofInt(1));
		else lastTime = -1.0e30;
		return true;
	}

	public function shiftTimes(delta:Float):Void
	{
		for (run in runs) run.firstTime += delta;
		if (totalRows > Int64.ofInt(0)) lastTime = getTime64(totalRows - Int64.ofInt(1));
		nonDecreasingTime = false;
	}

	public function stretchFrom(minimumTime:Float, sectionStart:Float, multiplier:Float):Void
	{
		var newRuns:Array<SpamRun> = [];
		for (run in runs)
		{
			var rawFirst:Float = sectionStart + (run.firstTime - sectionStart) * multiplier;
			var rawStep:Float = run.step * multiplier;
			var rawDecay:Float = run.decay;
			var countF:Float = toFloat64(run.count);
			// Find the first row whose stretched time is above the minimum.
			var cut:Int64;
			if (rawStep == 0 || rawFirst > minimumTime)
				cut = Int64.ofInt(0);
			else
			{
				// Binary search for the first row above minimumTime.
				var lo:Int64 = Int64.ofInt(0);
				var hi:Int64 = run.count;
				while (lo < hi)
				{
					var mid:Int64 = lo + (hi - lo) / Int64.ofInt(2);
					var timeValue:Float = rawDecay == 1.0
						? rawFirst + rawStep * toFloat64(mid)
						: rawFirst + rawStep * (safePow(rawDecay, toFloat64(mid)) - 1) / (rawDecay - 1);
					if (timeValue <= minimumTime) lo = mid + Int64.ofInt(1);
					else hi = mid;
				}
				cut = lo;
			}
			if (cut > run.count) cut = run.count;
			if (cut > Int64.ofInt(0))
			{
				var prefix:SpamRun = new SpamRun();
				prefix.count = cut;
				prefix.firstTime = minimumTime;
				prefix.step = 0;
				prefix.decay = 1.0;
				prefix.pattern = run.pattern.copy();
				prefix.sustain = run.sustain * multiplier;
				prefix.typeId = run.typeId;
				newRuns.push(prefix);
			}
			if (cut < run.count)
			{
				var suffix:SpamRun = new SpamRun();
				suffix.count = run.count - cut;
				suffix.firstTime = cut == Int64.ofInt(0)
					? Math.max(minimumTime, rawFirst)
					: Math.max(minimumTime, rawDecay == 1.0
						? rawFirst + rawStep * toFloat64(cut)
						: rawFirst + rawStep * (safePow(rawDecay, toFloat64(cut)) - 1) / (rawDecay - 1));
				var stepAtCut:Float = rawDecay == 1.0 ? rawStep : rawStep * safePow(rawDecay, toFloat64(cut));
				suffix.step = stepAtCut;
				suffix.decay = rawDecay;
				var len:Int = run.pattern.length;
				suffix.pattern = len > 0 ? rotatePattern(run.pattern, Int64.toInt(cut % Int64.ofInt(len))) : run.pattern.copy();
				suffix.sustain = run.sustain * multiplier;
				suffix.typeId = run.typeId;
				newRuns.push(suffix);
			}
		}
		runs = newRuns;
		rebuildRunStarts();
		if (totalRows > Int64.ofInt(0)) lastTime = getTime64(totalRows - Int64.ofInt(1));
		nonDecreasingTime = false;
	}

	public function swapSides():Void
	{
		for (run in runs)
			for (i in 0...run.pattern.length) run.pattern[i] = wrapLane(run.pattern[i] + 4);
	}

	public function mirrorLanes():Void
	{
		for (run in runs)
		{
			for (i in 0...run.pattern.length)
			{
				var original:Int = run.pattern[i];
				var lane:Int = 3 - (original % 4);
				if (original > 3) lane += 4;
				run.pattern[i] = lane;
			}
		}
	}

	public function duetTo(target:PackedNoteBuffer):Void
	{
		if (target == null) return;
		var limit:Int64 = totalRows < LEGACY_MATERIALIZE_LIMIT ? totalRows : LEGACY_MATERIALIZE_LIMIT;
		var i:Int64 = Int64.ofInt(0);
		while (i < limit)
		{
			var lane:Int = getLane64(i);
			var newLane:Int = lane > 3 ? lane - 4 : lane + 4;
			target.appendValues(getTime64(i), newLane, getSustain64(i), getType64(i));
			i += Int64.ofInt(1);
		}
	}

	/**
	 * Add rows inside [from, to) up to maxRows to `out`.
	 * When overlapMs > 0, rows that are closer than overlapMs to the last kept
	 * row in the same lane are skipped (removed from rendering, not storage).
	 */
	public function collectRowsInRange(from:Float, to:Float, maxRows:Int, overlapMs:Float,
		laneLast:Array<Float>, out:Array<Array<Dynamic>>):Int
	{
		lastRangeRemoved = Int64.ofInt(0);
		if (maxRows <= 0) return 0;
		var added:Int = 0;
		for (run in runs)
		{
			if (added >= maxRows) break;
			if (run.count <= Int64.ofInt(0)) continue;
			var lastTimeValue:Float = run.timeAt64(run.count - Int64.ofInt(1));
			if (lastTimeValue < from || run.firstTime >= to) continue;
			var start:Int64 = lowerBoundLocal(run, from);
			var end:Int64 = lowerBoundLocal(run, to);
			if (end <= start) continue;

			if (overlapMs <= 0 || laneLast == null)
			{
				var j:Int64 = start;
				while (j < end && added < maxRows)
				{
					var row:Array<Dynamic> = decodeRow(run, j);
					var typeValue:Dynamic = run.typeId >= 0 && run.typeId < typeValues.length ? typeValues[run.typeId] : null;
					if (typeValue != null) row[3] = typeValue;
					out.push(row);
					added++;
					j += Int64.ofInt(1);
				}
			}
			else
			{
				var lanes:Array<Int> = [];
				for (lane in run.pattern) if (!lanes.contains(lane)) lanes.push(lane);
				for (lane in lanes)
				{
					if (added >= maxRows) break;
					var j:Int64 = firstOccurrenceAtOrAfter(run, lane, start);
					while (j >= Int64.ofInt(0) && j < end && added < maxRows)
					{
						var t:Float = run.timeAt64(j);
						var last:Float = (lane >= 0 && lane < laneLast.length) ? laneLast[lane] : Math.NEGATIVE_INFINITY;
						if (overlapMs > 0 && last > Math.NEGATIVE_INFINITY && t - last < overlapMs)
						{
							var threshold:Float = last + overlapMs;
							var minLocal:Int64 = lowerBoundLocal(run, threshold);
							var nextStart:Int64 = minLocal > j ? minLocal : j + Int64.ofInt(1);
							var nextJ:Int64 = firstOccurrenceAtOrAfter(run, lane, nextStart);
							var stopJ:Int64 = nextJ >= Int64.ofInt(0) ? nextJ : end;
							if (stopJ > end) stopJ = end;
							var skippedOcc:Float = countLaneOccurrencesBetween(run, lane, j, stopJ);
							lastRangeRemoved += Int64.fromFloat(skippedOcc);
							j = nextJ;
							continue;
						}
						var row:Array<Dynamic> = decodeRow(run, j);
						var typeValue:Dynamic = run.typeId >= 0 && run.typeId < typeValues.length ? typeValues[run.typeId] : null;
						if (typeValue != null) row[3] = typeValue;
						out.push(row);
						added++;
						if (lane >= 0 && lane < laneLast.length) laneLast[lane] = t;
						var minLocal2:Int64 = lowerBoundLocal(run, t + overlapMs);
						var nextStart2:Int64 = minLocal2 > j ? minLocal2 : j + Int64.ofInt(1);
						j = firstOccurrenceAtOrAfter(run, lane, nextStart2);
					}
				}
			}
		}
		return added;
	}

	/**
	 * Emit kept rows for every run, honoring the overlap window per lane.
	 * Used by editor playtest to feed NoteForge without expanding rows the
	 * overlap filter would hide. Returns -1 when more than maxRows are kept.
	 */
	public function appendRowsWithOverlap(overlapMs:Float, maxRows:Int,
		emit:Float->Int->Float->Void):Int
	{
		if (maxRows <= 0 || runs.length == 0) return 0;
		var laneLast:Array<Float> = [];
		for (_ in 0...8) laneLast.push(Math.NEGATIVE_INFINITY);
		var emitted:Int = 0;
		for (run in runs)
		{
			if (run.count <= Int64.ofInt(0) || run.pattern.length == 0) continue;
			var lanes:Array<Int> = [];
			for (lane in run.pattern) if (!lanes.contains(lane)) lanes.push(lane);
			for (lane in lanes)
			{
				if (lane < 0 || lane >= 8) continue;
				var startLocal:Int64 = Int64.ofInt(0);
				if (overlapMs > 0 && laneLast[lane] > Math.NEGATIVE_INFINITY)
					startLocal = lowerBoundLocal(run, laneLast[lane] + overlapMs);
				var j:Int64 = firstOccurrenceAtOrAfter(run, lane, startLocal);
				while (j >= Int64.ofInt(0) && j < run.count)
				{
					if (emitted >= maxRows) return -1;
					var t:Float = run.timeAt64(j);
					if (overlapMs > 0 && laneLast[lane] > Math.NEGATIVE_INFINITY && t - laneLast[lane] < overlapMs)
					{
						j = firstOccurrenceAtOrAfter(run, lane, lowerBoundLocal(run, laneLast[lane] + overlapMs));
						continue;
					}
					emit(t, lane, run.sustain);
					emitted++;
					if (overlapMs > 0)
					{
						laneLast[lane] = t;
						var nextLocal:Int64 = lowerBoundLocal(run, t + overlapMs);
						if (nextLocal <= j) nextLocal = j + Int64.ofInt(1);
						j = firstOccurrenceAtOrAfter(run, lane, nextLocal);
					}
					else
						j = firstOccurrenceAtOrAfter(run, lane, j + Int64.ofInt(1));
				}
			}
		}
		return emitted;
	}

	/**
	 * Emit kept rows that start before cutoffMs. Each kept row gets the count
	 * of same-lane run notes that overlap removal hides after it. Used by
	 * editor playtest so huge generated runs stay compact under the row budget.
	 * Returns -1 when maxRows is reached, otherwise the number of rows emitted.
	 */
	public function appendOverlappedRowsBefore(cutoffMs:Float, overlapMs:Float, laneLast:Array<Float>,
		maxRows:Int, emit:Float->Int->Float->Float->Void):Int
	{
		if (maxRows <= 0) return -1;
		var emitted:Int = 0;
		for (run in runs)
		{
			if (run.count <= Int64.ofInt(0) || run.pattern.length == 0) continue;
			var lanes:Array<Int> = [];
			for (lane in run.pattern) if (!lanes.contains(lane)) lanes.push(lane);
			var len:Int = run.pattern.length;
			for (lane in lanes)
			{
				if (lane < 0 || lane >= laneLast.length) continue;
				var positions:Array<Int> = [];
				for (p in 0...len) if (run.pattern[p] == lane) positions.push(p);
				if (positions.length == 0) continue;
				var firstLocal:Int64 = Int64.ofInt(0);
				if (overlapMs > 0 && laneLast[lane] > Math.NEGATIVE_INFINITY)
					firstLocal = lowerBoundLocal(run, laneLast[lane] + overlapMs);
				var j:Int64 = firstOccurrenceAtOrAfter(run, lane, firstLocal);
				while (j >= Int64.ofInt(0) && j < run.count)
				{
					var t:Float = run.timeAt64(j);
					if (t >= cutoffMs) break;
					if (emitted >= maxRows) return -1;
					var count:Float = 1;
					if (overlapMs > 0)
					{
						var nextOrd:Float = ordinalAtOrAfterLocal(run, positions, len, lowerBoundLocal(run, t + overlapMs));
						var occOrd:Float = occurrencesBefore(run, positions, len, j);
						count = nextOrd - occOrd;
						if (count < 1) count = 1;
					}
					emit(t, lane, run.sustain, count);
					emitted++;
					laneLast[lane] = t;
					if (overlapMs > 0)
					{
						var nextLocal:Int64 = lowerBoundLocal(run, t + overlapMs);
						if (nextLocal <= j) nextLocal = j + Int64.ofInt(1);
						var nextJ:Int64 = firstOccurrenceAtOrAfter(run, lane, nextLocal);
						if (nextJ <= j) nextJ = firstOccurrenceAtOrAfter(run, lane, j + Int64.ofInt(1));
						j = nextJ;
					}
					else j = firstOccurrenceAtOrAfter(run, lane, j + Int64.ofInt(1));
				}
			}
		}
		return emitted;
	}

	/**
	 * Count notes removed by the overlap window and update per-lane last-kept
	 * times. Arithmetic runs use a fast jump loop with a work cap so billions
	 * of notes do not freeze the editor.
	 */
	public function countOverlapRemoved(overlapMs:Float, laneLast:Array<Float>):Int64
	{
		if (overlapMs <= 0)
		{
			if (laneLast != null)
			{
				for (run in runs)
				{
					var lanes:Array<Int> = [];
					for (lane in run.pattern) if (!lanes.contains(lane)) lanes.push(lane);
					for (lane in lanes)
					{
						if (lane < 0 || lane >= laneLast.length) continue;
						var lastOcc:Int64 = lastOccurrenceBefore(run, lane, run.count);
						if (lastOcc >= Int64.ofInt(0)) laneLast[lane] = Math.max(laneLast[lane], run.timeAt64(lastOcc));
					}
				}
			}
			return Int64.ofInt(0);
		}

		var removed:Float = 0.0;
		for (run in runs)
		{
			if (run.count <= Int64.ofInt(0) || run.pattern.length == 0) continue;
			var len:Int = run.pattern.length;
			var lanes:Array<Int> = [];
			for (lane in run.pattern) if (!lanes.contains(lane)) lanes.push(lane);
			for (lane in lanes)
			{
				if (lane < 0 || lane >= laneLast.length) continue;
				var positions:Array<Int> = [];
				for (i in 0...len) if (run.pattern[i] == lane) positions.push(i);
				var m:Int = positions.length;
				if (m == 0) continue;
				var totalOcc:Float = occurrencesBefore(run, positions, len, run.count);
				if (totalOcc <= 0) continue;

				var threshold:Float = laneLast[lane] + overlapMs;
				var minLocal:Int64 = lowerBoundLocal(run, threshold);
				var t0:Float = ordinalAtOrAfterLocal(run, positions, len, minLocal);
				if (t0 >= totalOcc)
				{
					removed += totalOcc;
					continue;
				}
				removed += t0;
				var kept:Float = 0.0;
				var t:Float = t0;
				var remainingAfterStart:Float = totalOcc - t0;

				// One occurrence per pattern cycle (the common 4k/8k spread
				// pattern) is an exact arithmetic progression. Solve it directly
				// so billions of notes do not need a simulation loop.
				if (run.decay == 1.0 && m == 1)
				{
					var cycleGap:Float = len * run.step;
					var stride:Float = 1;
					if (cycleGap > 0 && overlapMs > cycleGap) stride = Math.fceil(overlapMs / cycleGap - 0.000000001);
					if (stride < 1) stride = 1;
					var keptCount:Float = Math.ffloor((remainingAfterStart - 1) / stride) + 1;
					removed += remainingAfterStart - keptCount;
					var lastOrdinal:Float = t0 + (keptCount - 1) * stride;
					laneLast[lane] = timeOfOrdinal(run, positions, len, lastOrdinal);
					continue;
				}

				if (run.decay == 1.0)
				{
					var minGap:Float = Math.POSITIVE_INFINITY;
					for (i in 0...m)
					{
						var a:Int = positions[i];
						var b:Int = i + 1 < m ? positions[i + 1] : positions[0] + len;
						var gap:Float = (b - a) * run.step;
						if (gap < minGap) minGap = gap;
					}
					if (minGap >= overlapMs)
					{
						// Every occurrence after the first allowed one is kept.
						laneLast[lane] = timeOfOrdinal(run, positions, len, totalOcc - 1);
						continue;
					}
					var guard:Int = 0;
					var guardMax:Int = 2000000;
					var lastKeptTime:Float = laneLast[lane];
					while (t < totalOcc && guard < guardMax)
					{
						var tt:Float = timeOfOrdinal(run, positions, len, t);
						laneLast[lane] = tt;
						lastKeptTime = tt;
						kept++;
						var nextAllowed:Float = tt + overlapMs;
						var nextLocal:Int64 = lowerBoundLocal(run, nextAllowed);
						var nextT:Float = ordinalAtOrAfterLocal(run, positions, len, nextLocal);
						if (nextT <= t) nextT = t + 1;
						t = nextT;
						guard++;
					}
					if (t < totalOcc)
					{
						// Repeated-lane patterns fall back to a mean-gap estimate
						// after the work cap.
						var meanGap:Float = len * run.step / m;
						var estStride:Float = 1;
						if (meanGap > 0 && overlapMs > meanGap) estStride = Math.fceil(overlapMs / meanGap - 0.000000001);
						var remaining:Float = totalOcc - t;
						var estKept:Float = Math.ffloor((remaining - 1) / estStride) + 1;
						kept += estKept;
						laneLast[lane] = timeOfOrdinal(run, positions, len, Math.min(totalOcc - 1, t + (estKept - 1) * estStride));
					}
				}
				else
				{
					var guard:Int = 0;
					var guardMax:Int = 200000;
					var lastKeptTime:Float = laneLast[lane];
					while (t < totalOcc && guard < guardMax)
					{
						var tt:Float = timeOfOrdinal(run, positions, len, t);
						laneLast[lane] = tt;
						lastKeptTime = tt;
						kept++;
						var nextAllowed:Float = tt + overlapMs;
						var nextLocal:Int64 = lowerBoundLocal(run, nextAllowed);
						var nextT:Float = ordinalAtOrAfterLocal(run, positions, len, nextLocal);
						if (nextT <= t) nextT = t + 1;
						t = nextT;
						guard++;
					}
					if (t < totalOcc)
					{
						var remaining:Float = totalOcc - t;
						var lastTimeValue:Float = timeOfOrdinal(run, positions, len, totalOcc - 1);
						var span:Float = Math.max(0, lastTimeValue - lastKeptTime);
						var estKept:Float = overlapMs > 0 ? Math.min(remaining, Math.fceil(span / overlapMs)) : remaining;
						kept += estKept;
						laneLast[lane] = timeOfOrdinal(run, positions, len, Math.min(totalOcc - 1, t + estKept - 1));
					}
				}
				removed += remainingAfterStart - kept;
			}
		}
		return Int64.fromFloat(removed > 0 ? Math.ffloor(removed) : 0.0);
	}

	private function countLaneOccurrencesBetween(run:SpamRun, lane:Int, a:Int64, b:Int64):Float
	{
		if (b <= a || run.pattern.length == 0) return 0;
		var positions:Array<Int> = [];
		for (i in 0...run.pattern.length) if (run.pattern[i] == lane) positions.push(i);
		if (positions.length == 0) return 0;
		return occurrencesBefore(run, positions, run.pattern.length, b)
			- occurrencesBefore(run, positions, run.pattern.length, a);
	}

	private function lastOccurrenceBefore(run:SpamRun, lane:Int, limit:Int64):Int64
	{
		if (lane < 0 || lane >= 8 || run.pattern.length == 0 || limit <= Int64.ofInt(0)) return Int64.ofInt(-1);
		var len:Int = run.pattern.length;
		var start:Int64 = limit - Int64.ofInt(1);
		var mod:Int = Int64.toInt(start % Int64.ofInt(len));
		for (d in 0...len)
		{
			var idx:Int = (mod - d + len * 2) % len;
			if (run.pattern[idx] == lane)
			{
				var j:Int64 = start - Int64.ofInt(d);
				if (j >= Int64.ofInt(0) && j < limit) return j;
			}
		}
		return Int64.ofInt(-1);
	}

	private function occurrencesBefore(run:SpamRun, positions:Array<Int>, len:Int, count:Int64):Float
	{
		var countF:Float = toFloat64(count);
		var cycles:Float = Math.ffloor(countF / len);
		var rem:Float = countF - cycles * len;
		var extra:Int = 0;
		for (p in positions) if (p < rem) extra++;
		return cycles * positions.length + extra;
	}

	private function ordinalAtOrAfterLocal(run:SpamRun, positions:Array<Int>, len:Int, localIndex:Int64):Float
	{
		var localF:Float = toFloat64(localIndex);
		if (localF < 0) localF = 0;
		var cycles:Float = Math.ffloor(localF / len);
		var rem:Float = localF - cycles * len;
		for (i in 0...positions.length)
			if (positions[i] >= rem) return cycles * positions.length + i;
		return (cycles + 1) * positions.length;
	}

	private function timeOfOrdinal(run:SpamRun, positions:Array<Int>, len:Int, ordinal:Float):Float
	{
		var m:Int = positions.length;
		var cycles:Float = Math.ffloor(ordinal / m);
		var rem:Int = Std.int(ordinal - cycles * m);
		if (rem < 0) rem = 0;
		if (rem >= m) rem = m - 1;
		var local:Float = cycles * len + positions[rem];
		return run.timeAtFloat(local);
	}

	/** Legacy expansion API. Deliberately bounded to avoid huge RAM copies. */
	public function appendRowsTo(target:Array<Dynamic>):Void
	{
		if (target == null || totalRows > LEGACY_MATERIALIZE_LIMIT) return;
		var i:Int64 = Int64.ofInt(0);
		while (i < totalRows)
		{
			target.push(getRow64(i));
			i += Int64.ofInt(1);
		}
	}

	public function toRows():Array<Dynamic>
	{
		var result:Array<Dynamic> = [];
		appendRowsTo(result);
		return result;
	}

	public function getEstimatedAllocatedBytes():Float
	{
		var bytes:Float = runs.length * 96.0;
		for (run in runs) bytes += run.pattern.length * 4.0;
		return bytes;
	}

	public function getAllocatedChunkCount():Int return runs.length;

	public function clear():Void
	{
		runs = [];
		runStarts = [];
		totalRows = Int64.ofInt(0);
		typeValues = [];
		typeLookup = new Map<String, Int>();
		extraFields = new Map<String, Array<Dynamic>>();
		nonDecreasingTime = true;
		lastTime = -1.0e30;
		streamOpen = null;
		lastRangeRemoved = Int64.ofInt(0);
	}
}

private class SpamRun
{
	public var count:Int64 = Int64.ofInt(0);
	public var firstTime:Float = 0;
	// Gap between row 0 and row 1. Later gaps multiply by decay.
	public var step:Float = 0;
	public var decay:Float = 1.0;
	public var pattern:Array<Int> = [0];
	public var sustain:Float = 0;
	public var typeId:Int = -1;

	public function new() {}

	public inline function timeAtFloat(j:Float):Float
	{
		if (j <= 0) return firstTime;
		if (step == 0) return firstTime;
		if (decay == 1.0) return firstTime + step * j;
		var p:Float = Math.pow(decay, j);
		if (p <= 0) p = 0;
		return firstTime + step * (p - 1) / (decay - 1);
	}

	public inline function timeAt64(j:Int64):Float
	{
		if (j <= Int64.ofInt(0)) return firstTime;
		return timeAtFloat(PackedNoteBuffer.toFloat64(j));
	}

	public inline function laneAt64(j:Int64):Int
	{
		if (pattern.length == 0) return 0;
		var idx:Int = Int64.toInt(j % Int64.ofInt(pattern.length));
		if (idx < 0) idx += pattern.length;
		return pattern[idx];
	}

	public function gapAfter(j:Int64):Float
	{
		if (step == 0) return 0;
		if (decay == 1.0) return step;
		return step * PackedNoteBuffer.safePow(decay, PackedNoteBuffer.toFloat64(j));
	}
}
