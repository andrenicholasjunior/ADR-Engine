package adr.noteforge;

import openfl.Vector;
import openfl.geom.ColorTransform;
import flixel.FlxBasic;
import flixel.FlxCamera;
import flixel.graphics.FlxGraphic;
import flixel.graphics.frames.FlxFrame;
import flixel.graphics.tile.FlxDrawQuadsItem;
import flixel.math.FlxMatrix;
import flixel.math.FlxRect;
import adr.noteforge.NoteForgeBlock.LaneData;

// flixel quads, raw openfl drawQuads gave us black squares lol
@:access(flixel.graphics.tile.FlxDrawQuadsItem)
class NoteForgeRenderLayer extends FlxBasic
{
	static inline var CONFIRM_FPS:Float = 24;
	// Above this many visible rows in one lane, merge the overlapping stack into
	// one strip quad. Every row in the span is still counted and represented.
	static inline var DENSE_LANE_THRESHOLD:Int = 192;
	// Upper limit for individual note quads in one frame. Lanes that do not fit
	// are merged heaviest-first until the total is under the budget.
	static inline var NOTE_QUAD_BUDGET:Int = 512;
	// Even when dense merging is disabled, a lane never needs more note heads
	// than there are pixels in its visible span. Rows that would land on the
	// same pixels are skipped with a binary-search jump, so extreme charts draw
	// the same overlapping stack without submitting 100k+ quads per frame.
	static inline var LANE_VISUAL_BUDGET:Int = 192;
	#if (openfl >= "8.5.0")
	inline static var VERTICES_PER_QUAD:Int = 4;
	#else
	inline static var VERTICES_PER_QUAD:Int = 6;
	#end

	public var store:NoteForgeStore;
	public var skin(default, null):NoteForgeNoteSkin;

	public var downscroll:Bool = false;
	public var pxPerMs:Float = 0.45;

	public var skipPx:Float = 1;
	public var gpuRendering:Bool = false;
	public var gpuSongTime:Float = 0;
	var gpu:NoteForgeGpuRenderer = null;
	public var denseOptimizer:Bool = true;
	// Explicit overlap removal window in milliseconds. When > 0, the chart
	// builder already removed overlapping rows and the renderer must draw every
	// kept row instead of running the automatic pixel/dense skip heuristics.
	public var overlapMs:Float = 0;
	// Adaptive overlap culling: skips note heads that would land on the same
	// pixels in very dense lanes, independent of denseOptimizer.
	public var overlapCull:Bool = true;
	public var smooth:Bool = false;

	public var strumX:Array<Float> = [];
	public var strumY:Float = 50;

	public var farY:Float = 720;

	public var showNotes:Bool = true;
	// PlayState uses the standard StrumNote sprites as a separate topmost layer.
	// Keep this false there to avoid drawing a second, batched set of receptors.
	public var showStrums:Bool = true;
	public var drawHolds:Bool = true;
	public var showOpponent:Bool = true;
	public var lightOpp:Bool = true;
	public var lightPlayer:Bool = true;

	public var litMs:Float = 150;

	public var stepMs:Float = 150;
	public var splashPlayer:Bool = true;
	public var splashOpp:Bool = false;

	public var drawnNotes(default, null):Int = 0;
	public var skippedNotes(default, null):Float = 0;
	public var maxDrawn(default, null):Int = 0;
	public var maxSkipped(default, null):Float = 0;
	public var compactedNotes(default, null):Float = 0;
	public var maxCompacted(default, null):Float = 0;

	var graphic:FlxGraphic;
	var frames:Array<FlxFrame> = [];
	var mtx:FlxMatrix = new FlxMatrix();
	var tint:Array<ColorTransform> = [new ColorTransform(), new ColorTransform()];
	var sideQuads:Array<Int> = [0, 0];

	var sideIndices:Array<Vector<Int>> = [new Vector<Int>(), new Vector<Int>()];
	var sideTransforms:Array<Vector<Float>> = [new Vector<Float>(), new Vector<Float>()];
	var indices:Vector<Int>;
	var transforms:Vector<Float>;
	var quads:Int = 0;

	var lastHit:Array<Float> = [];
	var lastLen:Array<Float> = [];

