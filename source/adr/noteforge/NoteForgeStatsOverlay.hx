package adr.noteforge;

import backend.Paths;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.group.FlxSpriteGroup;
import flixel.text.FlxText;
import flixel.util.FlxColor;
import flixel.text.FlxText.FlxTextBorderStyle;

/**
 * Note statistics overlay styled like the AndresHud top panels.
 *
 * Each row is a compact panel with dark translucent fill, corner brackets and
 * an underline, using FredokaOne text. The panel row is auto-fitted to the
 * screen width so large counts still fit at high density. Sprites are pooled
 * and only re-laid out when a displayed value changes.
 */
class NoteForgeStatsOverlay extends FlxSpriteGroup
{
	private static inline var MAX_ROWS:Int = 5;
	private static inline var BOX_HEIGHT:Float = 35;
	private static inline var BOX_GAP:Float = 4;
	private static inline var SIDE_MARGIN:Float = 12;
	private static inline var BOTTOM_PAD:Float = 46;
	private static inline var HORIZONTAL_PADDING:Float = 28;
	private static inline var LINE_PADDING:Float = 12;
	private static inline var BRACKET_SIZE:Float = 8;
	private static inline var BRACKET_THICKNESS:Float = 2;
	private static inline var FONT_SIZE:Int = 16;

	private static inline var PLAYER_BORDER_COLOR:FlxColor = 0xFF33CCFF;
	private static inline var PLAYER_BACKGROUND_COLOR:FlxColor = 0xFF1A4D66;

	private var backgrounds:Array<FlxSprite> = [];
	private var underlines:Array<FlxSprite> = [];
	private var brackets:Array<Array<FlxSprite>> = [];
	private var labels:Array<FlxText> = [];
	private var layoutKey:String = '';

	public function new()
	{
		super();
		scrollFactor.set();

		for (i in 0...MAX_ROWS)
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

			var label:FlxText = new FlxText(0, 0, 0, '', FONT_SIZE);
			label.wordWrap = false;
			label.autoSize = true;
			label.setFormat(Paths.font('FredokaOne-Regular.ttf'), FONT_SIZE, FlxColor.WHITE, CENTER,
				FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
			label.borderSize = 1;
			label.scrollFactor.set();
			label.visible = false;
			labels.push(label);
			add(label);
		}
	}

	private function makeRect():FlxSprite
	{
		var sprite:FlxSprite = new FlxSprite();
		sprite.makeGraphic(1, 1, FlxColor.WHITE);
		sprite.origin.set(0, 0);
		sprite.scrollFactor.set();
		sprite.antialiasing = false;
		sprite.visible = false;
		return sprite;
	}

	private function placeRect(sprite:FlxSprite, x:Float, y:Float, width:Float, height:Float,
		color:FlxColor, alpha:Float = 1):Void
	{
		sprite.setPosition(x, y);
		sprite.scale.set(Math.max(1, width), Math.max(1, height));
		sprite.color = color;
		sprite.alpha = alpha;
		sprite.visible = true;
	}

	/** Update the visible stats. Re-lays out panels only when a value changed. */
	public function updateStats(rendered:Float, maxRendered:Float, skipped:Float, loaded:Float, cacheMs:Int, streamText:String):Void
	{
		var renderedText:String = formatCount(rendered);
		var maxText:String = formatCount(maxRendered);
		var skippedText:String = formatCount(skipped);
		var loadedText:String = formatCount(loaded);
		var streamKey:String = streamText == null ? '' : streamText;
		var key:String = renderedText + '|' + maxText + '|' + skippedText + '|' + loadedText + '|' + cacheMs + '|' + streamKey;
		if (key == layoutKey) return;
		layoutKey = key;

		var rows:Array<String> = [];
		rows.push('Rendered Notes: ' + renderedText + ' (Max ' + maxText + ')');
		rows.push('Skipped: ' + skippedText);
		rows.push('In Memory: ' + loadedText);
		rows.push('Cache Load: ' + cacheMs + ' ms');
		if (streamText != null && streamText.length > 0)
			rows.push('Stream: ' + streamText);

		layoutRows(rows);
	}

	private function layoutRows(rows:Array<String>):Void
	{
		var count:Int = rows.length < MAX_ROWS ? rows.length : MAX_ROWS;
		var availableWidth:Float = Math.max(1, FlxG.width - SIDE_MARGIN * 2);

		// Measure each row and shrink panels together if any row is too wide.
		var widths:Array<Float> = [];
		var fitScales:Array<Float> = [];
		for (i in 0...count)
		{
			var label:FlxText = labels[i];
			label.text = rows[i];
			label.scale.set(1, 1);
			label.updateHitbox();
			var naturalWidth:Float = Math.max(54, label.width + HORIZONTAL_PADDING);
			var fitScale:Float = naturalWidth > availableWidth ? availableWidth / naturalWidth : 1;
			widths.push(naturalWidth * fitScale);
			fitScales.push(fitScale);
		}

		var totalHeight:Float = count * BOX_HEIGHT + Math.max(0, count - 1) * BOX_GAP;
		var rowY:Float = Math.max(0, FlxG.height - BOTTOM_PAD - totalHeight);

		for (i in 0...count)
		{
			var width:Float = widths[i];
			var fitScale:Float = fitScales[i];
			var x:Float = SIDE_MARGIN;
			var bg:FlxSprite = backgrounds[i];
			var underline:FlxSprite = underlines[i];
			var b:Array<FlxSprite> = brackets[i];
			var label:FlxText = labels[i];

			placeRect(bg, x, rowY, width, BOX_HEIGHT, PLAYER_BACKGROUND_COLOR, 0.75);
			placeRect(underline, x + LINE_PADDING * fitScale, rowY + BOX_HEIGHT - 8,
				Math.max(1, (width - LINE_PADDING * 2 * fitScale)), 2, PLAYER_BORDER_COLOR);

			var bs:Float = BRACKET_SIZE;
			var th:Float = BRACKET_THICKNESS;
			var bottom:Float = rowY + BOX_HEIGHT;
			placeRect(b[0], x, rowY, bs, th, PLAYER_BORDER_COLOR);
			placeRect(b[1], x, rowY, th, bs, PLAYER_BORDER_COLOR);
			placeRect(b[2], x + width - bs, rowY, bs, th, PLAYER_BORDER_COLOR);
			placeRect(b[3], x + width - th, rowY, th, bs, PLAYER_BORDER_COLOR);
			placeRect(b[4], x, bottom - th, bs, th, PLAYER_BORDER_COLOR);
			placeRect(b[5], x, bottom - bs, th, bs, PLAYER_BORDER_COLOR);
			placeRect(b[6], x + width - bs, bottom - th, bs, th, PLAYER_BORDER_COLOR);
			placeRect(b[7], x + width - th, bottom - bs, th, bs, PLAYER_BORDER_COLOR);

			label.scale.set(fitScale, fitScale);
			label.updateHitbox();
			label.x = x + (width - label.width) * 0.5;
			label.y = rowY + (BOX_HEIGHT - label.height) * 0.5;
			label.visible = true;

			rowY += BOX_HEIGHT + BOX_GAP;
		}

		var i:Int = count;
		while (i < MAX_ROWS)
		{
			backgrounds[i].visible = false;
			underlines[i].visible = false;
			labels[i].visible = false;
			for (part in brackets[i]) part.visible = false;
			i++;
		}
	}

	private static function formatCount(value:Float):String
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

	override public function destroy():Void
	{
		backgrounds = [];
		underlines = [];
		brackets = [];
		labels = [];
		super.destroy();
	}
}
