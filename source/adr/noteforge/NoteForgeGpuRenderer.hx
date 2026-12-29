package adr.noteforge;

import adr.noteforge.NoteForgeBlock.LaneData;
import flixel.FlxCamera;
import flixel.FlxG;
import flixel.addons.display.FlxRuntimeShader;
import openfl.display.BlendMode;
import openfl.display.OpenGLRenderer;
import openfl.display.PixelSnapping;
import openfl.display.ShaderParameter;
import openfl.display.Sprite;
import openfl.display3D.Context3D;
import openfl.display3D.Context3DBufferUsage;
import openfl.display3D.Context3DVertexBufferFormat;
import openfl.display3D.IndexBuffer3D;
import openfl.display3D.VertexBuffer3D;
import openfl.events.RenderEvent;
import openfl.utils._internal.Float32Array;
import openfl.utils._internal.UInt16Array;

/**
 * GPU note renderer for NoteForge.
 *
 * Notes are uploaded once into static vertex buffers per chart block/lane.
 * A vertex shader moves every note and hold with the song time uniform, so
 * drawing 128k+ visible notes only needs one draw call per visible chunk.
 * Nothing is merged, skipped or overlap-culled here.
 */
@:access(flixel.FlxCamera)
@:access(openfl.display.OpenGLRenderer)
class NoteForgeGpuRenderer
{
	public static inline var CHUNK_QUADS:Int = 8192;
	public static inline var FLOATS_PER_VERTEX:Int = 9;
	public static inline var FLOATS_PER_QUAD:Int = FLOATS_PER_VERTEX * 4;

	static final VERTEX_SOURCE:String = '
attribute vec2 a_uv;
attribute vec2 a_pos;
attribute vec2 a_time;
attribute float a_kind;
attribute float a_alpha;
attribute float a_centerY;
uniform mat4 openfl_Matrix;
uniform float uSongTime;
uniform float uPxPerMs;
uniform float uDir;
uniform float uFarTime;
varying vec2 vUv;
varying float vAlpha;

void main(void) {
	vUv = a_uv;
	vAlpha = a_alpha;
	float t0 = max(a_time.x, uSongTime);
	float t1 = min(a_time.y, uFarTime);
	float bodyT = uDir > 0.0 ? mix(t0, t1, a_pos.y) : mix(t1, t0, a_pos.y);
	float y = a_kind > 0.5 ? a_centerY + uDir * (bodyT - uSongTime) * uPxPerMs : a_centerY + uDir * (a_time.x - uSongTime) * uPxPerMs + a_pos.y;
	gl_Position = (a_kind > 0.5 && t1 <= t0) ? vec4(2.0, 2.0, 2.0, 1.0) : openfl_Matrix * vec4(a_pos.x, y, 0.0, 1.0);
}
';

	static final FRAGMENT_SOURCE:String = '
varying vec2 vUv;
varying float vAlpha;
uniform sampler2D bitmap;

void main(void) {
	vec4 color = texture2D(bitmap, vUv);
	gl_FragColor = color * vAlpha;
}
';

	var layer:NoteForgeRenderLayer;
	var cam:FlxCamera;
	var sprite:Sprite;
	var listener:RenderEvent->Void;
	var attached:Bool = false;
	var disposed:Bool = false;
	public var failed:Bool = false;

	var rendererRef:OpenGLRenderer;
	var contextRef:Context3D;
	var shader:FlxRuntimeShader;
	var pSongTime:ShaderParameter<Float>;
	var pPxPerMs:ShaderParameter<Float>;
	var pDir:ShaderParameter<Float>;
	var pFarTime:ShaderParameter<Float>;
	var attrUV:Int = -1;
	var attrPos:Int = -1;
	var attrTime:Int = -1;
	var attrKind:Int = -1;
	var attrAlpha:Int = -1;
	var attrCenterY:Int = -1;
	var sharedIndex:IndexBuffer3D;

	var gpuBlocks:Array<GpuBlock>;
	var builtDownscroll:Bool = false;
	public var lastDrawMs:Float = 0;
	public var lastDrawCalls:Int = 0;
	var frameDrawCalls:Int = 0;

	public function new(layer:NoteForgeRenderLayer)
	{
		this.layer = layer;
	}

