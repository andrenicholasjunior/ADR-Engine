package objects;

import backend.Paths;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.group.FlxSpriteGroup;
import flixel.math.FlxMath;
import flixel.text.FlxText;
import flixel.text.FlxText.FlxTextBorderStyle;
import flixel.util.FlxColor;

/**
 * Andres Hud V0.2.1
 * Native PlayState HUD: five count panels in botplay, compact score panel in normal play.
 */
class AndresHud extends FlxSpriteGroup
{
	private static inline var BOX_HEIGHT:Float = 35;
	private static inline var BOX_GAP:Float = 8;
	private static inline var HORIZONTAL_PADDING:Float = 28;
	private static inline var LINE_PADDING:Float = 12;
	private static inline var BRACKET_SIZE:Float = 8;
	private static inline var BRACKET_THICKNESS:Float = 2;
	private static inline var FONT_SIZE:Int = 16;

	private var backgrounds:Array<FlxSprite> = [];
	private var underlines:Array<FlxSprite> = [];
	private var brackets:Array<Array<FlxSprite>> = [];
	private var labels:Array<FlxText> = [];
	private var hudY:Float = 0;
	private var botplayMode:Bool = false;
	private var normalText:String = '[Score: 0] [Misses: 0] [Accuracy: 0%]';
	private var botplayValues:Array<String> = ['0 / 0', '0', '0', '0', '0 / 0'];

	private var opponentBorderColor:FlxColor = 0xFFA349A4;
	private var opponentBackgroundColor:FlxColor = 0xFF391A3A;
	private static inline var PLAYER_BORDER_COLOR:FlxColor = 0xFF33CCFF;
	private static inline var PLAYER_BACKGROUND_COLOR:FlxColor = 0xFF1A4D66;

	public function new()
	{
		super();
		scrollFactor.set();

		// Build all graphic layers first so the text is always rendered on top.
		for (i in 0...5)
		{
			var background:FlxSprite = makeRect();
			backgrounds.push(background);
			add(background);

			var underline:FlxSprite = makeRect();
			underlines.push(underline);
			add(underline);

			var parts:Array<FlxSprite> = [];
			for (_ in 0...8)
			{
				var part:FlxSprite = makeRect();
				parts.push(part);
				add(part);
			}
			brackets.push(parts);
		}

		for (i in 0...5)
		{
			var label:FlxText = new FlxText(0, 0, 0, '0', FONT_SIZE);
			label.wordWrap = false;
			label.autoSize = true;
			// A single shadow draw costs two text draws; the 8-way outline costs ten.
			label.setFormat(Paths.font('FredokaOne-Regular.ttf'), FONT_SIZE, FlxColor.WHITE, CENTER,
				FlxTextBorderStyle.SHADOW, FlxColor.BLACK);
			label.borderSize = 1;
			label.scrollFactor.set();
			labels.push(label);
			add(label);
		}

		setValues('0 / 0', '0', '0', '0', '0 / 0');
		labels[2].text = normalText;
	}

	private function makeRect():FlxSprite
	{
		var sprite:FlxSprite = new FlxSprite();
		sprite.makeGraphic(1, 1, FlxColor.WHITE);
		// makeGraphic centers the origin; keep it at the top-left so scaled
		// rectangles draw from their x/y instead of shifting by half their size.
		sprite.origin.set(0, 0);
		sprite.scrollFactor.set();
		sprite.antialiasing = false;
		return sprite;
	}

	private function placeRect(sprite:FlxSprite, x:Float, y:Float, width:Float, height:Float,
		color:FlxColor, alpha:Float = 1):Void
	{
		sprite.setPosition(x, y);
		sprite.scale.set(Math.max(1, width), Math.max(1, height));
		sprite.color = color;
		sprite.alpha = alpha;
	}

	/** Uses the active opponent character's health color, matching the HUD prototype. */
	public function setOpponentColor(rgb:Array<Int>):Void
	{
		if (rgb == null || rgb.length < 3) return;
		var r:Int = Std.int(FlxMath.bound(rgb[0], 0, 255));
		var g:Int = Std.int(FlxMath.bound(rgb[1], 0, 255));
		var b:Int = Std.int(FlxMath.bound(rgb[2], 0, 255));
		var nextBorder:FlxColor = FlxColor.fromRGB(r, g, b);
		var nextBackground:FlxColor = FlxColor.fromRGB(Std.int(r * 0.35), Std.int(g * 0.35), Std.int(b * 0.35));
		if (opponentBorderColor == nextBorder && opponentBackgroundColor == nextBackground) return;
		opponentBorderColor = nextBorder;
		opponentBackgroundColor = nextBackground;
		layout();
	}

	public function setHudY(value:Float):Void
	{
		if (hudY == value) return;
		hudY = value;
		layout();
	}

	public function setBotplayMode(enabled:Bool):Void
	{
		if (botplayMode == enabled) return;
		botplayMode = enabled;
		for (i in 0...labels.length)
			labels[i].text = botplayMode ? botplayValues[i] : (i == 2 ? normalText : '');
		layout();
	}

