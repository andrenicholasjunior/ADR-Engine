package mobile.options;

import options.BaseOptionsMenu;
import options.Option;

class MobileOptionsSubState extends BaseOptionsMenu
{
	final exControlTypes:Array<String> = ["NONE", "SINGLE", "DOUBLE", "ARROWS"];
	final hintOptions:Array<String> = ["No Gradient", "No Gradient (Old)", "Gradient", "Bars only", "Hidden"];
	var option:Option;

	public function new()
	{
		title = 'Mobile Options';
		rpcTitle = 'Mobile Options Menu';

		option = new Option('Hitbox Layout', 'Select the layout for the hitboxes.\nSome contain extra programmable lanes.',
			'extraHints', STRING, exControlTypes);
		#if TOUCH_CONTROLS_ALLOWED
		option.onChange = () ->
		{
			if (PlayState.instance != null && PlayState.instance.hitbox != null)
			{
				PlayState.instance.removeHitbox();
				PlayState.instance.addHitbox();
			}
		};
		#end
		addOption(option);

		#if TOUCH_CONTROLS_ALLOWED
		option = new Option('Mobile Controls Opacity',
			'Selects the opacity for the mobile buttons.\nDo not set it to 0 or the buttons become invisible.',
			'controlsAlpha', PERCENT);
		option.scrollSpeed = 1;
		option.minValue = 0.001;
		option.maxValue = 1;
		option.changeValue = 0.1;
		option.decimals = 1;
		option.onChange = () ->
		{
			if (touchPad != null)
				touchPad.alpha = curOption.getValue();
			if (PlayState.instance != null && PlayState.instance.touchPad != null)
				PlayState.instance.touchPad.alpha = curOption.getValue();
			ClientPrefs.toggleVolumeKeys();
		};
		addOption(option);
		#end

		#if mobile
		option = new Option('Allow Phone Screensaver',
			'If checked, the phone will sleep after going inactive for a few seconds.\n(The time depends on your phone\'s options)', 'screensaver', BOOL);
		option.onChange = () -> lime.system.System.allowScreenTimeout = curOption.getValue();
		addOption(option);
		#end

		option = new Option('Hitbox Design', 'Choose how your hitbox should look like.', 'hitboxType', STRING, hintOptions);
		addOption(option);

		option = new Option('Hitbox Position', 'If checked, the hitbox will be put at the bottom of the screen, otherwise it will stay at the top.',
			'hitbox2', BOOL);
		addOption(option);

		option = new Option('Dynamic Controls Color',
			'If checked, the mobile controls color will be set to the notes color in your settings.\n(Has effect during gameplay only)', 'dynamicColors', BOOL);
		addOption(option);

		super();
	}
}