	public function attach(camera:FlxCamera):Bool
	{
		if (camera == null || camera._scrollRect == null || camera.canvas == null) return false;
		cam = camera;
		sprite = new Sprite();
		listener = function(e:RenderEvent) onRender(e);
		sprite.addEventListener(RenderEvent.RENDER_OPENGL, listener);
		try
		{
			cam._scrollRect.addChildAt(sprite, 0);
		}
		catch (e:Dynamic)
		{
			sprite = null;
			cam = null;
			return false;
		}
		attached = true;
		syncCamera(cam);
		return true;
	}

	public function syncCamera(camera:FlxCamera):Void
	{
		if (!attached || sprite == null || camera == null || camera != cam || camera.canvas == null) return;
		var canvas = camera.canvas;
		sprite.x = canvas.x;
		sprite.y = canvas.y;
		sprite.scaleX = canvas.scaleX;
		sprite.scaleY = canvas.scaleY;
		sprite.alpha = canvas.alpha;
		sprite.visible = camera.visible && camera.exists;
	}

	function detach():Void
	{
		if (sprite != null)
		{
			if (listener != null) sprite.removeEventListener(RenderEvent.RENDER_OPENGL, listener);
			try
			{
				if (sprite.parent != null) sprite.parent.removeChild(sprite);
			}
			catch (e:Dynamic) {}
		}
		listener = null;
		sprite = null;
		attached = false;
		cam = null;
	}

	public function dispose():Void
	{
		if (disposed) return;
		disposed = true;
		detach();
		if (contextRef != null)
		{
			if (sharedIndex != null)
			{
				try { sharedIndex.dispose(); } catch (e:Dynamic) {}
			}
			if (gpuBlocks != null)
			{
				for (b in gpuBlocks)
					if (b != null) disposeBlock(b);
			}
		}
		sharedIndex = null;
		gpuBlocks = null;
		shader = null;
		rendererRef = null;
		contextRef = null;
		layer = null;
	}

	function onRender(e:RenderEvent):Void
	{
		if (disposed || failed || layer == null || !layer.gpuRendering || !layer.showNotes) return;
		if (e.renderer == null || !Std.isOfType(e.renderer, OpenGLRenderer))
		{
			failed = true;
			return;
		}
		var renderer:OpenGLRenderer = cast e.renderer;
		var ctx:Context3D = renderer.__context3D;
		if (ctx == null)
		{
			failed = true;
			return;
		}
		try
		{
			rendererRef = renderer;
			if (contextRef != ctx)
			{
				contextRef = ctx;
				shader = null;
				sharedIndex = null;
				gpuBlocks = null;
				builtDownscroll = layer.downscroll;
			}
			if (layer.downscroll != builtDownscroll)
			{
				disposeAllBlocks();
				builtDownscroll = layer.downscroll;
			}

			var pxPerMs:Float = layer.pxPerMs;
			if (pxPerMs <= 0.0001) return;

			if (sharedIndex == null) createSharedIndex(ctx);
			if (shader == null) createShader(renderer);
			else renderer.setShader(shader);
			if (shader == null || shader.program == null) throw 'GPU note shader did not compile';

			syncBlocks(ctx);

			var songTime:Float = layer.gpuSongTime;
			pSongTime.value[0] = songTime;
			pPxPerMs.value[0] = pxPerMs;
			pDir.value[0] = layer.downscroll ? -1.0 : 1.0;
			pFarTime.value[0] = songTime + (FlxG.height + 512) / pxPerMs;

			if (renderer.__blendMode != BlendMode.NORMAL) renderer.__setBlendMode(BlendMode.NORMAL);
			renderer.applyMatrix(renderer.__getMatrix(e.objectMatrix, PixelSnapping.AUTO));
			renderer.applyBitmapData(layer.skin.atlas, layer.smooth, false);
			renderer.updateShader();

			frameDrawCalls = 0;
			var drawStart:Float = haxe.Timer.stamp();
			drawFrame(ctx, songTime, pxPerMs);
			lastDrawMs = (haxe.Timer.stamp() - drawStart) * 1000;
			lastDrawCalls = frameDrawCalls;
			cleanupFailedDraw(renderer);
		}
		catch (err:Dynamic)
		{
			trace('NoteForge GPU rendering stopped, using CPU path: ' + Std.string(err));
			failed = true;
			cleanupFailedDraw(renderer);
		}
	}