	// Per-lane render window and density decision, reused every frame.
	var laneFrom:Array<Float> = [];
	var laneEnd:Array<Float> = [];
	var laneVisible:Array<Int> = [];
	var laneMerge:Array<Bool> = [];
	var laneSkipMs:Array<Float> = [];

	// manual play, NoteForge fills these
	public var manual:Bool = false;
	public var nearY:Float = 0;
	public var skipBefore:Float = Math.NEGATIVE_INFINITY;
	public var hitT:Array<Float> = [];
	public var hitLen:Array<Float> = [];
	public var splashT:Array<Float> = [];
	public var pressT:Array<Float> = [];
	public var pressed:Array<Bool> = [];
	public var hits:Array<Array<Float>> = [];

	public function new(store:NoteForgeStore, skin:NoteForgeNoteSkin)
	{
		super();
		this.store = store;
		this.skin = skin;
		active = false;
		graphic = FlxGraphic.fromBitmapData(skin.atlas, false, null, false);
		graphic.persist = true;
		graphic.destroyOnNoUse = false;
		var r:Vector<Float> = skin.rects;
		for (i in 0...Std.int(r.length / 4)) {
			var f:FlxFrame = @:privateAccess new FlxFrame(graphic);
			f.frame = FlxRect.get(r[i * 4], r[i * 4 + 1], r[i * 4 + 2], r[i * 4 + 3]);
			frames.push(f);
		}
		for (l in 0...store.laneCount) {
			hitT.push(Math.NEGATIVE_INFINITY);
			hitLen.push(0);
			splashT.push(Math.NEGATIVE_INFINITY);
			pressT.push(Math.NEGATIVE_INFINITY);
			pressed.push(false);
			hits.push([]);
			laneFrom.push(0);
			laneEnd.push(0);
			laneVisible.push(0);
			laneMerge.push(false);
			laneSkipMs.push(0);
		}
	}

	inline function mine(l:Int):Bool
		return manual && l >= store.keys;

	public function attachGpu(cam:FlxCamera):Bool
	{
		if (gpu == null) gpu = new NoteForgeGpuRenderer(this);
		if (!gpu.attach(cam)) {
			gpu = null;
			gpuRendering = false;
			return false;
		}
		return true;
	}

	public inline function gpuActive():Bool
		return gpuRendering && gpu != null && !gpu.failed;

	public inline function gpuRenderer():NoteForgeGpuRenderer
		return gpu;

	public function sideAlpha(side:Int):Float
		return tint[side].alphaMultiplier;

	public inline function activeHoldHit(l:Int):Float
		return l < lastHit.length ? lastHit[l] : Math.NEGATIVE_INFINITY;

	public inline function activeHoldLen(l:Int):Float
		return l < lastLen.length ? lastLen[l] : 0;

	public function setOpponentAlpha(a:Float):Void
		tint[NoteForgeStore.OPP].alphaMultiplier = a;

	inline function quad(id:Int, x:Float, y:Float, sx:Float, sy:Float):Void
	{
		if(id >= 0) {
			indices[quads] = id;
			var o:Int = quads * 6;
			transforms[o] = sx;
			transforms[o + 1] = 0;
			transforms[o + 2] = 0;
			transforms[o + 3] = sy;
			transforms[o + 4] = x;
			transforms[o + 5] = y;
			quads++;
		}
	}

	inline function centred(id:Int, cx:Float, cy:Float):Void
	{
		if (id >= 0) quad(id, cx - skin.tileW[id] / 2, cy - skin.tileH[id] / 2, 1, 1);
	}

