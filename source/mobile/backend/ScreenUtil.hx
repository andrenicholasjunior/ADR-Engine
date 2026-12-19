package mobile.backend;

import lime.math.Rectangle;

/**
 * A Utility class to get mobile screen related informations.
 */
class ScreenUtil
{
	/**
	 * Get a `Rectangle` that contains the dimensions of the screen's notch/cutout.
	 * Returns an empty rectangle on platforms without cutout support.
	 */
	public static function getNotchRect():Rectangle
	{
		final notchRect:Rectangle = new Rectangle();

		#if android
		try
		{
			for (rect in mobile.external.android.ScreenUtil.getCutoutDimensions())
			{
				if (rect == null) continue;
				notchRect.x += rect.x;
				notchRect.y += rect.y;
				notchRect.width += rect.width;
				notchRect.height += rect.height;
			}
		}
		catch (e:Dynamic)
		{
			trace('[PE Mobile] Could not read cutout dimensions: ' + Std.string(e));
		}
		#end

		return notchRect;
	}
}