	function cleanupFailedDraw(renderer:OpenGLRenderer):Void
	{
		if (renderer == null) return;
		try
		{
			var ctx:Context3D = renderer.__context3D;
			if (ctx != null)
			{
				if (attrUV >= 0) ctx.setVertexBufferAt(attrUV, null);
				if (attrPos >= 0) ctx.setVertexBufferAt(attrPos, null);
				if (attrTime >= 0) ctx.setVertexBufferAt(attrTime, null);
				if (attrKind >= 0) ctx.setVertexBufferAt(attrKind, null);
				if (attrAlpha >= 0) ctx.setVertexBufferAt(attrAlpha, null);
				if (attrCenterY >= 0) ctx.setVertexBufferAt(attrCenterY, null);
			}
			renderer.__clearShader();
			renderer.setShader(null);
		}
		catch (ignored:Dynamic) {}
	}

	function createSharedIndex(ctx:Context3D):Void
	{
		var count:Int = CHUNK_QUADS * 6;
		var data = new UInt16Array(count);
		var v:Int = 0;
		var o:Int = 0;
		for (q in 0...CHUNK_QUADS)
		{
			data[o] = v;
			data[o + 1] = v + 1;
			data[o + 2] = v + 2;
			data[o + 3] = v + 2;
			data[o + 4] = v + 1;
			data[o + 5] = v + 3;
			o += 6;
			v += 4;
		}
		sharedIndex = ctx.createIndexBuffer(count, Context3DBufferUsage.STATIC_DRAW);
		sharedIndex.uploadFromTypedArray(data);
	}

	function createShader(renderer:OpenGLRenderer):Void
	{
		var s = new FlxRuntimeShader(FRAGMENT_SOURCE, VERTEX_SOURCE);
		renderer.setShader(s);
		shader = s;
		var data:Dynamic = cast s.data;
		pSongTime = floatParam(data, 'uSongTime');
		pPxPerMs = floatParam(data, 'uPxPerMs');
		pDir = floatParam(data, 'uDir');
		pFarTime = floatParam(data, 'uFarTime');
		attrUV = attrIndex(data, 'a_uv');
		attrPos = attrIndex(data, 'a_pos');
		attrTime = attrIndex(data, 'a_time');
		attrKind = attrIndex(data, 'a_kind');
		attrAlpha = attrIndex(data, 'a_alpha');
		attrCenterY = attrIndex(data, 'a_centerY');
		if (pSongTime == null || pPxPerMs == null || pDir == null || pFarTime == null)
			throw 'GPU note shader uniforms are missing';
		if (attrUV < 0 || attrPos < 0 || attrTime < 0 || attrKind < 0 || attrAlpha < 0 || attrCenterY < 0)
			throw 'GPU note shader attributes are missing';
	}

	static function floatParam(data:Dynamic, name:String):ShaderParameter<Float>
	{
		var p:ShaderParameter<Float> = cast Reflect.field(data, name);
		if (p != null && p.value == null) p.value = [0.0];
		return p;
	}

	static function attrIndex(data:Dynamic, name:String):Int
	{
		var p:Dynamic = Reflect.field(data, name);
		if (p == null || p.index == null) return -1;
		return Std.int(p.index);
	}

	function syncBlocks(ctx:Context3D):Void
	{
		var blocks:Array<NoteForgeBlock> = layer.store.blocks;
		if (gpuBlocks == null || gpuBlocks.length != blocks.length)
		{
			disposeAllBlocks();
			gpuBlocks = [];
			for (i in 0...blocks.length) gpuBlocks.push(null);
		}
		for (i in 0...blocks.length)
		{
			var block:NoteForgeBlock = blocks[i];
			if (block.lanes != null)
			{
				if (gpuBlocks[i] == null) gpuBlocks[i] = buildBlock(ctx, block.lanes);
			}
			else if (gpuBlocks[i] != null)
			{
				disposeBlock(gpuBlocks[i]);
				gpuBlocks[i] = null;
			}
		}
	}

