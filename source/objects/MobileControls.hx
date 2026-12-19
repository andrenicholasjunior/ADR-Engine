package objects;

import backend.Paths;
import flixel.FlxCamera;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.group.FlxSpriteGroup;
import flixel.input.touch.FlxTouch;
import flixel.math.FlxPoint;
import flixel.text.FlxText;
import flixel.text.FlxText.FlxTextBorderStyle;
import flixel.util.FlxColor;

/**
 * On-screen touch controls for mobile builds.
 * Shows four note buttons (left, down, up, right) and a pause button.
 * The buttons are made for the overlay camera so camera effects do not move them.
 */
class MobileControls extends FlxSpriteGroup
{
	public static inline var BUTTON_COUNT:Int = 5;
	public static inline var PAUSE_BUTTON:Int = 4;

	private static var LABELS:Array<String> = ['<', 'v', '^', '>', 'II'];
	private static var NOTE_COLORS:Array<FlxColor> = [0xFFC24B99, 0xFF00FFFF, 0xFF12FA05, 0xFFF9393F];
	private static inline var PAUSE_COLOR:FlxColor = 0xFF6E6E6E;

	private var buttons:Array<FlxSprite> = [];
	private var texts:Array<FlxText> = [];
	private var touchIDs:Array<Int> = [];
	private var held:Array<Bool> = [];
	private var pressFlags:Array<Bool> = [];
	private var releaseFlags:Array<Bool> = [];
	private var cam:FlxCamera;
	private var touchPoint:FlxPoint = FlxPoint.get();

	/** True for the frame the pause button is pressed. */
	public var pausePressed:Bool = false;

	public function new(camera:FlxCamera)
	{
		super();
		cam = camera;
		scrollFactor.set();

		var size:Int = Std.int(Math.max(84, Math.min(150, FlxG.height * 0.17)));
		var gap:Int = Std.int(size * 0.16);
		var margin:Int = Std.int(gap * 1.5);
		var bottomY:Float = FlxG.height - margin - size;
		var leftX:Float = margin;
		var rightX:Float = FlxG.width - margin - size;

		// 0 = left, 1 = down, 2 = up, 3 = right, 4 = pause
		var positions:Array<Array<Float>> = [
			[leftX, bottomY],
			[leftX + size + gap, bottomY],
			[rightX - size - gap, bottomY],
			[rightX, bottomY],
			[rightX, margin]
		];

		for (i in 0...BUTTON_COUNT)
		{
			var isPause:Bool = i == PAUSE_BUTTON;
			var buttonSize:Int = isPause ? Std.int(size * 0.62) : size;
			var color:FlxColor = isPause ? PAUSE_COLOR : NOTE_COLORS[i];

			var button:FlxSprite = new FlxSprite(positions[i][0], positions[i][1]);
			button.makeGraphic(buttonSize, buttonSize, FlxColor.WHITE);
			button.color = color;
			button.alpha = 0.35;
			button.antialiasing = true;
			button.scrollFactor.set();
			buttons.push(button);
			add(button);

			var fontSize:Int = Std.int(buttonSize * 0.5);
			var label:FlxText = new FlxText(button.x, button.y, buttonSize, LABELS[i], fontSize);
			label.setFormat(Paths.font('FredokaOne-Regular.ttf'), fontSize, FlxColor.WHITE, CENTER, FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
			label.borderSize = 2;
			label.scrollFactor.set();
			label.y = button.y + (buttonSize - label.height) * 0.5;
			texts.push(label);
			add(label);

			touchIDs.push(-1);
			held.push(false);
			pressFlags.push(false);
			releaseFlags.push(false);
		}
	}

	public inline function isHeld(button:Int):Bool
	{
		return button >= 0 && button < held.length && held[button];
	}

	public inline function wasPressed(button:Int):Bool
	{
		return button >= 0 && button < pressFlags.length && pressFlags[button];
	}

	public inline function wasReleased(button:Int):Bool
	{
		return button >= 0 && button < releaseFlags.length && releaseFlags[button];
	}

	private function isInside(button:Int, x:Float, y:Float):Bool
	{
		var spr:FlxSprite = buttons[button];
		return x >= spr.x && x <= spr.x + spr.width && y >= spr.y && y <= spr.y + spr.height;
	}

	private function isTouchInside(button:Int, touch:FlxTouch):Bool
	{
		touch.getScreenPosition(cam, touchPoint);
		return isInside(button, touchPoint.x, touchPoint.y);
	}

	override public function update(elapsed:Float):Void
	{
		super.update(elapsed);

		for (i in 0...BUTTON_COUNT)
		{
			pressFlags[i] = false;
			releaseFlags[i] = false;
		}

		// Let go of a button when its touch ends or moves off the button.
		for (i in 0...BUTTON_COUNT)
		{
			var id:Int = touchIDs[i];
			if (id == -1) continue;
			var touch:FlxTouch = FlxG.touches.getByID(id);
			if (touch == null || !touch.pressed || !isTouchInside(i, touch))
				touchIDs[i] = -1;
		}

		// Give new touches to the button under the finger.
		for (touch in FlxG.touches.list)
		{
			if (touch == null || !touch.pressed || !touch.justPressed) continue;
			if (touchIDs.contains(touch.touchPointID)) continue;

			for (i in 0...BUTTON_COUNT)
			{
				if (touchIDs[i] == -1 && isTouchInside(i, touch))
				{
					touchIDs[i] = touch.touchPointID;
					break;
				}
			}
		}

		for (i in 0...BUTTON_COUNT)
		{
			var isDown:Bool = touchIDs[i] != -1;
			if (isDown && !held[i]) pressFlags[i] = true;
			if (!isDown && held[i]) releaseFlags[i] = true;
			held[i] = isDown;
			buttons[i].alpha = isDown ? 0.7 : 0.35;
		}

		pausePressed = pressFlags[PAUSE_BUTTON];
	}

	override public function destroy():Void
	{
		if (touchPoint != null)
			touchPoint.put();
		super.destroy();
	}
}