	public function setNormalText(value:String):Void
	{
		if (normalText == value) return;
		normalText = value;
		if (!botplayMode && labels.length > 2)
		{
			labels[2].text = normalText;
			layout();
		}
	}

	/**
	 * PlayState formats every value with the same formatter used by ScoreTxt and
	 * combo-number popups, then passes the final five strings here. This HUD does
	 * not maintain counters or calculate note totals of its own.
	 */
	public function setValues(opponentNpsText:String, opponentCountText:String, totalCountText:String,
		playerCountText:String, playerMaxNpsText:String):Void
	{
		botplayValues = [opponentNpsText, opponentCountText, totalCountText, playerCountText, playerMaxNpsText];
		if (botplayMode)
		{
			var changed:Bool = false;
			for (i in 0...labels.length)
				if (labels[i].text != botplayValues[i])
				{
					labels[i].text = botplayValues[i];
					changed = true;
				}
			if (changed) layout();
		}
	}

	private function layout():Void
	{
		if (labels.length != 5 || backgrounds.length != 5) return;

		var visibleIndices:Array<Int> = botplayMode ? [0, 1, 2, 3, 4] : [2];
		for (i in 0...5)
		{
			var isVisible:Bool = visibleIndices.indexOf(i) != -1;
			backgrounds[i].visible = isVisible;
			underlines[i].visible = isVisible;
			labels[i].visible = isVisible;
			for (part in brackets[i]) part.visible = isVisible;
		}

		var widths:Array<Float> = [];
		var naturalTotal:Float = 0;
		for (i in visibleIndices)
		{
			labels[i].scale.set(1, 1);
			labels[i].updateHitbox();
			var boxWidth:Float = Math.max(54, labels[i].width + HORIZONTAL_PADDING);
			widths.push(boxWidth);
			naturalTotal += boxWidth;
		}
		if (botplayMode) naturalTotal += BOX_GAP * (visibleIndices.length - 1);

		// Match the compact Lua reference: preserve natural panel widths for short
		// values, but cap the whole five-panel row so large counters cannot stretch
		// from edge to edge. The labels and panel geometry shrink together.
		var availableWidth:Float = Math.max(1, FlxG.width * 0.58);
		var fitScale:Float = naturalTotal > availableWidth ? availableWidth / naturalTotal : 1;
		var cursorX:Float = (FlxG.width - naturalTotal * fitScale) * 0.5;
		// Keep the prototype's 35px panel height even when long values force the
		// row to compress horizontally.
		var boxHeight:Float = BOX_HEIGHT;

		for (visibleIndex in 0...visibleIndices.length)
		{
			var i:Int = visibleIndices[visibleIndex];
			var width:Float = widths[visibleIndex] * fitScale;
			var x:Float = cursorX;
			var bgColor:FlxColor;
			var borderColor:FlxColor;
			var bgAlpha:Float = 0.75;
			switch (i)
			{
				case 0, 1:
					bgColor = opponentBackgroundColor;
					borderColor = opponentBorderColor;
				case 2:
					bgColor = FlxColor.BLACK;
					borderColor = FlxColor.WHITE;
					bgAlpha = 0.60;
				default:
					bgColor = PLAYER_BACKGROUND_COLOR;
					borderColor = PLAYER_BORDER_COLOR;
			}

			placeRect(backgrounds[i], x, hudY, width, boxHeight, bgColor, bgAlpha);
			placeRect(underlines[i], x + LINE_PADDING * fitScale, hudY + BOX_HEIGHT - 8,
				Math.max(1, (widths[visibleIndex] - LINE_PADDING * 2) * fitScale), 2, borderColor);

			var b:Array<FlxSprite> = brackets[i];
			var bs:Float = BRACKET_SIZE;
			var th:Float = BRACKET_THICKNESS;
			var bottom:Float = hudY + boxHeight;
			placeRect(b[0], x, hudY, bs, th, borderColor);
			placeRect(b[1], x, hudY, th, bs, borderColor);
			placeRect(b[2], x + width - bs, hudY, bs, th, borderColor);
			placeRect(b[3], x + width - th, hudY, th, bs, borderColor);
			placeRect(b[4], x, bottom - th, bs, th, borderColor);
			placeRect(b[5], x, bottom - bs, th, bs, borderColor);
			placeRect(b[6], x + width - bs, bottom - th, bs, th, borderColor);
			placeRect(b[7], x + width - th, bottom - bs, th, bs, borderColor);

			var label:FlxText = labels[i];
			label.scale.set(fitScale, fitScale);
			label.updateHitbox();
			label.x = x + (width - label.width) * 0.5;
			// Vertically center the fitted text inside the fixed-height prototype box.
			label.y = hudY + (boxHeight - label.height) * 0.5;
			if (botplayMode) cursorX += (widths[visibleIndex] + BOX_GAP) * fitScale;
		}
	}
}