	function buildBlock(ctx:Context3D, lanes:Array<LaneData>):GpuBlock
	{
		var out = new GpuBlock();
		out.lanes = [];
		var laneCount:Int = layer.store.laneCount;
		var keys:Int = layer.store.keys;
		for (l in 0...laneCount)
		{
			var ld:LaneData = l < lanes.length ? lanes[l] : null;
			out.lanes.push(ld == null ? null : buildLane(ctx, l, l % keys, ld));
		}
		return out;
	}

	function buildLane(ctx:Context3D, l:Int, k:Int, ld:LaneData):GpuLane
	{
		var out = new GpuLane();
		out.times = ld.times;
		out.rowCount = ld.n;
		if (ld.n <= 0) return out;

		var skin:NoteForgeNoteSkin = layer.skin;
		var side:Int = l < layer.store.keys ? NoteForgeStore.OPP : NoteForgeStore.PLAYER;
		var alpha:Float = layer.sideAlpha(side);
		var cx:Float = layer.centreX(l);
		var cy:Float = layer.centreY(l);
		var invW:Float = 1.0 / skin.atlas.width;
		var invH:Float = 1.0 / skin.atlas.height;

		// Note heads: stored in descending time order so drawing in buffer order
		// draws farther notes first and nearer notes last, like the CPU renderer.
		var noteId:Int = skin.note[k];
		if (noteId >= 0 && skin.note[k] >= 0)
		{
			var w:Float = skin.tileW[noteId];
			var h:Float = skin.tileH[noteId];
			var x0:Float = cx - w * 0.5;
			var x1:Float = cx + w * 0.5;
			var ri:Int = noteId * 4;
			var uL:Float = skin.rects[ri] * invW;
			var vT:Float = skin.rects[ri + 1] * invH;
			var uR:Float = (skin.rects[ri] + skin.rects[ri + 2]) * invW;
			var vB:Float = (skin.rects[ri + 1] + skin.rects[ri + 3]) * invH;
			var pTop:Float = -h * 0.5;
			var pBot:Float = h * 0.5;
			var writer = new ChunkWriter(ctx, cy, ld.n);
			var i:Int = ld.n - 1;
			var times:Array<Float> = ld.times;
			while (i >= 0)
			{
				writer.addQuad(uL, vT, uR, vT, uL, vB, uR, vB, x0, x1, pTop, pBot, times[i], 0.0, 0.0, alpha);
				i--;
			}
			out.headCount = writer.finish();
			out.headChunks = writer.chunks;
		}

		// Hold bodies and caps. A block/lane only has a hold row when its stored
		// length is positive, so hold arrays are smaller than the note arrays.
		var piece:Int = skin.holdPiece[k];
		if (layer.drawHolds && piece >= 0 && ld.hasHolds && ld.lens != null)
		{
			var holdTimes:Array<Float> = [];
			var holdLens:Array<Float> = [];
			var lens:Array<Float> = ld.lens;
			var times:Array<Float> = ld.times;
			for (i in 0...ld.n)
			{
				if (lens[i] > 0)
				{
					holdTimes.push(times[i]);
					holdLens.push(lens[i]);
				}
			}
			out.holdTimes = holdTimes;
			out.holdLens = holdLens;
			out.holdCount = holdTimes.length;
			if (holdTimes.length > 0)
			{
				var pw:Float = skin.tileW[piece];
				var ph:Float = skin.tileH[piece];
				var bx0:Float = cx - pw * 0.5;
				var bx1:Float = cx + pw * 0.5;
				var pri:Int = piece * 4;
				var buL:Float = skin.rects[pri] * invW;
				var bvT:Float = skin.rects[pri + 1] * invH;
				var buR:Float = (skin.rects[pri] + skin.rects[pri + 2]) * invW;
				var bvB:Float = (skin.rects[pri + 1] + skin.rects[pri + 3]) * invH;

				var cap:Int = skin.holdEnd[k];
				var hasCap:Bool = cap >= 0;
				var capW:Float = 0;
				var capH:Float = 0;
				var cx0:Float = 0;
				var cx1:Float = 0;
				var cuL:Float = 0, cuR:Float = 0, cvT:Float = 0, cvB:Float = 0;
				var capPTop:Float = 0, capPBot:Float = 0;
				var capFlip:Bool = false;
				if (hasCap)
				{
					capW = skin.tileW[cap];
					capH = skin.tileH[cap];
					cx0 = cx - capW * 0.5;
					cx1 = cx + capW * 0.5;
					var cri:Int = cap * 4;
					cuL = skin.rects[cri] * invW;
					cvT = skin.rects[cri + 1] * invH;
					cuR = (skin.rects[cri] + skin.rects[cri + 2]) * invW;
					cvB = (skin.rects[cri + 1] + skin.rects[cri + 3]) * invH;
					var dir:Float = layer.downscroll ? -1.0 : 1.0;
					var capOffset:Float = dir * (capH * 0.5 - 1.0);
					capPTop = capOffset - capH * 0.5;
					capPBot = capOffset + capH * 0.5;
					capFlip = layer.downscroll;
				}

				var bodyWriter = new ChunkWriter(ctx, cy, holdTimes.length);
				var capWriter = hasCap ? new ChunkWriter(ctx, cy, holdTimes.length) : null;
				var hi:Int = holdTimes.length - 1;
				while (hi >= 0)
				{
					var t:Float = holdTimes[hi];
					var endT:Float = t + holdLens[hi];
					bodyWriter.addQuad(buL, bvT, buR, bvT, buL, bvB, buR, bvB,
						bx0, bx1, 0.0, 1.0, t, endT, 1.0, alpha);
					if (capWriter != null)
					{
						if (capFlip)
							capWriter.addQuad(cuL, cvB, cuR, cvB, cuL, cvT, cuR, cvT,
								cx0, cx1, capPTop, capPBot, endT, 0.0, 0.0, alpha);
						else
							capWriter.addQuad(cuL, cvT, cuR, cvT, cuL, cvB, cuR, cvB,
								cx0, cx1, capPTop, capPBot, endT, 0.0, 0.0, alpha);
					}
					hi--;
				}
				out.holdCount = bodyWriter.finish();
				out.holdChunks = bodyWriter.chunks;
				if (capWriter != null)
				{
					out.capCount = capWriter.finish();
					out.capChunks = capWriter.chunks;
				}
			}
		}
		return out;
	}

