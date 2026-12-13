package states.editors;

import backend.ShaderLoader;
import backend.VisualsRuntime;
import backend.ui.PsychUIBox;
import backend.ui.PsychUIButton;
import backend.ui.PsychUICheckBox;
import backend.ui.PsychUIDropDownMenu;
import backend.ui.PsychUISlider;
import backend.ui.PsychUINumericStepper;

import flixel.FlxCamera;
import flixel.math.FlxPoint;

import openfl.display.BitmapData;
import openfl.events.Event;
import openfl.events.IOErrorEvent;
import openfl.filters.BitmapFilter;
import openfl.filters.ShaderFilter;
import openfl.net.FileFilter;
import openfl.net.FileReference;

import shaders.ErrorHandledShader.ErrorHandledRuntimeShader;
import states.PlayState;
import substates.PauseSubState;

/**
 * ADR Engine Visuals Editor.
 *
 * This editor can be opened as a nested substate from PauseSubState, keeping
 * PlayState alive so camera and HUD changes can be previewed immediately.
 * It can also run from the Master Editor menu with a generated shader test card.
 */
class VisualsEditorSubState extends MusicBeatSubstate
{
    static final SHADERS:Array<{id:String, label:String}> = [
        {id: 'mirrorgrid', label: 'Mirror Tile Grid'},
        {id: 'chromatic', label: 'Chromatic RGB'},
        {id: 'rain', label: 'Raindrops Lens'},
        {id: 'shake', label: 'Shake / Zoom Bump'},
        {id: 'glitch', label: 'Glitch Slice Tear'},
        {id: 'pixel', label: 'Pixelate / 8-Bit'},
        {id: 'kaleid', label: 'Kaleidoscope'},
        {id: 'swirl', label: 'Swirl / Vortex'},
        {id: 'warp', label: 'Fisheye Lens'},
        {id: 'radblur', label: 'Radial Zoom Blur'},
        {id: 'halftone', label: 'Halftone Dots'},
        {id: 'neon', label: 'Neon Edge Glow'},
        {id: 'vhs', label: 'VHS Tape Noise'},
        {id: 'crt', label: 'CRT Scanlines'},
        {id: 'hue', label: 'Hue Rainbow Shift'},
        {id: 'grey', label: 'Greyscale / Noir'},
        {id: 'invert', label: 'Invert / Flash'},
        {id: 'universe_within', label: 'The Universe Within'}
    ];

    var playState:PlayState;
    var standalone:Bool = false;
    var keepChanges:Bool = false;
    var originalMouseVisible:Bool = false;
    var editorCamera:FlxCamera;
    var pauseSubState:PauseSubState;

    var shade:FlxSprite;
    var previewCard:FlxSprite;
    var previewLabel:FlxText;
    var statusText:FlxText;
    var titleText:FlxText;

    var shaderBox:PsychUIBox;
    var propertyBox:PsychUIBox;
    var shaderDrop:PsychUIDropDownMenu;
    var targetDrop:PsychUIDropDownMenu;
    var enabledCheck:PsychUICheckBox;
    var hudVisibleCheck:PsychUICheckBox;
    var intensitySlider:PsychUISlider;
    var gameZoomSlider:PsychUISlider;
    var hudZoomSlider:PsychUISlider;
    var cameraXSlider:PsychUISlider;
    var cameraYSlider:PsychUISlider;
    var cameraAngleSlider:PsychUISlider;
    var clipDurationStepper:PsychUINumericStepper;
    var clipListText:FlxText;
    var clipShaderDrop:PsychUIDropDownMenu;
    var clipTargetDrop:PsychUIDropDownMenu;
    var clipIntensitySlider:PsychUISlider;
    var clipStartStepper:PsychUINumericStepper;
    var clipDurationEditStepper:PsychUINumericStepper;
    var clipEnabledCheck:PsychUICheckBox;
    var clipInspectorHint:FlxText;
    var clipInspectorUpdating:Bool = false;
    var effectQuickButtons:Array<PsychUIButton> = [];

    var saveButton:PsychUIButton;
    var loadButton:PsychUIButton;
    var applyButton:PsychUIButton;
    var cancelButton:PsychUIButton;

    var selectedShader:String = 'chromatic';
    var selectedTarget:String = 'Game Camera';
    var shaderEnabled:Bool = true;
    var shaderIntensity:Float = 0.65;
    var currentShader:ErrorHandledRuntimeShader;
    var shaderCache:Map<String, ErrorHandledRuntimeShader> = new Map();

    var originalGameFilters:Array<BitmapFilter> = [];
    var originalHudFilters:Array<BitmapFilter> = [];
    var originalGameZoom:Float = 1;
    var originalHudZoom:Float = 1;
    var originalGameAngle:Float = 0;
    var originalFollowX:Float = 0;
    var originalFollowY:Float = 0;
    var originalHudVisible:Bool = true;
    var originalGameScroll:FlxPoint;
    var originalHudScroll:FlxPoint;

    var gameZoom:Float = 1;
    var hudZoom:Float = 1;
    var cameraOffsetX:Float = 0;
    var cameraOffsetY:Float = 0;
    var cameraAngle:Float = 0;
    var hudVisible:Bool = true;

    var clips:Array<Dynamic> = [];
    var previewElapsed:Float = 0;
    var lastAppliedFingerprint:String = '';
    var saveRef:FileReference;
    var loadRef:FileReference;

    // Song transport and timeline editing.
    var pauseMenuMusic:FlxSound;
    var transportPlaying:Bool = false;
    var songDurationSeconds:Float = 0;
    var originalPaused:Bool = true;
    var originalPersistentUpdate:Bool = false;
    var originalCpuControlled:Bool = false;
    var originalPracticeMode:Bool = false;
    var originalBotplayVisible:Bool = false;
    var originalBotplayAlpha:Float = 1;
    var selectedTrack:String = 'FX 1';
    var selectedClipIndex:Int = -1;
    var draggingClipIndex:Int = -1;
    var resizingClip:Bool = false;
    var dragStartX:Float = 0;
    var dragStartTime:Float = 0;
    var dragStartDuration:Float = 0;
    var timelineTrackDrop:PsychUIDropDownMenu;
    var transportPlayButton:PsychUIButton;
    var transportStopButton:PsychUIButton;
    var seekSlider:PsychUISlider;
    var songTimeText:FlxText;
    // PsychUITab.menu accepts individual FlxSprites, not nested FlxTypedGroups.
    // Keep references so timeline graphics can be replaced without clearing UI controls.
    var timelineVisuals:Array<FlxSprite> = [];
    var timelinePanelY:Float = 0;
    var timelineTrackStart:Float = 0;
    var timelineTrackWidth:Float = 0;
    var timelineLaneY:Array<Float> = [];
    var timelineAddButton:PsychUIButton;
    var timelineDeleteButton:PsychUIButton;
    var timelineClearButton:PsychUIButton;
    var timelinePanelBg:FlxSprite;
    var timelineHitArea:FlxSprite;
    var timelinePlayhead:FlxSprite;
    var timelineClipSprites:Array<FlxSprite> = [];
    var runtimeInstalled:Bool = false;

    public function new(?playState:PlayState, standalone:Bool = false, ?pauseMenuMusic:FlxSound, ?pauseSubState:PauseSubState)
    {
        super();
        this.playState = playState;
        this.standalone = standalone;
        this.pauseMenuMusic = pauseMenuMusic;
        this.pauseSubState = pauseSubState;
    }