	public function render(songTime:Float):Void
	{
		drawnNotes = 0;
		skippedNotes = 0;
		compactedNotes = 0;
		var keys:Int = store.keys;
		for (l in 0...store.laneCount) {
			if(mine(l)) {
				lastHit[l] = hitT[l];
				lastLen[l] = hitLen[l];
				continue;
			}
			lastHit[l] = store.lastBefore(l, songTime);
			lastLen[l] = store.lastLen;
		}
		gpuSongTime = songTime;
		if (gpuActive()) {
			renderGpuFrame(songTime);
			if(drawnNotes > maxDrawn) maxDrawn = drawnNotes;
			if(skippedNotes > maxSkipped) maxSkipped = skippedNotes;
			if(compactedNotes > maxCompacted) maxCompacted = compactedNotes;
			return;
		}
		for (side in 0...2) {
			quads = 0;
			indices = sideIndices[side];
			transforms = sideTransforms[side];
			if (side == NoteForgeStore.PLAYER || showOpponent) {
				if (showNotes) {
					prepareSide(side, songTime);
					for (k in 0...keys) drawLane(side * keys + k, songTime);
				}
				// Gameplay uses the standard animated StrumNote group as a separate
				// layer above the scrolling notes. Keep this disabled there to avoid
				// drawing a duplicate set of batched receptors.
				if (showStrums) for (k in 0...keys) drawStrum(side * keys + k, songTime);
				// Hit splashes intentionally remain above notes and receptors.
				if (side == NoteForgeStore.PLAYER ? splashPlayer : splashOpp) for (k in 0...keys) drawSplash(side * keys + k, songTime);
			}
			indices.length = quads;
			transforms.length = quads * 6;
			sideQuads[side] = quads;
		}
		if(drawnNotes > maxDrawn) maxDrawn = drawnNotes;
		if(skippedNotes > maxSkipped) maxSkipped = skippedNotes;
		if(compactedNotes > maxCompacted) maxCompacted = compactedNotes;
	}

	public inline function centreX(l:Int):Float
	{
		var k:Int = l % store.keys;
		return strumX[l] + skin.tileW[skin.strum[k]] / 2;
	}

	public inline function centreY(l:Int):Float
		return strumY + skin.tileH[skin.strum[l % store.keys]] / 2;

	function renderGpuFrame(songTime:Float):Void
	{
		var keys:Int = store.keys;
		for (side in 0...2) {
			quads = 0;
			indices = sideIndices[side];
			transforms = sideTransforms[side];
			if (side == NoteForgeStore.PLAYER || showOpponent) {
				if (showStrums) for (k in 0...keys) drawStrum(
					(side == NoteForgeStore.OPP ? 0 : keys) + k, songTime);
				if (side == NoteForgeStore.PLAYER ? splashPlayer : splashOpp) for (k in 0...keys)
					drawSplash((side == NoteForgeStore.OPP ? 0 : keys) + k, songTime);
			}
			indices.length = quads;
			transforms.length = quads * 6;
			sideQuads[side] = quads;
		}
		skippedNotes = 0;
		compactedNotes = 0;
		drawnNotes = showNotes ? countGpuVisible(songTime) : 0;
	}

	function countGpuVisible(songTime:Float):Int
	{
		if (!showNotes || store == null || skin == null || pxPerMs <= 0) return 0;
		var blocks:Array<NoteForgeBlock> = store.blocks;
		if (blocks.length == 0) return 0;
		var keys:Int = store.keys;
		var total:Int = 0;
		for (l in 0...store.laneCount) {
			if (l < keys && !showOpponent) continue;
			var k:Int = l % keys;
			var noteId:Int = skin.note[k];
			if (noteId < 0) continue;
			var sy:Float = centreY(l);
			var span:Float = Math.abs(farY - sy);
			var noteH:Float = skin.tileH[noteId];
			var tEnd:Float = songTime + (span + noteH) / pxPerMs;
			var from:Float = songTime;
			var firstBlock:Int = store.blockAt(from);
			var lastBlock:Int = store.blockAt(tEnd);
			if (lastBlock >= blocks.length) lastBlock = blocks.length - 1;
			while (lastBlock >= firstBlock && blocks[lastBlock].startMs >= tEnd) lastBlock--;
			for (bi in firstBlock...lastBlock + 1) {
				var bl:Array<LaneData> = blocks[bi].lanes;
				if (bl == null || l >= bl.length) continue;
				var ld:LaneData = bl[l];
				if (ld == null) continue;
				var visible:Int = ld.lowerBound(tEnd) - ld.lowerBound(from);
				if (visible > 0) total += visible;
			}
		}
		return total;
	}