	function drawFrame(ctx:Context3D, songTime:Float, pxPerMs:Float):Void
	{
		var store:NoteForgeStore = layer.store;
		var blocks:Array<NoteForgeBlock> = store.blocks;
		if (blocks.length == 0 || gpuBlocks == null) return;
		var keys:Int = store.keys;
		var skin:NoteForgeNoteSkin = layer.skin;

		for (l in 0...store.laneCount)
		{
			if (l < keys && !layer.showOpponent) continue;
			var k:Int = l % keys;
			if (skin.note[k] < 0) continue;
			var sy:Float = layer.centreY(l);
			var span:Float = Math.abs(layer.farY - sy);
			var noteH:Float = skin.note[k] >= 0 ? skin.tileH[skin.note[k]] : 0;
			var tEnd:Float = songTime + (span + noteH) / pxPerMs;

			// An active hold that started before songTime still needs to be shown
			// starting at the receptor.
			drawActiveHold(ctx, l, songTime);

			var firstBlock:Int = store.blockAt(songTime);
			var lastBlock:Int = store.blockAt(tEnd);
			if (lastBlock >= blocks.length) lastBlock = blocks.length - 1;
			while (lastBlock >= firstBlock && blocks[lastBlock].startMs >= tEnd) lastBlock--;
			var b:Int = lastBlock;
			while (b >= firstBlock)
			{
				if (b < gpuBlocks.length)
				{
					var gb:GpuBlock = gpuBlocks[b];
					if (gb != null)
					{
						var gl:GpuLane = gb.lanes[l];
						if (gl != null) drawLane(ctx, gl, songTime, tEnd);
					}
				}
				b--;
			}
		}
	}

	function drawLane(ctx:Context3D, gl:GpuLane, from:Float, tEnd:Float):Void
	{
		// Draw holds first, then caps, then note heads, so heads stay on top of
		// their sustain bodies, matching the CPU far-to-near draw order.
		var holdCount:Int = gl.holdTimes.length;
		if (holdCount > 0)
		{
			var hf:Int = lowerBound(gl.holdTimes, from, holdCount);
			var he:Int = lowerBound(gl.holdTimes, tEnd, holdCount);
			if (he > hf)
			{
				var start:Int = holdCount - he;
				var count:Int = he - hf;
				drawRange(ctx, gl.holdChunks, start, count);
				if (gl.capChunks != null) drawRange(ctx, gl.capChunks, start, count);
			}
		}

		var first:Int = lowerBound(gl.times, from, gl.rowCount);
		var end:Int = lowerBound(gl.times, tEnd, gl.rowCount);
		if (end > first && gl.headCount > 0)
			drawRange(ctx, gl.headChunks, gl.rowCount - end, end - first);
	}