    override function create():Void
    {
        super.create();
        originalMouseVisible = FlxG.mouse.visible;
        FlxG.mouse.visible = true;

        // A dedicated transparent UI camera prevents PlayState / pause-menu cameras
        // from intercepting editor input or drawing over the editor controls.
        editorCamera = new FlxCamera();
        editorCamera.bgColor.alpha = 0;
        FlxG.cameras.add(editorCamera, false);
        cameras = [editorCamera];
        persistentUpdate = true;
        persistentDraw = true;

        shade = new FlxSprite().makeGraphic(1, 1, FlxColor.BLACK);
        shade.scale.set(FlxG.width, FlxG.height);
        shade.updateHitbox();
        shade.alpha = standalone ? 0.94 : 0.12;
        shade.scrollFactor.set();
        add(shade);

        if (playState != null)
        {
            captureOriginalPlayState();
            originalPaused = playState.paused;
            originalPersistentUpdate = playState.persistentUpdate;
            originalCpuControlled = playState.cpuControlled;
            originalPracticeMode = playState.practiceMode;
            originalBotplayVisible = playState.botplayTxt != null ? playState.botplayTxt.visible : false;
            originalBotplayAlpha = playState.botplayTxt != null ? playState.botplayTxt.alpha : 1;
            if (pauseMenuMusic != null) pauseMenuMusic.pause();
            songDurationSeconds = getSongDurationSeconds();
        }
        else
        {
            createTestPreview();
            songDurationSeconds = 180;
        }

        titleText = new FlxText(16, 8, FlxG.width - 32, 'ADR ENGINE  /  VISUALS EDITOR', 22);
        titleText.setFormat(Paths.font('vcr.ttf'), 22, FlxColor.WHITE, LEFT, FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
        titleText.scrollFactor.set();
        add(titleText);

        previewLabel = new FlxText(FlxG.width * 0.32, 37, FlxG.width * 0.36, playState != null ? 'LIVE PLAYSTATE PREVIEW' : 'OFFLINE SHADER PREVIEW', 12);
        previewLabel.setFormat(Paths.font('vcr.ttf'), 12, FlxColor.CYAN, CENTER, FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
        previewLabel.scrollFactor.set();
        add(previewLabel);

        statusText = new FlxText(16, FlxG.height - 17, Std.int(FlxG.width * 0.55), 'Ready. Select an effect or adjust camera properties.', 10);
        statusText.setFormat(Paths.font('vcr.ttf'), 10, FlxColor.WHITE, LEFT, FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
        statusText.scrollFactor.set();
        add(statusText);

        buildShaderPanel();
        buildPropertyPanel();
        buildTimelinePanel();
        buildFooterButtons();
        refreshClipList();
        updateClipInspector();
        selectShader(selectedShader);

        // Make every editor widget use the transparent overlay camera.
        for (member in members)
            if (member != null) member.cameras = [editorCamera];

        // Entering from the pause menu behaves like opening a video project:
        // start the current song at its paused position and let the user pause/scrub.
        if (playState != null) playSongPreview();
    }

    function captureOriginalPlayState():Void
    {
        if (playState == null) return;
        originalGameZoom = playState.camGame != null ? playState.camGame.zoom : 1;
        originalHudZoom = playState.camHUD != null ? playState.camHUD.zoom : 1;
        originalGameAngle = playState.camGame != null ? playState.camGame.angle : 0;
        originalHudVisible = playState.camHUD != null ? playState.camHUD.visible : true;
        if (playState.camFollow != null)
        {
            originalFollowX = playState.camFollow.x;
            originalFollowY = playState.camFollow.y;
        }
        if (playState.camGame != null)
        {
            originalGameFilters = readFilters(playState.camGame);
            originalGameScroll = FlxPoint.get(playState.camGame.scroll.x, playState.camGame.scroll.y);
        }
        if (playState.camHUD != null)
        {
            originalHudFilters = readFilters(playState.camHUD);
            originalHudScroll = FlxPoint.get(playState.camHUD.scroll.x, playState.camHUD.scroll.y);
        }

        gameZoom = originalGameZoom;
        hudZoom = originalHudZoom;
        cameraAngle = originalGameAngle;
        hudVisible = originalHudVisible;
    }

    function readFilters(camera:FlxCamera):Array<BitmapFilter>
    {
        if (camera == null) return [];
        var value:Dynamic = Reflect.getProperty(camera, 'filters');
        if (value == null) return [];
        var filters:Array<BitmapFilter> = cast value;
        return filters != null ? filters.copy() : [];
    }

    function createTestPreview():Void
    {
        var bitmap = new BitmapData(512, 288, false, 0xFF171B2B);
        for (y in 0...288)
        {
            for (x in 0...512)
            {
                var nx:Float = x / 512;
                var ny:Float = y / 288;
                var wave:Float = Math.sin(nx * 13 + ny * 5) * 0.5 + 0.5;
                var dx:Float = nx - 0.5;
                var dy:Float = ny - 0.5;
                var ring:Float = Math.max(0, 1 - Math.abs(Math.sqrt(dx * dx + dy * dy) - 0.24) * 13);
                var r:Int = Std.int(25 + nx * 120 + ring * 85);
                var g:Int = Std.int(30 + wave * 90 + ring * 70);
                var b:Int = Std.int(65 + ny * 130 + ring * 90);
                if (x % 32 < 2 || y % 32 < 2)
                {
                    r += 20; g += 20; b += 20;
                }
                r = Std.int(Math.min(255, r));
                g = Std.int(Math.min(255, g));
                b = Std.int(Math.min(255, b));
                bitmap.setPixel(x, y, (r << 16) | (g << 8) | b);
            }
        }

        previewCard = new FlxSprite(FlxG.width * 0.5 - 256, FlxG.height * 0.5 - 144);
        previewCard.loadGraphic(bitmap);
        previewCard.scrollFactor.set();
        add(previewCard);
    }

    function buildShaderPanel():Void
    {
        // The shader browser stays in the left inspector. Timeline is a permanent
        // bottom workspace, not a hidden second tab.
        var boxHeight:Int = Std.int(Math.max(290, FlxG.height - 330));
        shaderBox = new PsychUIBox(10, 70, 292, boxHeight, ['Shaders', 'FX Library']);
        shaderBox.canMove = false;
        shaderBox.canMinimize = false;
        add(shaderBox);

        var shaderTab = shaderBox.getTab('Shaders').menu;
        shaderTab.add(new FlxText(15, 10, 240, 'Fragment Shader:', 12));
        var labels:Array<String> = [];
        for (entry in SHADERS) labels.push(entry.label);
        shaderDrop = new PsychUIDropDownMenu(15, 30, labels, function(index:Int, label:String)
        {
            if (index >= 0 && index < SHADERS.length)
                selectShader(SHADERS[index].id);
        }, 250);
        shaderTab.add(shaderDrop);
        shaderDrop.selectedLabel = labelForShader(selectedShader);

        shaderTab.add(new FlxText(15, 62, 240, 'Apply To:', 12));
        targetDrop = new PsychUIDropDownMenu(15, 80, ['Game Camera', 'HUD Camera', 'Both Cameras'], function(index:Int, label:String)
        {
            selectedTarget = label;
            applyShaderPreview(true);
        }, 250);
        shaderTab.add(targetDrop);
        targetDrop.selectedLabel = selectedTarget;

        enabledCheck = new PsychUICheckBox(15, 112, 'Enable Preview', 1);
        enabledCheck.checked = shaderEnabled;
        enabledCheck.onClick = function()
        {
            shaderEnabled = enabledCheck.checked;
            applyShaderPreview(true);
        };
        shaderTab.add(enabledCheck);

        intensitySlider = new PsychUISlider(15, 158, function(value:Float)
        {
            shaderIntensity = value;
            updateShaderUniforms();
            applyShaderPreview(true);
        }, shaderIntensity, 0, 1, 245);
        intensitySlider.label = 'Effect Intensity';
        shaderTab.add(intensitySlider);

        var addClipButton = new PsychUIButton(15, 212, 'Add FX Clip', function() addEffectClip(), 112, 24);
        shaderTab.add(addClipButton);
        var previewButton = new PsychUIButton(137, 212, 'Preview Now', function() applyShaderPreview(true), 112, 24);
        shaderTab.add(previewButton);

        var note = new FlxText(15, 247, 250, 'Choose an effect, then add it to the\ntimeline below. Clips are song-synced.', 10);
        note.setFormat(null, 10, FlxColor.fromRGB(211, 211, 211), LEFT);
        shaderTab.add(note);

        // A video-editor style FX browser: clicking an effect creates a real
        // timeline clip at the current song playhead on the selected FX track.
        var libraryTab = shaderBox.getTab('FX Library').menu;
        var libraryTitle = new FlxText(15, 8, 250, 'CLICK AN EFFECT TO ADD IT TO THE TIMELINE', 9);
        libraryTitle.setFormat(null, 9, FlxColor.CYAN, LEFT);
        libraryTab.add(libraryTitle);
        effectQuickButtons = [];
        for (i in 0...SHADERS.length)
        {
            var entry = SHADERS[i];
            var shaderId:String = entry.id;
            var buttonLabel:String = shortShaderLabel(shaderId);
            var col:Int = i % 2;
            var row:Int = Std.int(i / 2);
            var button = new PsychUIButton(15 + col * 126, 30 + row * 25, buttonLabel, function()
            {
                addShaderClip(shaderId);
            }, 120, 21);
            libraryTab.add(button);
            effectQuickButtons.push(button);
        }
    }

    function addShaderClip(shaderId:String):Void
    {
        selectShader(shaderId);
        addEffectClip();
    }

    function shortShaderLabel(id:String):String
    {
        return switch (id)
        {
            case 'mirrorgrid': 'Mirror Grid';
            case 'chromatic': 'Chromatic RGB';
            case 'rain': 'Rain Drops';
            case 'shake': 'Shake / Zoom';
            case 'glitch': 'Glitch';
            case 'pixel': 'Pixelate';
            case 'kaleid': 'Kaleidoscope';
            case 'swirl': 'Swirl';
            case 'warp': 'Fisheye Warp';
            case 'radblur': 'Radial Blur';
            case 'halftone': 'Halftone';
            case 'neon': 'Neon Glow';
            case 'vhs': 'VHS';
            case 'crt': 'CRT';
            case 'hue': 'Hue Shift';
            case 'grey': 'Greyscale';
            case 'invert': 'Invert';
            case 'universe_within': 'Universe Within';
            default: labelForShader(id);
        }
    }

    function buildPropertyPanel():Void
    {
        propertyBox = new PsychUIBox(FlxG.width - 310, 70, 300, Std.int(Math.max(290, FlxG.height - 330)), ['Camera', 'HUD', 'Clip FX']);
        propertyBox.canMove = false;
        propertyBox.canMinimize = false;
        add(propertyBox);

        var cameraTab = propertyBox.getTab('Camera').menu;
        gameZoomSlider = new PsychUISlider(15, 12, function(value:Float)
        {
            gameZoom = value;
            applyCameraPreview();
        }, gameZoom, 0.1, 2.5, 250);
        gameZoomSlider.label = 'Game Camera Zoom';
        cameraTab.add(gameZoomSlider);

        cameraXSlider = new PsychUISlider(15, 66, function(value:Float)
        {
            cameraOffsetX = value;
            applyCameraPreview();
        }, 0, -500, 500, 250);
        cameraXSlider.label = 'Camera X Offset';
        cameraTab.add(cameraXSlider);

        cameraYSlider = new PsychUISlider(15, 120, function(value:Float)
        {
            cameraOffsetY = value;
            applyCameraPreview();
        }, 0, -500, 500, 250);
        cameraYSlider.label = 'Camera Y Offset';
        cameraTab.add(cameraYSlider);

        cameraAngleSlider = new PsychUISlider(15, 174, function(value:Float)
        {
            cameraAngle = value;
            applyCameraPreview();
        }, cameraAngle, -180, 180, 250);
        cameraAngleSlider.label = 'Camera Angle';
        cameraTab.add(cameraAngleSlider);

        var hudTab = propertyBox.getTab('HUD').menu;
        hudZoomSlider = new PsychUISlider(15, 12, function(value:Float)
        {
            hudZoom = value;
            applyCameraPreview();
        }, hudZoom, 0.1, 2.5, 250);
        hudZoomSlider.label = 'HUD Camera Zoom';
        hudTab.add(hudZoomSlider);

        hudVisibleCheck = new PsychUICheckBox(15, 73, 'Show HUD Camera', 1);
        hudVisibleCheck.checked = hudVisible;
        hudVisibleCheck.onClick = function()
        {
            hudVisible = hudVisibleCheck.checked;
            applyCameraPreview();
        };
        hudTab.add(hudVisibleCheck);

        var resetButton = new PsychUIButton(15, 110, 'Reset Camera / HUD', function()
        {
            resetCameraControls();
        }, 160, 24);
        hudTab.add(resetButton);

        // Selected timeline clip controls. These edit the actual FX clip data,
        // not just the temporary shader preview selection.
        var clipTab = propertyBox.getTab('Clip FX').menu;
        clipInspectorHint = new FlxText(15, 8, 255, 'Select an FX clip on the timeline to edit it.', 9);
        clipInspectorHint.setFormat(null, 9, FlxColor.fromRGB(210, 215, 225), LEFT);
        clipTab.add(clipInspectorHint);

        var clipEffectLabel = new FlxText(15, 34, 250, 'Effect', 9);
        clipTab.add(clipEffectLabel);
        var shaderLabels:Array<String> = [];
        for (entry in SHADERS) shaderLabels.push(entry.label);
        clipShaderDrop = new PsychUIDropDownMenu(15, 49, shaderLabels, function(index:Int, label:String)
        {
            if (clipInspectorUpdating || !hasSelectedClip() || index < 0 || index >= SHADERS.length) return;
            Reflect.setField(clips[selectedClipIndex], 'shader', SHADERS[index].id);
            syncSelectedClip();
        }, 250);
        clipTab.add(clipShaderDrop);

        var clipTargetLabel = new FlxText(15, 78, 250, 'Target Camera', 9);
        clipTab.add(clipTargetLabel);
        clipTargetDrop = new PsychUIDropDownMenu(15, 93, ['Game Camera', 'HUD Camera', 'Both Cameras'], function(index:Int, label:String)
        {
            if (clipInspectorUpdating || !hasSelectedClip()) return;
            Reflect.setField(clips[selectedClipIndex], 'target', label);
            syncSelectedClip();
        }, 250);
        clipTab.add(clipTargetDrop);

        clipIntensitySlider = new PsychUISlider(15, 132, function(value:Float)
        {
            if (clipInspectorUpdating || !hasSelectedClip()) return;
            Reflect.setField(clips[selectedClipIndex], 'intensity', value);
            syncSelectedClip();
        }, 0.65, 0, 1, 245);
        clipIntensitySlider.label = 'Clip Intensity';
        clipTab.add(clipIntensitySlider);

        var clipStartLabel = new FlxText(15, 184, 112, 'Start (seconds)', 9);
        clipTab.add(clipStartLabel);
        clipStartStepper = new PsychUINumericStepper(15, 200, 0.1, 0, 0, Math.max(1, songDurationSeconds), 2, 92);
        clipStartStepper.onValueChange = function()
        {
            if (clipInspectorUpdating || !hasSelectedClip()) return;
            Reflect.setField(clips[selectedClipIndex], 'start', clipStartStepper.value);
            syncSelectedClip();
        };
        clipTab.add(clipStartStepper);

        var clipDurationLabel = new FlxText(140, 184, 112, 'Length (seconds)', 9);
        clipTab.add(clipDurationLabel);
        clipDurationEditStepper = new PsychUINumericStepper(140, 200, 0.1, 4, 0.1, 600, 2, 92);
        clipDurationEditStepper.onValueChange = function()
        {
            if (clipInspectorUpdating || !hasSelectedClip()) return;
            Reflect.setField(clips[selectedClipIndex], 'duration', Math.max(0.1, clipDurationEditStepper.value));
            syncSelectedClip();
        };
        clipTab.add(clipDurationEditStepper);

        clipEnabledCheck = new PsychUICheckBox(15, 238, 'Enable this timeline clip', 190);
        clipEnabledCheck.checked = true;
        clipEnabledCheck.onClick = function()
        {
            if (clipInspectorUpdating || !hasSelectedClip()) return;
            Reflect.setField(clips[selectedClipIndex], 'enabled', clipEnabledCheck.checked);
            syncSelectedClip();
        };
        clipTab.add(clipEnabledCheck);
    }

    function buildTimelinePanel():Void
    {
        timelinePanelY = FlxG.height - 238;
        var panelHeight:Int = 184;
        timelinePanelBg = new FlxSprite(10, timelinePanelY).makeGraphic(1, 1, 0xEE11141B);
        timelinePanelBg.setGraphicSize(FlxG.width - 20, panelHeight);
        timelinePanelBg.updateHitbox();
        timelinePanelBg.scrollFactor.set();
        add(timelinePanelBg);

        var title = new FlxText(20, timelinePanelY + 7, 90, 'TIMELINE', 11);
        title.setFormat(Paths.font('vcr.ttf'), 11, FlxColor.WHITE, LEFT);
        add(title);

        songTimeText = new FlxText(112, timelinePanelY + 7, 230, '00:00.000 / 00:00.000', 10);
        songTimeText.setFormat(Paths.font('vcr.ttf'), 10, FlxColor.CYAN, LEFT);
        add(songTimeText);
        if (playState == null) songTimeText.text = 'OFFLINE PREVIEW';

        transportPlayButton = new PsychUIButton(20, timelinePanelY + 27, 'Play', function()
        {
            if (transportPlaying) pauseSongPreview(); else playSongPreview();
        }, 72, 25);
        add(transportPlayButton);
        transportStopButton = new PsychUIButton(98, timelinePanelY + 27, 'Stop', function() stopSongPreviewAtStart(), 65, 25);
        add(transportStopButton);

        seekSlider = new PsychUISlider(174, timelinePanelY + 26, function(value:Float) seekSongPreview(value), 0, 0, Math.max(1, songDurationSeconds), 220);
        seekSlider.label = 'Song Position';
        seekSlider.decimals = 1;
        add(seekSlider);

        var trackLabel = new FlxText(405, timelinePanelY + 31, 40, 'Track', 9);
        add(trackLabel);
        timelineTrackDrop = new PsychUIDropDownMenu(445, timelinePanelY + 27, ['FX 1', 'FX 2'], function(index:Int, label:String)
        {
            selectedTrack = label;
        }, 90);
        timelineTrackDrop.selectedLabel = selectedTrack;
        add(timelineTrackDrop);

        var durationLabel = new FlxText(545, timelinePanelY + 31, 54, 'Length', 9);
        add(durationLabel);
        clipDurationStepper = new PsychUINumericStepper(595, timelinePanelY + 27, 0.5, 4, 0.5, 120, 1, 76);
        add(clipDurationStepper);

        timelineAddButton = new PsychUIButton(682, timelinePanelY + 27, '+ Add FX', function() addEffectClip(), 82, 25);
        add(timelineAddButton);
        timelineDeleteButton = new PsychUIButton(770, timelinePanelY + 27, 'Delete Clip', function()
        {
            if (selectedClipIndex >= 0 && selectedClipIndex < clips.length)
            {
                clips.splice(selectedClipIndex, 1);
                selectedClipIndex = -1;
                refreshClipList();
                updateClipInspector();
                syncRuntimeTimeline();
                setStatus('Selected timeline clip deleted.');
            }
        }, 92, 25);
        add(timelineDeleteButton);
        timelineClearButton = new PsychUIButton(868, timelinePanelY + 27, 'Clear FX', function()
        {
            clips = [];
            selectedClipIndex = -1;
            refreshClipList();
            updateClipInspector();
            syncRuntimeTimeline();
            setStatus('Timeline cleared.');
        }, 78, 25);
        add(timelineClearButton);

        timelineTrackStart = 84;
        timelineTrackWidth = Math.max(200, FlxG.width - 112);
        timelineLaneY = [timelinePanelY + 92, timelinePanelY + 116, timelinePanelY + 140];
        clipListText = new FlxText(20, timelinePanelY + 164, FlxG.width - 40, 'SONG TRACK  |  FX 1  |  FX 2', 8);
        clipListText.setFormat(null, 8, FlxColor.fromRGB(190, 195, 210), LEFT);
        add(clipListText);
        refreshTimelineVisuals();
    }

    function buildFooterButtons():Void
    {
        var y:Float = FlxG.height - 48;
        saveButton = new PsychUIButton(FlxG.width - 420, y, 'Save .AVP', saveProject, 94, 28);
        loadButton = new PsychUIButton(FlxG.width - 320, y, 'Load .AVP', loadProject, 94, 28);
        applyButton = new PsychUIButton(FlxG.width - 220, y, playState != null ? 'Apply & Return' : 'Back to Editors', function()
        {
            if (playState != null)
            {
                pauseSongPreview();
                applyCameraPreview();
                var runtimeClips:Array<Dynamic> = clips.copy();
                if (runtimeClips.length == 0 && shaderEnabled)
                    runtimeClips.push({shader: selectedShader, target: selectedTarget, start: 0, duration: 2147483, intensity: shaderIntensity, track: 'FX 1'});
                VisualsRuntime.install(playState, runtimeClips, originalGameFilters, originalHudFilters);
                runtimeInstalled = true;
                keepChanges = true;
                restorePlayStatePreviewFlags();
                close();
            }
            else
            {
                MusicBeatState.switchState(new MasterEditorMenu());
            }
        }, 112, 28);
        cancelButton = new PsychUIButton(FlxG.width - 102, y, 'Cancel', function() finishWithoutChanges(), 92, 28);
        add(saveButton);
        add(loadButton);
        add(applyButton);
        add(cancelButton);
    }

    function labelForShader(id:String):String
    {
        for (entry in SHADERS) if (entry.id == id) return entry.label;
        return SHADERS[0].label;
    }

    function selectShader(id:String):Void
    {
        selectedShader = id;
        if (shaderDrop != null) shaderDrop.selectedLabel = labelForShader(id);
        currentShader = getShader(id);
        if (currentShader == null)
        {
            setStatus('Could not load shader: $id.frag. Check the shader file and GLSL support.', true);
            return;
        }
        applyShaderPreview(true);
    }

    function getShader(id:String):ErrorHandledRuntimeShader
    {
        if (!ClientPrefs.data.shaders)
        {
            setStatus('Runtime shaders are disabled in Options. Enable Shaders to preview effects.', true);
            return null;
        }
        if (shaderCache.exists(id)) return shaderCache.get(id);
        var data = ShaderLoader.load('visuals/' + id);
        if (data == null || data.length < 1 || data[0] == null || data[0].length == 0)
            return null;

        var shader = new ErrorHandledRuntimeShader('visuals/$id', data[0], data.length > 1 ? data[1] : null);
        shaderCache.set(id, shader);
        return shader;
    }

    function updateShaderUniforms():Void
    {
        if (currentShader == null) return;
        var time:Float = playState != null ? Conductor.songPosition / 1000 : previewElapsed;
        currentShader.setFloat('uTime', time);
        currentShader.setFloat('uIntensity', shaderIntensity);
        currentShader.setFloat('uBass', 0);
    }

    function applyShaderPreview(force:Bool = false):Void
    {
        if (currentShader == null) return;
        if (!shaderEnabled)
        {
            restoreOriginalFilters();
            if (previewCard != null) previewCard.shader = null;
            lastAppliedFingerprint = 'disabled';
            return;
        }

        updateShaderUniforms();
        var fingerprint:String = selectedShader + '|' + selectedTarget + '|' + Std.string(shaderIntensity);
        if (!force && fingerprint == lastAppliedFingerprint) return;

        if (playState != null)
        {
            restoreOriginalFilters();
            var filter = new ShaderFilter(currentShader);
            switch (selectedTarget)
            {
                case 'HUD Camera':
                    if (playState.camHUD != null) playState.camHUD.setFilters(originalHudFilters.concat([filter]));
                case 'Both Cameras':
                    if (playState.camGame != null) playState.camGame.setFilters(originalGameFilters.concat([filter]));
                    if (playState.camHUD != null) playState.camHUD.setFilters(originalHudFilters.concat([filter]));
                default:
                    if (playState.camGame != null) playState.camGame.setFilters(originalGameFilters.concat([filter]));
            }
        }
        else if (previewCard != null)
        {
            previewCard.shader = currentShader;
        }
        lastAppliedFingerprint = fingerprint;
        setStatus('Previewing ${labelForShader(selectedShader)} on $selectedTarget.');
    }

    function applyCameraPreview():Void
    {
        if (playState == null) return;
        if (playState.camGame != null)
        {
            playState.camGame.zoom = gameZoom;
            playState.camGame.angle = cameraAngle;
        }
        if (playState.camHUD != null)
        {
            playState.camHUD.zoom = hudZoom;
            playState.camHUD.visible = hudVisible;
        }
        if (playState.camFollow != null)
            playState.camFollow.setPosition(originalFollowX + cameraOffsetX, originalFollowY + cameraOffsetY);
    }

    function resetCameraControls():Void
    {
        gameZoom = originalGameZoom;
        hudZoom = originalHudZoom;
        cameraOffsetX = 0;
        cameraOffsetY = 0;
        cameraAngle = originalGameAngle;
        hudVisible = originalHudVisible;

        gameZoomSlider.value = gameZoom;
        hudZoomSlider.value = hudZoom;
        cameraXSlider.value = 0;
        cameraYSlider.value = 0;
        cameraAngleSlider.value = cameraAngle;
        hudVisibleCheck.checked = hudVisible;
        applyCameraPreview();
        setStatus('Camera and HUD values reset to their original values.');
    }

    function restoreOriginalFilters():Void
    {
        if (playState == null) return;
        if (playState.camGame != null) playState.camGame.setFilters(originalGameFilters.copy());
        if (playState.camHUD != null) playState.camHUD.setFilters(originalHudFilters.copy());
    }

    function restoreOriginalPlayState():Void
    {
        if (playState == null) return;
        restoreOriginalFilters();
        if (playState.camGame != null)
        {
            playState.camGame.zoom = originalGameZoom;
            playState.camGame.angle = originalGameAngle;
            if (originalGameScroll != null) playState.camGame.scroll.set(originalGameScroll.x, originalGameScroll.y);
        }
        if (playState.camHUD != null)
        {
            playState.camHUD.zoom = originalHudZoom;
            playState.camHUD.visible = originalHudVisible;
            if (originalHudScroll != null) playState.camHUD.scroll.set(originalHudScroll.x, originalHudScroll.y);
        }
        if (playState.camFollow != null)
            playState.camFollow.setPosition(originalFollowX, originalFollowY);
    }

    function addEffectClip():Void
    {
        var start:Float = playState != null ? Math.max(0, Conductor.songPosition / 1000) : previewElapsed;
        var duration:Float = clipDurationStepper != null ? clipDurationStepper.value : 4;
        clips.push({
            shader: selectedShader,
            target: selectedTarget,
            start: start,
            duration: Math.max(0.1, duration),
            intensity: shaderIntensity,
            track: selectedTrack,
            enabled: true
        });
        selectedClipIndex = clips.length - 1;
        refreshClipList();
        updateClipInspector();
        syncRuntimeTimeline();
        setStatus('Added ${labelForShader(selectedShader)} to $selectedTrack at ${formatTime(start)} for ${duration} seconds.');
    }

    function hasSelectedClip():Bool
    {
        return selectedClipIndex >= 0 && selectedClipIndex < clips.length && clips[selectedClipIndex] != null;
    }

    function updateClipInspector():Void
    {
        if (clipInspectorHint == null) return;
        clipInspectorUpdating = true;
        if (!hasSelectedClip())
        {
            clipInspectorHint.text = 'Select an FX clip on the timeline to edit it.';
            clipShaderDrop.selectedLabel = labelForShader(selectedShader);
            clipTargetDrop.selectedLabel = selectedTarget;
            clipIntensitySlider.value = shaderIntensity;
            clipStartStepper.value = 0;
            clipDurationEditStepper.value = clipDurationStepper != null ? clipDurationStepper.value : 4;
            clipEnabledCheck.checked = false;
        }
        else
        {
            var clip:Dynamic = clips[selectedClipIndex];
            var shaderName:String = Std.string(Reflect.field(clip, 'shader'));
            var targetName:String = Std.string(Reflect.field(clip, 'target'));
            var enabled:Dynamic = Reflect.field(clip, 'enabled');
            clipInspectorHint.text = 'Editing clip ${selectedClipIndex + 1}: ${labelForShader(shaderName)}';
            clipShaderDrop.selectedLabel = labelForShader(shaderName);
            clipTargetDrop.selectedLabel = targetName == 'null' ? 'Game Camera' : targetName;
            clipIntensitySlider.value = numberOr(Reflect.field(clip, 'intensity'), 1);
            clipStartStepper.value = numberOr(Reflect.field(clip, 'start'), 0);
            clipDurationEditStepper.value = numberOr(Reflect.field(clip, 'duration'), 4);
            clipEnabledCheck.checked = enabled == null ? true : enabled == true;
        }
        clipInspectorUpdating = false;
    }

    function syncSelectedClip():Void
    {
        if (!hasSelectedClip()) return;
        var clip:Dynamic = clips[selectedClipIndex];
        selectedShader = Std.string(Reflect.field(clip, 'shader'));
        selectedTarget = Std.string(Reflect.field(clip, 'target'));
        shaderIntensity = numberOr(Reflect.field(clip, 'intensity'), shaderIntensity);
        if (shaderDrop != null) shaderDrop.selectedLabel = labelForShader(selectedShader);
        if (targetDrop != null) targetDrop.selectedLabel = selectedTarget;
        if (intensitySlider != null) intensitySlider.value = shaderIntensity;
        refreshClipList();
        updateClipInspector();
        syncRuntimeTimeline();
        setStatus('Updated ${labelForShader(selectedShader)} timeline clip.');
    }

    function refreshClipList():Void
    {
        if (clipListText != null)
        {
            if (clips.length == 0)
                clipListText.text = 'Drag clips to move them; drag the right edge to resize.';
            else
            {
                var lines:Array<String> = [];
                var first:Int = clips.length > 7 ? clips.length - 7 : 0;
                for (i in first...clips.length)
                {
                    var clip:Dynamic = clips[i];
                    var lane:String = Reflect.field(clip, 'track') == 'FX 2' ? 'FX2' : 'FX1';
                    var prefix:String = i == selectedClipIndex ? '> ' : '  ';
                    lines.push('$prefix${i + 1}. [$lane] ${labelForShader(Std.string(Reflect.field(clip, 'shader')))}  ${formatTime(numberOr(Reflect.field(clip, 'start'), 0))}');
                }
                clipListText.text = lines.join('\n');
            }
        }
        refreshTimelineVisuals();
    }

    function addTimelineVisual(sprite:FlxSprite):Void
    {
        timelineVisuals.push(sprite);
        sprite.cameras = [editorCamera];
        add(sprite);
    }

    function refreshTimelineVisuals():Void
    {
        if (timelineVisuals == null || timelineLaneY == null || timelineLaneY.length < 3) return;
        for (sprite in timelineVisuals)
        {
            remove(sprite, true);
            sprite.destroy();
        }
        timelineVisuals = [];
        timelineClipSprites = [];

        var duration:Float = Math.max(1, songDurationSeconds);
        var ruler = new FlxSprite(timelineTrackStart, timelinePanelY + 78).makeGraphic(1, 1, 0xFF586174);
        ruler.setGraphicSize(Std.int(timelineTrackWidth), 1);
        ruler.updateHitbox();
        addTimelineVisual(ruler);

        // Ruler ticks make the timeline's song-time scale visible.
        for (tick in 0...5)
        {
            var ratio:Float = tick / 4;
            var tickX:Float = timelineTrackStart + timelineTrackWidth * ratio;
            var tickLine = new FlxSprite(tickX, timelinePanelY + 77).makeGraphic(1, 1, 0xFF586174);
            tickLine.setGraphicSize(1, 78);
            tickLine.updateHitbox();
            addTimelineVisual(tickLine);
            var tickText = new FlxText(tickX + 2, timelinePanelY + 65, 48, formatTime(duration * ratio), 7);
            tickText.setFormat(null, 7, FlxColor.fromRGB(190, 195, 210), LEFT);
            addTimelineVisual(tickText);
        }

        var songBg = new FlxSprite(timelineTrackStart, timelineLaneY[0]).makeGraphic(1, 1, 0xFF1D3541);
        songBg.setGraphicSize(Std.int(timelineTrackWidth), 17);
        songBg.updateHitbox();
        addTimelineVisual(songBg);
        var songFill = new FlxSprite(timelineTrackStart, timelineLaneY[0]).makeGraphic(1, 1, 0xFF287C99);
        songFill.setGraphicSize(Std.int(timelineTrackWidth), 17);
        songFill.updateHitbox();
        addTimelineVisual(songFill);
        var songDisplay:String = playState != null && PlayState.SONG != null ? PlayState.SONG.song : 'Audio / Song Preview';
        var songNameText = new FlxText(timelineTrackStart + 6, timelineLaneY[0] + 3, timelineTrackWidth - 12, songDisplay, 8);
        songNameText.setFormat(null, 8, FlxColor.WHITE, LEFT);
        addTimelineVisual(songNameText);

        var laneNames:Array<String> = ['SONG', 'FX 1', 'FX 2'];
        var laneColors:Array<FlxColor> = [0xFF287C99, 0xFF6F4DB0, 0xFF8C5CB7];
        for (row in 0...3)
        {
            var label = new FlxText(20, timelineLaneY[row] + 3, 56, laneNames[row], 8);
            label.setFormat(null, 8, laneColors[row], LEFT);
            addTimelineVisual(label);
            if (row > 0)
            {
                var laneBg = new FlxSprite(timelineTrackStart, timelineLaneY[row]).makeGraphic(1, 1, 0xFF252936);
                laneBg.setGraphicSize(Std.int(timelineTrackWidth), 17);
                laneBg.updateHitbox();
                addTimelineVisual(laneBg);
            }
        }

        // Transparent hit area covers the three lanes; clicks scrub the song.
        timelineHitArea = new FlxSprite(timelineTrackStart, timelineLaneY[0]).makeGraphic(1, 1, 0x01000000);
        timelineHitArea.setGraphicSize(Std.int(timelineTrackWidth), Std.int(timelineLaneY[2] + 17 - timelineLaneY[0]));
        timelineHitArea.updateHitbox();
        addTimelineVisual(timelineHitArea);

        for (i in 0...clips.length)
        {
            var clip:Dynamic = clips[i];
            var clipStart:Float = Math.max(0, numberOr(Reflect.field(clip, 'start'), 0));
            var clipDuration:Float = Math.max(0.1, numberOr(Reflect.field(clip, 'duration'), 1));
            var ratio:Float = Math.min(1, clipStart / duration);
            // Keep short FX clips wide enough to select and identify, similar to
            // the minimum clip width used by video editors. Exact timing remains
            // available in the Clip FX inspector.
            var clipWidth:Float = Math.max(44, Math.min(timelineTrackWidth - ratio * timelineTrackWidth, clipDuration / duration * timelineTrackWidth));
            var clipX:Float = timelineTrackStart + ratio * timelineTrackWidth;
            var lane:String = Reflect.field(clip, 'track') == 'FX 2' ? 'FX 2' : 'FX 1';
            var laneRow:Int = lane == 'FX 2' ? 2 : 1;
            var clipY:Float = timelineLaneY[laneRow] + 1;
            var enabled:Dynamic = Reflect.field(clip, 'enabled');
            var tint:FlxColor = enabled == false ? FlxColor.fromRGB(83, 88, 99) :
                (i == selectedClipIndex ? FlxColor.CYAN : (lane == 'FX 2' ? FlxColor.fromRGB(177, 82, 155) : FlxColor.fromRGB(142, 99, 217)));
            var bar = new FlxSprite(clipX, clipY).makeGraphic(1, 1, tint);
            bar.setGraphicSize(Std.int(clipWidth), 15);
            bar.updateHitbox();
            addTimelineVisual(bar);
            timelineClipSprites.push(bar);

            if (clipWidth > 28)
            {
                var clipName:String = shortShaderLabel(Std.string(Reflect.field(clip, 'shader')));
                var clipText = new FlxText(clipX + 3, clipY + 2, clipWidth - 6, clipName, 7);
                clipText.setFormat(null, 7, FlxColor.WHITE, LEFT);
                addTimelineVisual(clipText);
            }
        }

        timelinePlayhead = new FlxSprite(timelineTrackStart, timelinePanelY + 76).makeGraphic(1, 1, FlxColor.WHITE);
        timelinePlayhead.setGraphicSize(2, Std.int(timelineLaneY[2] + 18 - (timelinePanelY + 76)));
        timelinePlayhead.updateHitbox();
        addTimelineVisual(timelinePlayhead);
        updateTimelineDisplay();
    }

    function updateTimelineDisplay():Void
    {
        var current:Float = playState != null ? Math.max(0, Conductor.songPosition / 1000) : previewElapsed;
        var duration:Float = Math.max(1, songDurationSeconds);
        if (songTimeText != null)
            songTimeText.text = '${formatTimePrecise(current)} / ${formatTimePrecise(duration)}';
        if (seekSlider != null)
            seekSlider.value = Math.min(duration, current);
        if (timelinePlayhead != null)
            timelinePlayhead.x = timelineTrackStart + Math.min(1, current / duration) * timelineTrackWidth;
        if (clipListText != null)
            clipListText.text = 'SONG: ${PlayState.SONG != null ? PlayState.SONG.song : "Preview"}     FX CLIPS: ${clips.length}     DRAG CLIPS TO MOVE  /  DRAG RIGHT EDGE TO RESIZE';
    }

    function formatTimePrecise(seconds:Float):String
    {
        var safe:Float = Math.max(0, seconds);
        var minutes:Int = Std.int(safe / 60);
        var secs:Float = safe - minutes * 60;
        var whole:Int = Std.int(secs);
        var millis:Int = Std.int((secs - whole) * 1000);
        return StringTools.lpad(Std.string(minutes), '0', 2) + ':' + StringTools.lpad(Std.string(whole), '0', 2) + '.' + StringTools.lpad(Std.string(millis), '0', 3);
    }

    function getSongDurationSeconds():Float
    {
        if (FlxG.sound.music != null && FlxG.sound.music.length > 0)
            return FlxG.sound.music.length / 1000;
        return 180;
    }

    function setGameplayManagersActive(active:Bool):Void
    {
        FlxTimer.globalManager.forEach(function(timer:FlxTimer)
        {
            if (!timer.finished) timer.active = active;
        });
        FlxTween.globalManager.forEach(function(tween:FlxTween)
        {
            if (!tween.finished) tween.active = active;
        });
    }

    function playSongPreview():Void
    {
        if (playState == null || FlxG.sound.music == null)
        {
            setStatus('Song playback is available when Visuals Editor is opened from PlayState.', true);
            return;
        }
        if (transportPlaying) return;

        // Run the gameplay state beneath the editor. Both layers must opt into
        // persistent update: PauseSubState updates PlayState, and this child keeps
        // the hidden pause layer alive while owning the input focus.
        if (pauseSubState != null)
        {
            pauseSubState.persistentUpdate = true;
            pauseSubState.persistentDraw = true;
        }
        persistentUpdate = true;
        persistentDraw = true;
        playState.cpuControlled = true;
        playState.practiceMode = true;
        if (playState.botplayTxt != null) playState.botplayTxt.visible = false;
        playState.paused = false;
        playState.persistentUpdate = true;
        setGameplayManagersActive(true);

        playState.setSongTime(Math.max(0, Conductor.songPosition));
        transportPlaying = true;
        if (transportPlayButton != null) transportPlayButton.label = 'Pause Preview';
        syncRuntimeTimeline();
        setStatus('Playing song preview. Drag FX clips to position them on the song timeline.');
    }

    function pauseSongPreview():Void
    {
        transportPlaying = false;
        if (FlxG.sound.music != null) FlxG.sound.music.pause();
        if (playState != null)
        {
            if (playState.vocals != null) playState.vocals.pause();
            if (playState.opponentVocals != null) playState.opponentVocals.pause();
            playState.paused = true;
            playState.persistentUpdate = originalPersistentUpdate;
        }
        if (pauseSubState != null)
            pauseSubState.persistentUpdate = false;
        setGameplayManagersActive(false);
        if (transportPlayButton != null) transportPlayButton.label = 'Play Preview';
        updateTimelineDisplay();
    }

    function stopSongPreviewAtStart():Void
    {
        pauseSongPreview();
        if (playState != null && FlxG.sound.music != null)
        {
            Conductor.songPosition = 0;
            playState.setSongTime(0);
            FlxG.sound.music.pause();
            if (playState.vocals != null) playState.vocals.pause();
            if (playState.opponentVocals != null) playState.opponentVocals.pause();
            Conductor.songPosition = 0;
        }
        updateTimelineDisplay();
        setStatus('Song preview stopped at 00:00.000.');
    }

    function seekSongPreview(seconds:Float):Void
    {
        if (playState == null || FlxG.sound.music == null) return;
        var wasPlaying:Bool = transportPlaying;
        var target:Float = Math.max(0, Math.min(songDurationSeconds, seconds));
        Conductor.songPosition = target * 1000;
        playState.setSongTime(target * 1000);
        if (!wasPlaying)
        {
            FlxG.sound.music.pause();
            if (playState.vocals != null) playState.vocals.pause();
            if (playState.opponentVocals != null) playState.opponentVocals.pause();
        }
        updateTimelineDisplay();
        if (runtimeInstalled) VisualsRuntime.update(playState, target);
    }

    function syncRuntimeTimeline():Void
    {
        if (playState == null) return;
        VisualsRuntime.install(playState, clips, originalGameFilters, originalHudFilters);
        runtimeInstalled = true;
        VisualsRuntime.update(playState, Math.max(0, Conductor.songPosition / 1000));
    }

    function restorePlayStatePreviewFlags():Void
    {
        if (playState == null) return;
        playState.paused = originalPaused;
        playState.persistentUpdate = originalPersistentUpdate;
        playState.cpuControlled = originalCpuControlled;
        playState.practiceMode = originalPracticeMode;
        if (playState.botplayTxt != null)
        {
            playState.botplayTxt.visible = originalBotplayVisible;
            playState.botplayTxt.alpha = originalBotplayAlpha;
        }
        if (pauseMenuMusic != null && !pauseMenuMusic.playing)
            pauseMenuMusic.play();
        if (pauseSubState != null)
            pauseSubState.leaveVisualsEditor();
        PauseSubState.isVisualsEditorOpen = false;
    }

    function updateTimelineMouse():Void
    {
        if (timelineVisuals == null || timelineHitArea == null || playState == null) return;
        var mouseX:Float = FlxG.mouse.getPositionInCameraView(editorCamera).x;
        var duration:Float = Math.max(1, songDurationSeconds);
        var trackStart:Float = timelineTrackStart;
        var trackWidth:Float = timelineTrackWidth;

        if (FlxG.mouse.justPressed)
        {
            for (i in 0...timelineClipSprites.length)
            {
                var bar:FlxSprite = timelineClipSprites[i];
                if (FlxG.mouse.overlaps(bar, editorCamera))
                {
                    selectedClipIndex = i;
                    draggingClipIndex = i;
                    dragStartX = mouseX;
                    dragStartTime = numberOr(Reflect.field(clips[i], 'start'), 0);
                    dragStartDuration = numberOr(Reflect.field(clips[i], 'duration'), 1);
                    resizingClip = mouseX >= bar.x + bar.width - 7;
                    updateClipInspector();
                    refreshClipList();
                    break;
                }
            }
            if (draggingClipIndex < 0 && timelineHitArea != null && FlxG.mouse.overlaps(timelineHitArea, cameras[0]))
            {
                var target:Float = Math.max(0, Math.min(duration, (mouseX - trackStart) / trackWidth * duration));
                seekSongPreview(target);
            }
        }

        if (draggingClipIndex >= 0 && FlxG.mouse.pressed && draggingClipIndex < clips.length)
        {
            var delta:Float = (mouseX - dragStartX) / trackWidth * duration;
            var clip:Dynamic = clips[draggingClipIndex];
            if (resizingClip)
                Reflect.setField(clip, 'duration', Math.max(0.1, dragStartDuration + delta));
            else
            {
                var clipDur:Float = numberOr(Reflect.field(clip, 'duration'), 1);
                Reflect.setField(clip, 'start', Math.max(0, Math.min(duration - clipDur, dragStartTime + delta)));
            }
            refreshTimelineVisuals();
        }
        if (FlxG.mouse.justReleased && draggingClipIndex >= 0)
        {
            draggingClipIndex = -1;
            syncRuntimeTimeline();
            refreshClipList();
            updateClipInspector();
        }
    }

    function formatTime(seconds:Float):String
    {
        var total:Int = Std.int(Math.max(0, seconds));
        return StringTools.lpad(Std.string(Std.int(total / 60)), '0', 2) + ':' + StringTools.lpad(Std.string(total % 60), '0', 2);
    }

    function saveProject():Void
    {
        var song:String = playState != null && PlayState.SONG != null ? PlayState.SONG.song : 'Untitled';
        var data:Dynamic = {
            format: 'ADRVisualsProject',
            version: 1,
            song: song,
            camera: {
                gameZoom: gameZoom,
                hudZoom: hudZoom,
                offsetX: cameraOffsetX,
                offsetY: cameraOffsetY,
                angle: cameraAngle,
                hudVisible: hudVisible
            },
            shaderPreview: {
                shader: selectedShader,
                target: selectedTarget,
                enabled: shaderEnabled,
                intensity: shaderIntensity
            },
            clips: clips
        };
        var json:String = haxe.Json.stringify(data, null, '\t');
        saveRef = new FileReference();
        saveRef.addEventListener(Event.COMPLETE, onSaveComplete);
        saveRef.addEventListener(Event.CANCEL, onSaveCancel);
        saveRef.addEventListener(IOErrorEvent.IO_ERROR, onSaveError);
        var safeName:String = Paths.formatToSongPath(song);
        if (safeName == null || safeName.length == 0) safeName = 'untitled';
        saveRef.save(json, safeName + '-visuals.avp');
        setStatus('Preparing ${safeName}-visuals.avp...');
    }

    function onSaveComplete(_):Void
    {
        cleanupSaveRef();
        setStatus('Visuals project saved.');
    }

    function onSaveCancel(_):Void
    {
        cleanupSaveRef();
        setStatus('Save cancelled.');
    }

    function onSaveError(_):Void
    {
        cleanupSaveRef();
        setStatus('Could not save the Visuals project.', true);
    }

    function cleanupSaveRef():Void
    {
        if (saveRef == null) return;
        saveRef.removeEventListener(Event.COMPLETE, onSaveComplete);
        saveRef.removeEventListener(Event.CANCEL, onSaveCancel);
        saveRef.removeEventListener(IOErrorEvent.IO_ERROR, onSaveError);
        saveRef = null;
    }

    function loadProject():Void
    {
        loadRef = new FileReference();
        loadRef.addEventListener(Event.SELECT, onLoadSelect);
        loadRef.addEventListener(Event.CANCEL, onLoadCancel);
        loadRef.addEventListener(IOErrorEvent.IO_ERROR, onLoadError);
        loadRef.browse([new FileFilter('ADR Visuals Project', '*.avp;*.json')]);
    }

    function onLoadSelect(_):Void
    {
        if (loadRef == null) return;
        loadRef.removeEventListener(Event.SELECT, onLoadSelect);
        loadRef.addEventListener(Event.COMPLETE, onLoadComplete);
        loadRef.load();
    }

    function onLoadCancel(_):Void
    {
        cleanupLoadRef();
        setStatus('Load cancelled.');
    }

    function onLoadComplete(_):Void
    {
        try
        {
            var parsed:Dynamic = haxe.Json.parse(loadRef.data.toString());
            if (parsed == null || Reflect.field(parsed, 'format') != 'ADRVisualsProject')
                throw 'This is not an ADR Visuals Project.';

            var camera:Dynamic = Reflect.field(parsed, 'camera');
            if (camera != null)
            {
                gameZoom = numberOr(Reflect.field(camera, 'gameZoom'), gameZoom);
                hudZoom = numberOr(Reflect.field(camera, 'hudZoom'), hudZoom);
                cameraOffsetX = numberOr(Reflect.field(camera, 'offsetX'), 0);
                cameraOffsetY = numberOr(Reflect.field(camera, 'offsetY'), 0);
                cameraAngle = numberOr(Reflect.field(camera, 'angle'), originalGameAngle);
                var vis:Dynamic = Reflect.field(camera, 'hudVisible');
                if (vis != null) hudVisible = vis == true;
            }

            var preview:Dynamic = Reflect.field(parsed, 'shaderPreview');
            if (preview != null)
            {
                var shaderName:String = Std.string(Reflect.field(preview, 'shader'));
                if (shaderName != 'null') selectedShader = shaderName;
                var target:String = Std.string(Reflect.field(preview, 'target'));
                if (target != 'null') selectedTarget = target;
                var enabled:Dynamic = Reflect.field(preview, 'enabled');
                if (enabled != null) shaderEnabled = enabled == true;
                shaderIntensity = numberOr(Reflect.field(preview, 'intensity'), shaderIntensity);
            }

            var loadedClips:Dynamic = Reflect.field(parsed, 'clips');
            clips = loadedClips != null ? cast loadedClips : [];
            for (clip in clips)
                if (Reflect.field(clip, 'enabled') == null) Reflect.setField(clip, 'enabled', true);
            selectedClipIndex = -1;

            syncControlValues();
            selectShader(selectedShader);
            applyCameraPreview();
            refreshClipList();
            updateClipInspector();
            syncRuntimeTimeline();
            setStatus('Loaded Visuals project for ${Reflect.field(parsed, 'song')}.');
        }
        catch (e:Dynamic)
        {
            setStatus('Could not load project: ' + Std.string(e), true);
        }
        cleanupLoadRef();
    }

    function onLoadError(_):Void
    {
        cleanupLoadRef();
        setStatus('Could not read the selected Visuals project.', true);
    }

    function cleanupLoadRef():Void
    {
        if (loadRef == null) return;
        loadRef.removeEventListener(Event.SELECT, onLoadSelect);
        loadRef.removeEventListener(Event.CANCEL, onLoadCancel);
        loadRef.removeEventListener(Event.COMPLETE, onLoadComplete);
        loadRef.removeEventListener(IOErrorEvent.IO_ERROR, onLoadError);
        loadRef = null;
    }

    function numberOr(value:Dynamic, fallback:Float):Float
    {
        if (value == null) return fallback;
        var parsed:Float = Std.parseFloat(Std.string(value));
        return Math.isNaN(parsed) ? fallback : parsed;
    }

    function syncControlValues():Void
    {
        gameZoomSlider.value = gameZoom;
        hudZoomSlider.value = hudZoom;
        cameraXSlider.value = cameraOffsetX;
        cameraYSlider.value = cameraOffsetY;
        cameraAngleSlider.value = cameraAngle;
        intensitySlider.value = shaderIntensity;
        hudVisibleCheck.checked = hudVisible;
        enabledCheck.checked = shaderEnabled;
        targetDrop.selectedLabel = selectedTarget;
        shaderDrop.selectedLabel = labelForShader(selectedShader);
    }

    function finishWithoutChanges():Void
    {
        if (playState != null)
        {
            pauseSongPreview();
            if (runtimeInstalled) VisualsRuntime.clear(playState);
            restoreOriginalPlayState();
            restorePlayStatePreviewFlags();
            close();
        }
        else
        {
            MusicBeatState.switchState(new MasterEditorMenu());
        }
    }

    function setStatus(message:String, isError:Bool = false):Void
    {
        if (statusText == null) return;
        statusText.text = message;
        statusText.color = isError ? FlxColor.RED : FlxColor.WHITE;
    }

    override function update(elapsed:Float):Void
    {
        if (controls.BACK)
        {
            finishWithoutChanges();
            return;
        }

        previewElapsed += elapsed;
        if (currentShader != null)
        {
            updateShaderUniforms();
            if (previewCard != null && previewCard.shader != currentShader && shaderEnabled)
                previewCard.shader = currentShader;
        }
        super.update(elapsed);
        updateTimelineMouse();
        updateTimelineDisplay();
        if (playState != null && runtimeInstalled)
            VisualsRuntime.update(playState, Math.max(0, Conductor.songPosition / 1000));

        // Stop just before the gameplay state reaches its normal end-song transition.
        if (transportPlaying && FlxG.sound.music != null && songDurationSeconds > 0 && Conductor.songPosition >= (songDurationSeconds * 1000) - 1000)
        {
            pauseSongPreview();
            setStatus('Song preview reached the end.');
        }
    }

    override function destroy():Void
    {
        if (playState != null)
        {
            pauseSongPreview();
            if (!keepChanges)
            {
                if (runtimeInstalled) VisualsRuntime.clear(playState);
                restoreOriginalPlayState();
            }
            restorePlayStatePreviewFlags();
        }
        cleanupSaveRef();
        cleanupLoadRef();
        FlxG.mouse.visible = originalMouseVisible;
        if (pauseSubState != null) pauseSubState.leaveVisualsEditor();
        if (editorCamera != null)
        {
            FlxG.cameras.remove(editorCamera);
            editorCamera = null;
        }
        if (originalGameScroll != null) originalGameScroll.put();
        if (originalHudScroll != null) originalHudScroll.put();
        shaderCache = null;
        super.destroy();
    }
}