	function drawStrum(l:Int, t:Float):Void
	{
		var k:Int = l % store.keys;
		var cx:Float = centreX(l), cy:Float = centreY(l);
		var lit:Bool = l < store.keys ? lightOpp : lightPlayer;
		var frames:Array<Int> = skin.confirm[k];
		if(mine(l)) {
			// psych style: confirm while you hold, press anim on a whiff
			if (pressed[l]) {
				if(lastHit[l] >= pressT[l] && frames.length > 0) {
					confirm(frames, l, t, cx, cy);
					return;
				}
				var pf:Array<Int> = skin.press[k];
				if(pf.length > 0) {
					var f:Int = Std.int((t - pressT[l]) / 1000 * CONFIRM_FPS);
					if(f >= pf.length) f = pf.length - 1;
					centred(pf[f], cx, cy);
					return;
				}
			}
			centred(skin.strum[k], cx, cy);
			return;
		}
		if(lit && frames.length > 0) {
			var hit:Float = lastHit[l];
			var holding:Bool = lastLen[l] > 0 && hit + lastLen[l] > t;
			if(holding || t - hit < litMs) {
				confirm(frames, l, t, cx, cy);
				return;
			}
		}
		centred(skin.strum[k], cx, cy);
	}

	function confirm(frames:Array<Int>, l:Int, t:Float, cx:Float, cy:Float):Void
	{
		var since:Float = t - lastHit[l];
		var holding:Bool = lastLen[l] > 0 && lastHit[l] + lastLen[l] > t;
		var age:Float = holding && since > stepMs ? since % stepMs : since;
		var f:Int = Std.int(age / 1000 * CONFIRM_FPS);
		if(f >= frames.length) f = frames.length - 1;
		if (f < 0) f = 0;
		centred(frames[f], cx, cy);
	}

	function drawSplash(l:Int, t:Float):Void
	{
		var k:Int = l % store.keys;
		if(k >= skin.splash.length) return;
		var hit:Float = mine(l) ? splashT[l] : lastHit[l];
		var since:Float = t - hit;
		if(since < 0 || since > 1000) return;
		var anims:Array<Array<Int>> = skin.splash[k];
		if(anims.length == 0) return;

		var h:Int = Std.int(Math.abs(hit * 7.31)) & 0xFFFF;
		var a:Int = h % anims.length;
		var fps:Float = skin.splashFps[0] + (h >> 4) % (skin.splashFps[1] - skin.splashFps[0] + 1);
		var f:Int = Std.int(since / 1000 * fps);
		var frames:Array<Int> = anims[a];
		if(f >= frames.length) return;
		var off:Array<Float> = skin.splashOff[k][a];
		quad(frames[f], strumX[l] + off[0], strumY + off[1], 1, 1);
	}

	/**
	 * Compute every lane's visible time window and decide which lanes use the
	 * merged strip renderer. The number of individual note quads is capped by
	 * NOTE_QUAD_BUDGET, so extremely dense charts never flood the Flixel batch.
	 */
	function prepareSide(side:Int, songTime:Float):Void
	{
		var keys:Int = store.keys;
		var blocks:Array<NoteForgeBlock> = store.blocks;
		if (blocks.length == 0) return;
		var total:Int = 0;

		for (k in 0...keys) {
			var l:Int = side * keys + k;
			laneMerge[l] = false;
			var sy:Float = centreY(l);
			var span:Float = Math.abs(farY - sy);
			var noteH:Float = skin.note[k] >= 0 ? skin.tileH[skin.note[k]] : 0;
			var tEnd:Float = songTime + (span + noteH) / pxPerMs;
			var own:Bool = mine(l);
			var from:Float = own ? Math.max(skipBefore, songTime - (Math.abs(sy - nearY) + noteH) / pxPerMs) : songTime;
			laneFrom[l] = from;
			laneEnd[l] = tEnd;

			var visible:Int = 0;
			var firstBlock:Int = store.blockAt(from);
			var lastBlock:Int = store.blockAt(tEnd);
			if (lastBlock >= blocks.length) lastBlock = blocks.length - 1;
			while (lastBlock >= firstBlock && blocks[lastBlock].startMs >= tEnd) lastBlock--;
			for (bi in firstBlock...lastBlock + 1) {
				var bl:Array<LaneData> = blocks[bi].lanes;
				if (bl == null || l >= bl.length) continue;
				var ld:LaneData = bl[l];
				if (ld == null) continue;
				visible += ld.lowerBound(tEnd) - ld.lowerBound(from);
			}
			laneVisible[l] = visible;

			// Adaptive overlap culling: keep at most LANE_VISUAL_BUDGET heads per
			// lane by spreading the draw step across the lane's pixel span. This
			// keeps the stacked-note look while cutting quads from 100k+ to a few
			// hundred, even when the Dense Optimizer option is off.
			var manualSkipMs:Float = (overlapMs <= 0 && skipPx > 0) ? skipPx / pxPerMs : 0;
			var autoSkipMs:Float = 0;
			if (overlapMs <= 0 && overlapCull && visible > LANE_VISUAL_BUDGET && pxPerMs > 0)
			{
				var spanMs:Float = tEnd - from;
				if (spanMs > 0) autoSkipMs = spanMs / LANE_VISUAL_BUDGET;
			}
			laneSkipMs[l] = manualSkipMs > autoSkipMs ? manualSkipMs : autoSkipMs;

			var denseId:Int = skin.denseNote[k];
			var noteId:Int = skin.note[k];
			if (overlapMs <= 0 && denseOptimizer && noteId >= 0 && denseId >= 0 && visible > DENSE_LANE_THRESHOLD) {
				laneMerge[l] = true;
			} else {
				total += visible;
			}
		}

		// If the remaining individual lanes still exceed the frame budget, merge
		// the heaviest eligible lanes first until the total fits.
		while (overlapMs <= 0 && total > NOTE_QUAD_BUDGET) {
			var best:Int = -1;
			var bestVisible:Int = 1;
			for (k in 0...keys) {
				var l:Int = side * keys + k;
				if (laneMerge[l] || laneVisible[l] <= bestVisible) continue;
				if (!denseOptimizer || skin.note[k] < 0 || skin.denseNote[k] < 0) continue;
				best = l;
				bestVisible = laneVisible[l];
			}
			if (best < 0) break;
			laneMerge[best] = true;
			total -= laneVisible[best];
		}
	}