	function drawActiveHold(ctx:Context3D, l:Int, songTime:Float):Void
	{
		if (!layer.drawHolds) return;
		var k:Int = l % layer.store.keys;
		if (layer.skin.holdPiece[k] < 0) return;
		var hit:Float = layer.activeHoldHit(l);
		var len:Float = layer.activeHoldLen(l);
		if (!(len > 0) || !(hit + len > songTime)) return;
		var b:Int = layer.store.blockAt(hit);
		if (b < 0 || gpuBlocks == null || b >= gpuBlocks.length) return;
		var gb:GpuBlock = gpuBlocks[b];
		if (gb == null) return;
		var gl:GpuLane = gb.lanes[l];
		if (gl == null || gl.holdCount <= 0) return;
		var idx:Int = lowerBound(gl.holdTimes, hit, gl.holdCount);
		if (idx >= gl.holdCount || gl.holdTimes[idx] != hit) return;
		var start:Int = gl.holdCount - 1 - idx;
		drawRange(ctx, gl.holdChunks, start, 1);
		if (gl.capChunks != null) drawRange(ctx, gl.capChunks, start, 1);
	}

	function drawRange(ctx:Context3D, chunks:Array<GpuChunk>, start:Int, count:Int):Void
	{
		if (chunks == null || count <= 0) return;
		var end:Int = start + count;
		for (chunk in chunks)
		{
			var cs:Int = chunk.start;
			var ce:Int = cs + chunk.quads;
			if (ce <= start) continue;
			if (cs >= end) break;
			var q0:Int = start > cs ? start - cs : 0;
			var q1:Int = end < ce ? end - cs : chunk.quads;
			if (q1 <= q0) continue;
			ctx.setVertexBufferAt(attrUV, chunk.vbuf, 0, Context3DVertexBufferFormat.FLOAT_2);
			ctx.setVertexBufferAt(attrPos, chunk.vbuf, 2, Context3DVertexBufferFormat.FLOAT_2);
			ctx.setVertexBufferAt(attrTime, chunk.vbuf, 4, Context3DVertexBufferFormat.FLOAT_2);
			ctx.setVertexBufferAt(attrKind, chunk.vbuf, 6, Context3DVertexBufferFormat.FLOAT_1);
			ctx.setVertexBufferAt(attrAlpha, chunk.vbuf, 7, Context3DVertexBufferFormat.FLOAT_1);
			ctx.setVertexBufferAt(attrCenterY, chunk.vbuf, 8, Context3DVertexBufferFormat.FLOAT_1);
			ctx.drawTriangles(sharedIndex, q0 * 6, (q1 - q0) * 2);
			frameDrawCalls++;
		}
	}

	function disposeAllBlocks():Void
	{
		if (gpuBlocks != null)
		{
			for (b in gpuBlocks)
				if (b != null) disposeBlock(b);
		}
		gpuBlocks = null;
	}

	function disposeBlock(block:GpuBlock):Void
	{
		if (block == null || block.lanes == null) return;
		for (gl in block.lanes)
		{
			if (gl == null) continue;
			disposeChunks(gl.headChunks);
			disposeChunks(gl.holdChunks);
			disposeChunks(gl.capChunks);
		}
	}

	function disposeChunks(chunks:Array<GpuChunk>):Void
	{
		if (chunks == null) return;
		for (c in chunks)
		{
			if (c != null && c.vbuf != null)
			{
				try { c.vbuf.dispose(); } catch (e:Dynamic) {}
				c.vbuf = null;
			}
		}
	}

	static inline function lowerBound(a:Array<Float>, t:Float, n:Int):Int
	{
		var lo:Int = 0, hi:Int = n;
		while (lo < hi)
		{
			var mid:Int = (lo + hi) >>> 1;
			if (a[mid] < t) lo = mid + 1;
			else hi = mid;
		}
		return lo;
	}
}

