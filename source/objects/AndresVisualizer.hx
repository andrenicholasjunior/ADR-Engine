package objects;

import backend.Conductor;
import backend.Paths;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.group.FlxSpriteGroup;
import flixel.util.FlxColor;
import flixel.util.FlxSpriteUtil;
import openfl.display.BitmapData;
import openfl.utils.Assets as OpenFlAssets;

/**
 * Circular audio visualizer based on Visuliseer.html.
 * Draws 54 white frequency bars with a black outline around the 360 degree
 * space, an inner track ring, and the spinning circular icon at the center.
 */
class AndresVisualizer extends FlxSpriteGroup
{
	private static inline var BAR_COUNT:Int = 54;
	private static inline var BAR_WIDTH:Float = 4;
	private static inline var BAR_STROKE:Float = 2.5;
	private static inline var BASE_RADIUS:Float = 120;
	private static inline var MAX_BAR_HEIGHT:Float = 90;
	private static inline var ICON_SIZE:Float = 130;
	private static inline var ICON_BITMAP_SIZE:Int = 260;
	// Small top-left widget size (half of the original HTML canvas scale).
	private static inline var VISUALIZER_SCALE:Float = 0.5;

	private var fills:Array<FlxSprite> = [];
	private var outlines:Array<FlxSprite> = [];
	private var icon:FlxSprite;
	private var iconBaseScale:Float = 1;
	private var hasIcon:Bool = false;
	private var spinAngle:Float = 0;
	private var scaleFactor:Float = 1;
	private var uiScale:Float = 1;
	private var centreX:Float = 0;
	private var centreY:Float = 0;
	private var baseRadius:Float = 0;
	private var barWidth:Float = 0;
	private var strokeWidth:Float = 0;
	private var animTime:Float = 0;

	// Set during video rendering so bars use the pre-decoded song envelope
	// instead of the muted live audio channel.
	public var useOverrideAmplitude:Bool = false;
	public var overrideAmplitudeLeft:Float = 0;
	public var overrideAmplitudeRight:Float = 0;

	public function new()
	{
		super();
		scrollFactor.set();

		uiScale = FlxG.height / 720;
		if(uiScale < 0.5) uiScale = 0.5;
		scaleFactor = uiScale * VISUALIZER_SCALE;
		var outerRadius:Float = (BASE_RADIUS + MAX_BAR_HEIGHT) * scaleFactor;
		// Top-left corner, directly below the FPS/MEM counter.
		centreX = outerRadius + 14 * uiScale;
		centreY = outerRadius + 52 + 10 * uiScale;
		baseRadius = BASE_RADIUS * scaleFactor;
		barWidth = BAR_WIDTH * scaleFactor;
		strokeWidth = BAR_STROKE * scaleFactor;

		buildRing();
		buildIcon();
		buildBars();
		updateBars(0);
	}

	private function buildRing():Void
	{
		var radius:Float = baseRadius - 4 * scaleFactor;
		var ringPx:Int = Std.int(Math.ceil((radius + 4) * 2));
		if(ringPx < 4) ringPx = 4;
		var ring:FlxSprite = new FlxSprite();
		ring.makeGraphic(ringPx, ringPx, FlxColor.TRANSPARENT);
		FlxSpriteUtil.drawCircle(ring, ringPx * 0.5, ringPx * 0.5, radius, FlxColor.TRANSPARENT, {
			thickness: Math.max(1, 2 * scaleFactor),
			color: 0x66FFFFFF,
			pixelHinting: false
		});
		ring.x = centreX - ringPx * 0.5;
		ring.y = centreY - ringPx * 0.5;
		ring.antialiasing = true;
		add(ring);
	}

	private function buildIcon():Void
	{
		var source:BitmapData = loadIconBitmap();
		if(source == null) return;

		var masked:BitmapData = new BitmapData(ICON_BITMAP_SIZE, ICON_BITMAP_SIZE, true, 0x00000000);
		var half:Float = ICON_BITMAP_SIZE * 0.5;
		var radiusSq:Float = half * half;
		var sw:Float = source.width;
		var sh:Float = source.height;
		for (y in 0...ICON_BITMAP_SIZE)
		{
			var dy:Float = y + 0.5 - half;
			var sy:Int = Std.int((y + 0.5) / ICON_BITMAP_SIZE * sh);
			if(sy >= source.height) sy = source.height - 1;
			for (x in 0...ICON_BITMAP_SIZE)
			{
				var dx:Float = x + 0.5 - half;
				if(dx * dx + dy * dy > radiusSq) continue;
				var sx:Int = Std.int((x + 0.5) / ICON_BITMAP_SIZE * sw);
				if(sx >= source.width) sx = source.width - 1;
				masked.setPixel32(x, y, source.getPixel32(sx, sy));
			}
		}

		icon = new FlxSprite();
		icon.loadGraphic(masked);
		icon.centerOrigin();
		icon.antialiasing = true;
		iconBaseScale = (ICON_SIZE * scaleFactor) / ICON_BITMAP_SIZE;
		icon.scale.set(iconBaseScale, iconBaseScale);
		// Pivot (origin) stays fixed in screen space while scaling and flipping.
		icon.x = centreX - ICON_BITMAP_SIZE * 0.5;
		icon.y = centreY - ICON_BITMAP_SIZE * 0.5;
		add(icon);
		hasIcon = true;
	}

