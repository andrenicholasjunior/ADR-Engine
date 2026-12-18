package options;

class AndresHudSubState extends BaseOptionsMenu
{
	public function new()
	{
		title = 'AndreHud';
		rpcTitle = 'AndreHud Settings';

		addOption(new Option('Enable AndreHud',
			'Turns the native Andres HUD on or off during gameplay.',
			'enableAndresHud', BOOL));

		addOption(new Option('Enable Visualizer',
			'Turns the circular audio visualizer around the icon on or off during gameplay.',
			'enableAndresVisualizer', BOOL));

		super();
	}
}