private class GpuChunk
{
	public var vbuf:VertexBuffer3D;
	public var quads:Int;
	public var start:Int;

	public function new(vbuf:VertexBuffer3D, quads:Int, start:Int)
	{
		this.vbuf = vbuf;
		this.quads = quads;
		this.start = start;
	}
}

private class GpuLane
{
	public var times:Array<Float>;
	public var rowCount:Int = 0;
	public var headChunks:Array<GpuChunk>;
	public var headCount:Int = 0;
	public var holdChunks:Array<GpuChunk>;
	public var holdTimes:Array<Float> = [];
	public var holdLens:Array<Float> = [];
	public var holdCount:Int = 0;
	public var capChunks:Array<GpuChunk>;
	public var capCount:Int = 0;

	public function new() {}
}

private class GpuBlock
{
	public var lanes:Array<GpuLane>;

	public function new() {}
}

private class ChunkWriter
{
	var ctx:Context3D;
	var data:Float32Array;
	var centerY:Float;
	var quads:Int = 0;
	var totalQuads:Int = 0;
	public var chunks:Array<GpuChunk> = [];

	public function new(ctx:Context3D, centerY:Float, expectedQuads:Int)
	{
		this.ctx = ctx;
		this.centerY = centerY;
		var cap:Int = expectedQuads < NoteForgeGpuRenderer.CHUNK_QUADS ? expectedQuads : NoteForgeGpuRenderer.CHUNK_QUADS;
		if (cap < 1) cap = 1;
		data = new Float32Array(cap * NoteForgeGpuRenderer.FLOATS_PER_QUAD);
	}

	inline function writeVertex(arr:Float32Array, off:Int, u:Float, v:Float, x:Float, param:Float,
		time:Float, time2:Float, kind:Float, alpha:Float):Void
	{
		arr[off] = u;
		arr[off + 1] = v;
		arr[off + 2] = x;
		arr[off + 3] = param;
		arr[off + 4] = time;
		arr[off + 5] = time2;
		arr[off + 6] = kind;
		arr[off + 7] = alpha;
		arr[off + 8] = centerY;
	}

	public function addQuad(uTL:Float, vTL:Float, uTR:Float, vTR:Float, uBL:Float, vBL:Float, uBR:Float, vBR:Float,
		xL:Float, xR:Float, pTop:Float, pBottom:Float, time:Float, time2:Float, kind:Float, alpha:Float):Void
	{
		if (quads >= NoteForgeGpuRenderer.CHUNK_QUADS) flushFull();
		var f:Int = NoteForgeGpuRenderer.FLOATS_PER_VERTEX;
		var o:Int = quads * NoteForgeGpuRenderer.FLOATS_PER_QUAD;
		writeVertex(data, o, uTL, vTL, xL, pTop, time, time2, kind, alpha);
		writeVertex(data, o + f, uTR, vTR, xR, pTop, time, time2, kind, alpha);
		writeVertex(data, o + f * 2, uBL, vBL, xL, pBottom, time, time2, kind, alpha);
		writeVertex(data, o + f * 3, uBR, vBR, xR, pBottom, time, time2, kind, alpha);
		quads++;
		totalQuads++;
	}

	function flushFull():Void
	{
		upload(NoteForgeGpuRenderer.CHUNK_QUADS, data);
		data = new Float32Array(NoteForgeGpuRenderer.CHUNK_QUADS * NoteForgeGpuRenderer.FLOATS_PER_QUAD);
		quads = 0;
	}

	public function finish():Int
	{
		if (quads > 0)
		{
			if (quads == NoteForgeGpuRenderer.CHUNK_QUADS)
				upload(quads, data);
			else
			{
				var len:Int = quads * NoteForgeGpuRenderer.FLOATS_PER_QUAD;
				var exact = new Float32Array(len);
				for (i in 0...len) exact[i] = data[i];
				upload(quads, exact);
			}
			quads = 0;
		}
		return totalQuads;
	}

	function upload(count:Int, arr:Float32Array):Void
	{
		var vb = ctx.createVertexBuffer(count * 4, NoteForgeGpuRenderer.FLOATS_PER_VERTEX, Context3DBufferUsage.STATIC_DRAW);
		vb.uploadFromTypedArray(arr);
		chunks.push(new GpuChunk(vb, count, totalQuads - count));
	}
}
