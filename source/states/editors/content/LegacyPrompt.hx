package states.editors.content;

import backend.MusicBeatSubstate;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.text.FlxText;
import flixel.ui.FlxButton;
import flixel.util.FlxColor;
import flixel.util.FlxSpriteUtil;

/**
 * Psych Engine 0.7.3 style confirmation prompt (grey rounded panel with
 * classic FlxButton OK/CANCEL buttons). Used by the ChartingState so its
 * prompts do not use the Psych 1.0 UI.
 */
class LegacyPrompt extends MusicBeatSubstate
{
	private var title:String;
	private var yesFunction:Void->Void;
	private var noFunction:Void->Void;
	private var yesLabel:String;
	private var noLabel:String;
	private var confirmed:Bool = false;
	private var blockInput:Float = 0.1;

	public function new(title:String, yesFunction:Void->Void, ?noFunction:Void->Void, ?yesLabel:String, ?noLabel:String)
	{
		super();
		this.title = title;
		this.yesFunction = yesFunction;
		this.noFunction = noFunction;
		this.yesLabel = yesLabel != null ? yesLabel : 'OK';
		this.noLabel = noLabel != null ? noLabel : 'CANCEL';
	}

	override public function create():Void
	{
		super.create();
		cameras = [FlxG.cameras.list[FlxG.cameras.list.length - 1]];

		var panelBg:FlxSprite = new FlxSprite();
		panelBg.makeGraphic(304, 154, FlxColor.TRANSPARENT);
		FlxSpriteUtil.drawRoundRect(panelBg, 0, 0, 304, 154, 20, 20, 0xFF000000);
		panelBg.screenCenter();
		panelBg.cameras = cameras;
		add(panelBg);

		var panel:FlxSprite = new FlxSprite();
		panel.makeGraphic(300, 150, FlxColor.TRANSPARENT);
		FlxSpriteUtil.drawRoundRect(panel, 0, 0, 300, 150, 18, 18, 0xFF999999);
		panel.screenCenter();
		panel.cameras = cameras;
		add(panel);

		var text:FlxText = new FlxText(0, 0, 300, title, 16);
		text.alignment = CENTER;
		text.screenCenter();
		text.y = panel.y + 26;
		text.cameras = cameras;
		add(text);

		var yesButton:FlxButton = new FlxButton(0, panel.y + panel.height - 34, yesLabel, onYes);
		yesButton.screenCenter(X);
		yesButton.x -= yesButton.width * 0.65;
		yesButton.cameras = cameras;
		add(yesButton);

		var noButton:FlxButton = new FlxButton(0, panel.y + panel.height - 34, noLabel, onNo);
		noButton.screenCenter(X);
		noButton.x += noButton.width * 0.65;
		noButton.cameras = cameras;
		add(noButton);
	}

	function onYes():Void
	{
		if(confirmed) return;
		confirmed = true;
		close();
		if(yesFunction != null) yesFunction();
	}

	function onNo():Void
	{
		if(confirmed) return;
		confirmed = true;
		close();
		if(noFunction != null) noFunction();
	}

	override public function update(elapsed:Float):Void
	{
		super.update(elapsed);
		blockInput = Math.max(0, blockInput - elapsed);
		if(blockInput <= 0 && FlxG.keys.justPressed.ESCAPE)
		{
			onNo();
		}
	}
}
