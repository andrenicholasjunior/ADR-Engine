package options;

class PerformanceSubState extends BaseOptionsMenu
{
	public function new()
	{
		title = 'Performance';
		rpcTitle = 'NoteForge Performance Settings';

		// Master switch: when off, gameplay uses the standard Psych note renderer.
		addOption(new Option('Enable NoteForge (Note Optimizer)',
			'Uses NoteForge for optimized note rendering, chart caching and streaming. Turn this off to completely bypass NoteForge and use the standard Psych Engine note renderer with full note arrays.',
			'enableNoteForge', BOOL));

		addOption(new Option('GPU Note Rendering',
			'Renders notes with GPU vertex buffers and a time shader instead of CPU quad batches. While enabled, all visible notes are kept on screen without note skip, overlap culling or dense merging. Turn this off to use the CPU note renderer.',
			'gpuRendering', BOOL));

		addOption(new Option('Enable Note Overlap Culling',
			'Skips note heads that would land on the same pixels in very dense lanes. Keeps the stacked look and cuts drawn notes to keep 60 FPS.',
			'noteOverlapCulling', BOOL));

		var overlapMs:Option = new Option('Remove Overlapped Notes (ms)',
			'Notes in the same lane closer than this many milliseconds are hidden from rendering. The chart keeps its original note count. 0 turns it off. Range: 0-100 ms.',
			'noteOverlapMs', INT);
		overlapMs.minValue = 0;
		overlapMs.maxValue = 100;
		overlapMs.displayFormat = '%v ms';
		overlapMs.changeValue = 1;
		overlapMs.scrollSpeed = 10;
		addOption(overlapMs);

		addOption(new Option('Enable Density Optimizer',
			'Merges extremely dense note lanes into one strip with a merged hold bar to keep 60 FPS. Turn this off to use the normal NoteForge renderer for every note. Ignored while GPU Note Rendering is enabled.',
			'noteForgeDenseOptimizer', BOOL));

		var streamMode:Option = new Option('Streaming Mode',
			'Controls how NoteForge loads chart sections during gameplay. Auto streams only split charts. Off loads the whole chart at start. On always streams.',
			'noteStreamMode', STRING, ['Auto', 'On', 'Off']);
		addOption(streamMode);

		var preload:Option = new Option('Preload Distance',
			'How many seconds of chart NoteForge loads ahead when streaming is active.',
			'noteStreamAhead', INT);
		preload.minValue = 3;
		preload.maxValue = 30;
		preload.displayFormat = '%v s';
		preload.defaultValue = 8;
		addOption(preload);

		var loadThreads:Option = new Option('Chart Loading Threads',
			'Number of background threads used to load chart data. 0 loads on the main thread.',
			'noteLoadThreads', INT);
		loadThreads.minValue = 0;
		loadThreads.maxValue = 16;
		addOption(loadThreads);

		addOption(new Option('JSON Streaming',
			'Streams split chart JSON files instead of loading the full file into memory.',
			'jsonStreaming', BOOL));

		var renderSkip:Option = new Option('Note Render Skip',
			'Minimum pixel distance between drawn notes in one lane. 0 draws every note unless overlap culling is on.',
			'noteDrawSkip', FLOAT);
		renderSkip.minValue = 0;
		renderSkip.maxValue = 4;
		renderSkip.changeValue = 0.25;
		renderSkip.scrollSpeed = 5;
		renderSkip.decimals = 2;
		renderSkip.displayFormat = '%v px';
		addOption(renderSkip);

		var laneCompaction:Option = new Option('Lane Density Compaction',
			'Distance in pixels over which very dense lanes are merged into one strip. 0 turns lane merging off.',
			'noteForgeDensityPx', FLOAT);
		laneCompaction.minValue = 0;
		laneCompaction.maxValue = 10;
		laneCompaction.changeValue = 0.5;
		laneCompaction.scrollSpeed = 5;
		laneCompaction.decimals = 2;
		laneCompaction.displayFormat = '%v px';
		addOption(laneCompaction);

		var laneOffset:Option = new Option('Lane Horizontal Offset',
			'Moves NoteForge note lanes left or right in pixels.',
			'noteForgeLaneOffset', FLOAT);
		laneOffset.minValue = -16;
		laneOffset.maxValue = 16;
		laneOffset.changeValue = 1;
		laneOffset.scrollSpeed = 10;
		laneOffset.displayFormat = '%v px';
		addOption(laneOffset);

		addOption(new Option('Disable Note Shaders',
			'Disables RGB shaders on notes, hold notes, strum receptors and note splashes.',
			'disableNoteShaders', BOOL));

		addOption(new Option('Render Stage Assets',
			'Draws characters, stage and background during gameplay. Turn off to hide them for more performance.',
			'charsAndBG', BOOL));

		addOption(new Option('Show Note Statistics',
			'Shows Total Notes, Removed Notes and Rendered Notes during gameplay.',
			'showNoteStats', BOOL));

		// Popup controls ported from legacy ADR. The master toggle is positive and on by default.
		addOption(new Option('Enable Score Pop-Ups',
			'When enabled, rating images, combo labels and combo-number images can appear according to their individual toggles. Disabling this hides all popup graphics without changing judgement, score, accuracy or health.',
			'enablePopUpScore', BOOL));
		addOption(new Option('Show Rating Pop-Up',
			'Creates the rating sprite after a successful hit.', 'showRatingPopup', BOOL));
		addOption(new Option('Show Combo Number Pop-Up',
			'Creates the individual combo digits after a successful hit.', 'showNumPopup', BOOL));
		addOption(new Option('Show Combo Label Pop-Up',
			'Creates the combo label sprite after a successful hit.', 'showComboPopup', BOOL));
		addOption(new Option('Periodic Garbage Collection',
			'On C++ builds, requests a garbage-collection pass every five seconds. This may replace irregular collections with predictable pauses, but it is not guaranteed to improve performance.',
			'disableGCLag', BOOL));

		// Legacy ADR script callback suppression. These options affect script hooks,
		// not built-in game logic. They can break mods that rely on those hooks.
		addOption(new Option('Disable Lua Scripts',
			'Completely skips Lua script callbacks. Built-in game logic remains active.', 'disableLuaScripts', BOOL));
		addOption(new Option('Disable HScript Scripts',
			'Completely skips HScript callbacks. Built-in game logic remains active.', 'disableHScriptScripts', BOOL));
		addOption(new Option('Disable Lua/HScript Calls',
			'Skips all Lua and HScript callbacks. Script-driven mod features will not run.', 'disableLuaHScriptCalls', BOOL));
		addOption(new Option('Disable Stage Script Calls',
			'Skips callbacks for scripts loaded from stage script paths. Other script callbacks remain enabled.', 'disableLuaHScriptStageCalls', BOOL));
		addOption(new Option('Disable Event Script Calls',
			'Skips callbacks for custom-event scripts and chart-event callback names. Built-in event handling continues.', 'disableLuaHScriptEventCalls', BOOL));
		addOption(new Option('Disable onUpdate Callbacks',
			'Skips onUpdate and onUpdatePost callbacks in scripts.', 'disableScriptUpdateEvents', BOOL));
		addOption(new Option('Disable Beat/Step Callbacks',
			'Skips countdown tick, step, beat and section callbacks in scripts. Engine timing and character dances continue.', 'disableBeatStepCallbacks', BOOL));
		addOption(new Option('Disable Note Hit Callbacks',
			'Skips goodNoteHit and opponentNoteHit script callbacks. Note judgement and score still work.', 'disableNoteHitEvents', BOOL));
		addOption(new Option('Disable Note Miss Callbacks',
			'Skips noteMiss and noteMissPress script callbacks. Miss judgement and health loss still work.', 'disableNoteMissEvents', BOOL));
		addOption(new Option('Disable Note Spawn Callbacks',
			'Skips onSpawnNote callbacks. Notes still spawn and remain judgeable.', 'disableNoteSpawnEvents', BOOL));
		addOption(new Option('Disable Chart Event Callbacks',
			'Skips eventEarlyTrigger, onEventPushed and onEvent script callbacks. Built-in chart events continue.', 'disableChartEventCallbacks', BOOL));
		addOption(new Option('Disable Input Callbacks',
			'Skips key press/release and ghost-tap callbacks. Keyboard input and note judgement continue.', 'disableInputCallbacks', BOOL));
		addOption(new Option('Disable Lifecycle Callbacks',
			'Skips script callbacks for countdown/song start, pause/resume, game over and song end.', 'disableLifecycleCallbacks', BOOL));
		addOption(new Option('Disable Camera Callbacks',
			'Skips onMoveCamera callbacks. Built-in camera movement continues.', 'disableCameraCallbacks', BOOL));
		addOption(new Option('Disable Dialogue Callbacks',
			'Skips dialogue next/skip callbacks in scripts. Dialogue itself remains available.', 'disableDialogueCallbacks', BOOL));
		addOption(new Option('Disable Score Callbacks',
			'Skips score and rating callbacks in scripts. Built-in score and accuracy calculations continue.', 'disableScoreCallbacks', BOOL));
		addOption(new Option('Disable Custom Substate Callbacks',
			'Skips callbacks when custom substates are created, updated or destroyed. Custom substates still run.', 'disableCustomSubstateCallbacks', BOOL));
		addOption(new Option('Disable Per-Frame Script Variable Sync',
			'Stops synchronizing high-frequency gameplay variables to scripts every frame. Scripts that read these values may behave differently.', 'disableScriptVariableSync', BOOL));

		super();
	}
}
