

package mobile.backend;

import flixel.FlxObject;
import flixel.FlxCamera;
import flixel.input.touch.FlxTouch;

/**
 * ...
 * @author: Karim Akra
 */
class TouchUtil
{
	public static var pressed(get, never):Bool;
	public static var justPressed(get, never):Bool;
	public static var justReleased(get, never):Bool;
	public static var released(get, never):Bool;
	public static var touch(get, never):FlxTouch;

	public static function overlaps(object:FlxObject, ?camera:FlxCamera):Bool
	{
		for (touch in FlxG.touches.list)
			if (touch != null && touch.overlaps(object, camera ?? object.camera))
				return true;

		return false;
	}

	public static function overlapsComplex(object:FlxObject, ?camera:FlxCamera):Bool
	{
		if (object == null) return false;

		if (camera == null)
		{
			var cams:Array<FlxCamera> = object.cameras != null ? object.cameras : (object.camera != null ? [object.camera] : FlxG.cameras.list);
			for (cam in cams)
			{
				if (cam == null) continue;
				for (touch in FlxG.touches.list)
					@:privateAccess
					if (touch != null && object.overlapsPoint(touch.getWorldPosition(cam, object._point), true, cam))
						return true;
			}
		}
		else
		{
			for (touch in FlxG.touches.list)
				@:privateAccess
				if (touch != null && object.overlapsPoint(touch.getWorldPosition(camera, object._point), true, camera))
					return true;
		}

		return false;
	}

	@:noCompletion
	private static function get_pressed():Bool
	{
		for (touch in FlxG.touches.list)
			if (touch.pressed)
				return true;

		return false;
	}

	@:noCompletion
	private static function get_justPressed():Bool
	{
		for (touch in FlxG.touches.list)
			if (touch.justPressed)
				return true;

		return false;
	}

	@:noCompletion
	private static function get_justReleased():Bool
	{
		for (touch in FlxG.touches.list)
			if (touch.justReleased)
				return true;

		return false;
	}

	@:noCompletion
	private static function get_released():Bool
	{
		for (touch in FlxG.touches.list)
			if (touch.released)
				return true;

		return false;
	}

	@:noCompletion
	private static function get_touch():FlxTouch
	{
		for (touch in FlxG.touches.list)
			if (touch != null)
				return touch;

		return FlxG.touches.getFirst();
	}
}