	function drawLane(l:Int, songTime:Float):Void
	{
		var blocks:Array<NoteForgeBlock> = store.blocks;
		if(blocks.length == 0) return;
		var k:Int = l % store.keys;
		var dir:Float = downscroll ? -1 : 1;
		var cx:Float = centreX(l);
		var sy:Float = centreY(l);
		var noteH:Float = skin.note[k] >= 0 ? skin.tileH[skin.note[k]] : 0;
		var tEnd:Float = laneEnd[l];
		var from:Float = laneFrom[l];
		var skipMs:Float = laneSkipMs[l];
		var noteId:Int = skin.note[k];
		var holds:Bool = drawHolds && skin.holdPiece[k] >= 0;

		if(holds && lastLen[l] > 0 && lastHit[l] + lastLen[l] > songTime)
			hold(k, cx, sy, songTime, lastHit[l] + lastLen[l], tEnd, songTime, dir);

		// The cache stores finalized lane times in ascending order. Render them in
		// reverse time order (far-to-near), matching FlxSort.byY: the notes nearest
		// the receptor are submitted last and therefore draw over farther notes.
		var own:Bool = mine(l);
		var hl:Array<Float> = hits[l];
		while (hl.length > 0 && hl[0] < from) hl.shift();
		var h:Int = hl.length - 1;

		var lastDrawn:Float = Math.POSITIVE_INFINITY;
		var firstBlock:Int = store.blockAt(from);
		var lastBlock:Int = store.blockAt(tEnd);
		if(lastBlock >= blocks.length) lastBlock = blocks.length - 1;
		while(lastBlock >= firstBlock && blocks[lastBlock].startMs >= tEnd) lastBlock--;

		var denseId:Int = skin.denseNote[k];
		if (laneMerge[l]) {
			drawDenseLane(l, k, songTime, firstBlock, lastBlock, from, tEnd, denseId, dir, cx, sy, noteId, holds);
			return;
		}

		var b:Int = lastBlock;
		while (b >= firstBlock) {
			var block:NoteForgeBlock = blocks[b];
			if(block.endMs < from) break;
			b--;
			var lanes:Array<LaneData> = block.lanes;
			if(lanes == null) continue;
			var lane:LaneData = lanes[l];
			var times:Array<Float> = lane.times;
			var lens:Array<Float> = holds ? lane.lens : null;
			var first:Int = lane.lowerBound(from);
			var end:Int = lane.lowerBound(tEnd);
			var i:Int = end - 1;
			while (i >= first) {
				var t:Float = times[i];
				if(own && h >= 0) {
					while (h >= 0 && hl[h] > t) h--;
					if (h >= 0 && hl[h] == t) {
						i--;
						continue;
					}
				}
				if (skipMs > 0 && lastDrawn - t < skipMs) {
					var next:Int = upperBoundTo(times, lastDrawn - skipMs, first, i + 1);
					skippedNotes += i - next + 1;
					i = next - 1;
					continue;
				}
				var y:Float = sy + dir * (t - songTime) * pxPerMs;
				if(lens != null && lens[i] > 0) hold(k, cx, y, t, t + lens[i], tEnd, songTime, dir);
				if (noteId >= 0)
				{
					centred(noteId, cx, y);
					drawnNotes++;
				}
				lastDrawn = t;
				i--;
			}
			compactedNotes += lane.notesBefore(end) - lane.notesBefore(first) - (end - first);
		}
	}

