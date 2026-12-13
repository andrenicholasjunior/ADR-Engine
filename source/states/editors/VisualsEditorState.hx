package states.editors;

/** Standalone entry point for the ADR Visuals Editor. */
class VisualsEditorState extends MusicBeatState
{
    override function create():Void
    {
        super.create();
        FlxG.camera.bgColor = 0xFF101116;
        openSubState(new VisualsEditorSubState(null, true));
    }
}