	private static function loadIconBitmap():BitmapData
	{
		var path:String = Paths.getSharedPath('visuals/icon.png');
		#if sys
		if(sys.FileSystem.exists(path))
		{
			var bitmap:BitmapData = BitmapData.fromFile(path);
			if(bitmap != null) return bitmap;
		}
		#end
		if(OpenFlAssets.exists(path))
			return OpenFlAssets.getBitmapData(path);
		return null;
	}

	private function buildBars():Void
	{
		var base:FlxSprite = new FlxSprite().makeGraphic(1, 1, FlxColor.WHITE);
		for (i in 0...BAR_COUNT)
		{
			var outline:FlxSprite = new FlxSprite();
			outline.loadGraphic(base.graphic, false, 1, 1);
			outline.origin.set(0.5, 1);
			outline.color = FlxColor.BLACK;
			outline.antialiasing = false;

			var fill:FlxSprite = new FlxSprite();
			fill.loadGraphic(base.graphic, false, 1, 1);
			fill.origin.set(0.5, 1);
			fill.color = FlxColor.WHITE;
			fill.antialiasing = false;

			var angle:Float = (i / BAR_COUNT) * Math.PI * 2;
			var anchorX:Float = centreX + Math.sin(angle) * baseRadius;
			var anchorY:Float = centreY - Math.cos(angle) * baseRadius;
			var angleDeg:Float = (i / BAR_COUNT) * 360;

			outline.x = anchorX - 0.5;
			outline.y = anchorY - 1;
			outline.angle = angleDeg;
			outline.scale.x = barWidth + strokeWidth;
			outlines.push(outline);
			add(outline);

			fill.x = anchorX - 0.5;
			fill.y = anchorY - 1;
			fill.angle = angleDeg;
			fill.scale.x = barWidth;
			fills.push(fill);
			add(fill);
		}
	}

		override public function update(elapsed:Float):Void
	{
		super.update(elapsed);
		if(!visible) return;

		animTime += elapsed;
		spinAngle += elapsed * 1.8;
		if(hasIcon && icon != null)
			icon.scale.x = iconBaseScale * Math.cos(spinAngle);

		updateBars(elapsed);
	}

	private function updateBars(elapsed:Float):Void
	{
		var time:Float = animTime;
		var ampLeft:Float = 0;
		var ampRight:Float = 0;
		if(useOverrideAmplitude)
		{
			ampLeft = overrideAmplitudeLeft;
			ampRight = overrideAmplitudeRight;
		}
		else
		{
			var music = FlxG.sound.music;
			if(music != null && music.playing)
			{
				ampLeft = music.amplitudeLeft;
				ampRight = music.amplitudeRight;
			}
		}
		// Range check also rejects NaN.
		if(!(ampLeft > 0)) ampLeft = 0; else if(ampLeft > 1) ampLeft = 1;
		if(!(ampRight > 0)) ampRight = 0; else if(ampRight > 1) ampRight = 1;


		var beatPulse:Float = 0;
		if(Conductor.crochet > 0)
		{
			var beatPos:Float = Conductor.songPosition % Conductor.crochet;
			if(beatPos < 0) beatPos += Conductor.crochet;
			beatPulse = Math.pow(1 - beatPos / Conductor.crochet, 2) * 0.2;
		}

		var minHeight:Float = 4 * scaleFactor;
		var maxExtra:Float = (MAX_BAR_HEIGHT - 4) * scaleFactor;
		for (i in 0...BAR_COUNT)
		{
			var amp:Float = i < Std.int(BAR_COUNT * 0.5) ? ampLeft : ampRight;
			var level:Float = 0.2 + Math.min(1, amp * 2.4) * 0.95 + beatPulse;
			var wobble:Float = 0.55 + 0.45 * Math.sin(time * (3.1 + (i % 7) * 0.45) + i * 1.9)
				* Math.cos(time * (1.7 + (i % 5) * 0.3) - i * 0.7);
			var value:Float = level * (0.6 + 0.4 * wobble);
			if(value > 1) value = 1;
			if(value < 0.05) value = 0.05;
			var height:Float = minHeight + value * maxExtra;
			fills[i].scale.y = height;
			outlines[i].scale.y = height + strokeWidth;
		}
	}
}