	function drawDenseLane(l:Int, k:Int, songTime:Float, firstBlock:Int, lastBlock:Int, from:Float, tEnd:Float,
		denseId:Int, dir:Float, cx:Float, sy:Float, noteId:Int, holds:Bool):Void
	{
		var blocks:Array<NoteForgeBlock> = store.blocks;
		var tFirst:Float = Math.POSITIVE_INFINITY;
		var tLast:Float = Math.NEGATIVE_INFINITY;
		var holdEnd:Float = Math.NEGATIVE_INFINITY;
		var entries:Int = 0;
		var logical:Float = 0;
		for (bi in firstBlock...lastBlock + 1) {
			var bl:Array<LaneData> = blocks[bi].lanes;
			if (bl == null || l >= bl.length) continue;
			var ld:LaneData = bl[l];
			if (ld == null) continue;
			var s:Int = ld.lowerBound(from);
			var e:Int = ld.lowerBound(tEnd);
			if (e <= s) continue;
			entries += e - s;
			logical += ld.notesBefore(e) - ld.notesBefore(s);
			var tf:Float = ld.times[s];
			var tl:Float = ld.times[e - 1];
			if (tf < tFirst) tFirst = tf;
			if (tl > tLast) tLast = tl;
			if (holds && ld.hasHolds) {
				var end:Float = tl + ld.maxLen;
				if (end > holdEnd) holdEnd = end;
			}
		}
		if (entries == 0) return;

		var yA:Float = sy + dir * (tFirst - songTime) * pxPerMs;
		var yB:Float = sy + dir * (tLast - songTime) * pxPerMs;
		var noteH:Float = skin.tileH[noteId];
		var top:Float = Math.min(yA, yB) - noteH / 2;
		var bottom:Float = Math.max(yA, yB) + noteH / 2;
		var stripH:Float = bottom - top;
		if (stripH > 0) {
			var dw:Float = skin.tileW[denseId];
			var dh:Float = skin.tileH[denseId];
			quad(denseId, cx - dw / 2, top, 1, stripH / dh);
		}
		// Draw the merged hold bodies over the stacked note heads, matching the
		// original far-to-near order where the newest hold bar sits on top.
		if (holds && holdEnd > songTime) {
			var piece:Int = skin.holdPiece[k];
			var cap:Int = skin.holdEnd[k];
			if (piece >= 0) {
				var startT:Float = tFirst;
				var stopT:Float = holdEnd < tEnd ? holdEnd : tEnd;
				if (stopT > startT) {
					var len:Float = (stopT - startT) * pxPerMs;
					if (len >= 0.5) {
						var pw:Float = skin.tileW[piece];
						var y:Float = dir > 0 ? yA : yA - len;
						quad(piece, cx - pw / 2, y, 1, len / skin.tileH[piece]);
					}
					if (holdEnd < tEnd && cap >= 0) {
						var endY:Float = yA + dir * (len - 1);
						var cw:Float = skin.tileW[cap];
						quad(cap, cx - cw / 2, endY, 1, dir > 0 ? 1 : -1);
					}
				}
			}
		}
		// Keep a crisp arrow head at both ends of the merged stream. Rendered
		// notes counts the heads actually submitted, not the merged chart rows.
		if (noteId >= 0)
		{
			centred(noteId, cx, yA);
			drawnNotes++;
			if (yB != yA)
			{
				centred(noteId, cx, yB);
				drawnNotes++;
			}
		}
		if (logical > entries) compactedNotes += logical - entries;
	}

