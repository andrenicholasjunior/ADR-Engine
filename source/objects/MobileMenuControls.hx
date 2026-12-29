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
 * On-screen touch buttons for mobile menus.
 * Shows a d-pad, an OK button and a Back button on the overlay camera.
 * Only the topmost active set of buttons takes input.
 */
class MobileMenuControls extends FlxSpriteGroup
{
	public static inline var LEFT:Int = 0;
	public static inline var DOWN:Int = 1;
	public static inline var UP:Int = 2;
	public static inline var RIGHT:Int = 3;
	public static inline var OK:Int = 4;
	public static inline var BACK:Int = 5;
	public static inline var BUTTON_COUNT:Int = 6;

	private static var ACTIONS:Array<String> = ['ui_left', 'ui_down', 'ui_up', 'ui_right', 'accept', 'back'];
	private static var LABELS:Array<String> = ['<', 'v', '^', '>', 'OK', 'Back'];
	private static var COLORS:Array<FlxColor> = [0xFF6E9BFF, 0xFF6E9BFF, 0xFF6E9BFF, 0xFF6E9BFF, 0xFF3CCF6E, 0xFFCF6E6E];

	/** All active sets of menu buttons, in draw order. */
	private static var allControls:Array<MobileMenuControls> = [];

	private var buttons:Array<FlxSprite> = [];
	private var texts:Array<FlxText> = [];
	private var touchIDs:Array<Int> = [];
	private var held:Array<Bool> = [];
	private var pressFlags:Array<Bool> = [];
	private var releaseFlags:Array<Bool> = [];
	private var cam:FlxCamera;
	private var touchPoint:FlxPoint = FlxPoint.get();

	public function new(camera:FlxCamera)
	{
		super();
		cam = camera;
		scrollFactor.set();

		var size:Int = Std.int(Math.max(64, Math.min(110, FlxG.height * 0.14)));
		var gap:Int = Std.int(size * 0.12);
		var margin:Int = Std.int(size * 0.4);
		var bottom:Float = FlxG.height - margin;

		// D-pad center on the bottom-left.
		var padCX:Float = margin + size * 1.5 + gap;
		var padCY:Float = bottom - size * 1.5 - gap;
		// OK button on the bottom-right.
		var okSize:Int = Std.int(size * 1.25);
		// Back button on the top-left.
		var backW:Int = Std.int(size * 1.1);
		var backH:Int = Std.int(size * 0.7);

		var positions:Array<Array<Float>> = [
			[padCX - size * 1.5 - gap * 1.5, padCY - size * 0.5], // left
			[padCX - size * 0.5, padCY + size * 0.5 + gap],        // down
			[padCX - size * 0.5, padCY - size * 1.5 - gap],        // up
			[padCX + size * 0.5 + gap, padCY - size * 0.5],        // right
			[FlxG.width - margin - okSize, bottom - okSize],       // OK
			[margin, margin]                                       // Back
		];
		var sizes:Array<Array<Int>> = [
			[size, size],
			[size, size],
			[size, size],
			[size, size],
			[okSize, okSize],
			[backW, backH]
		];

		for (i in 0...BUTTON_COUNT)
		{
			var w:Int = sizes[i][0];
			var h:Int = sizes[i][1];

			var button:FlxSprite = new FlxSprite(positions[i][0], positions[i][1]);
			button.makeGraphic(w, h, FlxColor.WHITE);
			button.color = COLORS[i];
			button.alpha = 0.35;
			button.antialiasing = true;
			button.scrollFactor.set();
			buttons.push(button);
			add(button);

			var fontSize:Int = Std.int(Math.min(w, h) * 0.45);
			var label:FlxText = new FlxText(button.x, button.y, w, LABELS[i], fontSize);
			label.setFormat(Paths.font('FredokaOne-Regular.ttf'), fontSize, FlxColor.WHITE, CENTER, FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
			label.borderSize = 2;
			label.scrollFactor.set();
			label.y = button.y + (h - label.height) * 0.5;
			texts.push(label);
			add(label);

			touchIDs.push(-1);
			held.push(false);
			pressFlags.push(false);
			releaseFlags.push(false);
		}

		// Hide the buttons of the state below this one.
		for (other in allControls)
		{
			other.visible = false;
			other.resetInput();
		}
		allControls.push(this);
	}

	private function resetInput():Void
	{
		for (i in 0...BUTTON_COUNT)
		{
			touchIDs[i] = -1;
			held[i] = false;
			pressFlags[i] = false;
			releaseFlags[i] = false;
			buttons[i].alpha = 0.35;
		}
	}

	private static function getTop():MobileMenuControls
	{
		return allControls.length > 0 ? allControls[allControls.length - 1] : null;
	}

	private static function actionIndex(key:String):Int
	{
		return ACTIONS.indexOf(key);
	}

	/** True once for each menu button press. The flag is cleared when read. */
	public static function touchJustPressed(key:String):Bool
	{
		var top:MobileMenuControls = getTop();
		var index:Int = actionIndex(key);
		if (top == null || index == -1 || !top.pressFlags[index]) return false;
		top.pressFlags[index] = false;
		return true;
	}

	/** True while the menu button for this action is held. */
	public static function touchPressed(key:String):Bool
	{
		var top:MobileMenuControls = getTop();
		var index:Int = actionIndex(key);
		return top != null && index != -1 && top.held[index];
	}

	/** True once for each menu button release. The flag is cleared when read. */
	public static function touchJustReleased(key:String):Bool
	{
		var top:MobileMenuControls = getTop();
		var index:Int = actionIndex(key);
		if (top == null || index == -1 || !top.releaseFlags[index]) return false;
		top.releaseFlags[index] = false;
		return true;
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

		if (getTop() != this)
		{
			for (i in 0...BUTTON_COUNT)
			{
				pressFlags[i] = false;
				releaseFlags[i] = false;
			}
			return;
		}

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
	}

	override public function destroy():Void
	{
		allControls.remove(this);
		var top:MobileMenuControls = getTop();
		if (top != null)
		{
			top.visible = true;
			top.resetInput();
		}

		if (touchPoint != null)
			touchPoint.put();
		super.destroy();
	}
}
