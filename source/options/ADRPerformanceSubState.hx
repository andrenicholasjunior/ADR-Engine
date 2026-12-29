package options;

class ADRPerformanceSubState extends BaseOptionsMenu
{
	public function new()
	{
		title = 'Performance';
		rpcTitle = 'ADR Performance Settings';

		// NoteForge tuning is configured in the external noteforge-settings.json file.

		var overlapMs:Option = new Option('Remove Overlapped Notes (ms)',
			'Notes in the same lane closer than this many milliseconds are hidden from rendering. The chart keeps its original note count. 0 turns it off. Range: 0-100 ms.',
			'noteOverlapMs', INT);
		overlapMs.minValue = 0;
		overlapMs.maxValue = 100;
		overlapMs.displayFormat = '%v ms';
		overlapMs.changeValue = 1;
		overlapMs.scrollSpeed = 10;
		addOption(overlapMs);

		addOption(new Option('Show Note Statistics',
			'Shows Total Notes, Removed Notes and Rendered Notes during gameplay.',
			'showNoteStats', BOOL));

		addOption(new Option('Gameplay Info Display',
			'Shows notes-per-second in the FPS overlay. This is informational only.',
			'infoDisplay', STRING, ['Off', 'NPS']));

		addOption(new Option('Disable Score Pop-Ups',
			'Skips rating/combo popup sprites while preserving judgement, score, accuracy and health calculations.',
			'disablePopUpScore', BOOL));

		addOption(new Option('Periodic Garbage Collection',
			'On C++ builds, requests a garbage-collection pass every five seconds. This can replace irregular collections with periodic pauses; it is not guaranteed to improve performance.',
			'disableGCLag', BOOL));

		super();
	}
}