	function hold(k:Int, cx:Float, fromY:Float, fromT:Float, endT:Float, tEnd:Float, songTime:Float, dir:Float):Void
	{
		var piece:Int = skin.holdPiece[k];
		var cap:Int = skin.holdEnd[k];
		var pw:Float = skin.tileW[piece];
		var capped:Bool = endT < tEnd && cap >= 0;
		var stopT:Float = capped ? endT : tEnd;
		var len:Float = (stopT - fromT) * pxPerMs;
		if(len >= 0.5) {
			var y:Float = dir > 0 ? fromY : fromY - len;
			quad(piece, cx - pw / 2, y, 1, len / skin.tileH[piece]);
		}
		if (capped) {
			var endY:Float = fromY + dir * (len - 1);
			var cw:Float = skin.tileW[cap];
			var ch:Float = skin.tileH[cap];

			if (dir > 0) quad(cap, cx - cw / 2, endY, 1, 1);
			else quad(cap, cx - cw / 2, endY, 1, -1);
		}
	}

	// First element greater than t in the [from, to) range. Used by the
	// reverse renderer to skip dense notes without walking each skipped entry.
	static inline function upperBoundTo(a:Array<Float>, t:Float, from:Int, to:Int):Int
	{
		var lo:Int = from, hi:Int = to;
		while(lo < hi) {
			var mid:Int = (lo + hi) >>> 1;
			if(a[mid] <= t) lo = mid + 1;
			else hi = mid;
		}
		return lo;
	}

			override function draw():Void
	{
		if (graphic == null) return;
		var skinRects:Vector<Float> = skin.rects;
		for (cam in cameras) {
			if(cam == null || !cam.visible || !cam.exists) continue;
			if (gpu != null && gpuActive()) gpu.syncCamera(cam);
			for (side in 0...2) {
				var n:Int = sideQuads[side];
				if(n == 0) continue;
				var ids:Vector<Int> = sideIndices[side];
				var tr:Vector<Float> = sideTransforms[side];
				var ct:ColorTransform = tint[side];
				var item:FlxDrawQuadsItem = cam.startQuadBatch(graphic, false, false, null, smooth, null);
				var rectsArr:Vector<Float> = item.rects;
				var trArr:Vector<Float> = item.transforms;
				var alArr:Array<Float> = item.alphas;
				var alpha:Float = ct.alphaMultiplier;
				// Reserve the whole append range once, then write by index. This
				// avoids per-value Vector/Array push calls for every quad.
				var rBase:Int = rectsArr.length;
				var tBase:Int = trArr.length;
				var aBase:Int = alArr.length;
				rectsArr.length = rBase + n * 4;
				trArr.length = tBase + n * 6;
				for (q in 0...n) {
					var id:Int = ids[q];
					var ri:Int = id * 4;
					var ro:Int = rBase + q * 4;
					rectsArr[ro] = skinRects[ri];
					rectsArr[ro + 1] = skinRects[ri + 1];
					rectsArr[ro + 2] = skinRects[ri + 2];
					rectsArr[ro + 3] = skinRects[ri + 3];
					var o:Int = q * 6;
					var to:Int = tBase + o;
					trArr[to] = tr[o];
					trArr[to + 1] = tr[o + 1];
					trArr[to + 2] = tr[o + 2];
					trArr[to + 3] = tr[o + 3];
					trArr[to + 4] = tr[o + 4];
					trArr[to + 5] = tr[o + 5];
					var ao:Int = aBase + q * VERTICES_PER_QUAD;
					for (v in 0...VERTICES_PER_QUAD) alArr[ao + v] = alpha;
				}
			}
		}
	}

	override function destroy():Void
	{
		if (gpu != null) {
			var g:NoteForgeGpuRenderer = gpu;
			gpu = null;
			gpuRendering = false;
			try g.dispose() catch (e:Dynamic) {}
		}
		for (f in frames) f.destroy();
		frames = [];
		if(graphic != null) {
			graphic.persist = false;
			graphic.destroy();
		}
		graphic = null;
		if(skin != null) skin.dispose();
		skin = null;
		super.destroy();
	}
}
