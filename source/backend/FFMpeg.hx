package backend;

#if desktop

import flixel.FlxG;
import haxe.io.Bytes;
import lime.graphics.Image;
import lime.math.Rectangle;
import lime.ui.Window;
import sys.FileSystem;
import sys.io.Process;
import sys.thread.Lock;
import sys.thread.Mutex;
import sys.thread.Thread;

import states.PlayState;

class FFMpeg
{
	public static var instance:FFMpeg;

	public var target:String = "render_video";
	public var fileName:String = "";
	public var fileExts:String = ".mp4";

	var window:Window;
	var buffer:Rectangle;
	var image:Image;
	var bytes:Bytes;
	var process:Process;
	var outputPath:String;
	public var framesWritten:Int = 0;

	// Frames are written to FFmpeg on a worker thread so a busy encoder or pipe
	// does not block the game loop and cause stutter during rendering.
	static inline var MAX_QUEUED_FRAMES:Int = 4;
	var writeThread:Thread;
	var writeMutex:Mutex;
	var writeSignal:Lock;
	var writeFinished:Lock;
	var writeQueue:Array<Bytes> = [];
	var writingDone:Bool = false;
	var writeError:Dynamic = null;

	// Pre-decoded song loudness, sampled from the audio files before rendering.
	// Used to drive the visualizer in sync with the simulated song position.
	static inline var ENVELOPE_RATE:Int = 8000;
	public var envelopeStep:Float = 0.01;
	public var envelopeLeft:Array<Float> = [];
	public var envelopeRight:Array<Float> = [];
	// Length of the rendered song audio in seconds (0 when no audio was found).
	public var audioDuration:Float = 0;

	public function new() {}

	public function init():Void
	{
		if (FileSystem.exists(target))
		{
			if (!FileSystem.isDirectory(target))
			{
				FileSystem.deleteFile(target);
				FileSystem.createDirectory(target);
			}
		}
		else
		{
			FileSystem.createDirectory(target);
		}

		window = FlxG.stage.application.window;
		buffer = new Rectangle(0, 0, window.width, window.height);
	}

	public function setup(testMode:Bool = false, ?audioFiles:Array<String>, audioStart:Float = 0):Void
	{
		var executable:String = #if windows "ffmpeg.exe" #else "ffmpeg" #end;

		if (!FFmpegUtil.exists())
			throw '"' + executable + '" was not found on PATH. Install FFmpeg and try again.';

		var safeSong:String = Paths.formatToSongPath(PlayState.SONG.song);
		if (safeSong == null || safeSong.length < 1)
			safeSong = "song";

		outputPath = target + '/' + safeSong;
		if (!testMode && FileSystem.exists(outputPath + fileExts))
		{
			var millis = Std.int(haxe.Timer.stamp() * 1000.0) % 1000;
			outputPath += "-" + DateTools.format(Date.now(), "%Y-%m-%d_%H-%M-%S-") + millis;
		}

		var fps:Int = Std.int(Math.max(24, Math.min(240, ClientPrefs.data.videoRenderFPS)));

		var bitrateMbps:Float = ClientPrefs.data.videoRenderBitrate;
		if (Math.isNaN(bitrateMbps)) bitrateMbps = 12.0;
		bitrateMbps = Math.max(0.01, Math.min(100.0, bitrateMbps));
		var bitrate:String = Std.string(Math.round(bitrateMbps * 100.0) / 100.0) + 'M';
		var bufferSize:String = Std.string(Math.round(bitrateMbps * 200.0) / 100.0) + 'M';

		var validFiles:Array<String> = [];
		if(audioFiles != null)
			for(path in audioFiles)
				if(path != null && path.length > 0 && FileSystem.exists(path))
					validFiles.push(path);

		if(audioStart < 0) audioStart = 0;

		// Decode a low-rate loudness envelope so the visualizer can react to the song
		// while the game's own audio is muted for the render.
		loadEnvelope(validFiles, audioStart);

		var args:Array<String> = [
			'-y',
			'-loglevel', 'error',
			'-nostats',
			'-f', 'rawvideo',
			'-pix_fmt', 'rgba',
			'-s', window.width + 'x' + window.height,
			'-framerate', Std.string(fps),
			'-i', '-'
		];

		if(validFiles.length > 0)
		{
			for(path in validFiles)
			{
				if(audioStart > 0)
				{
					args.push('-ss');
					args.push(Std.string(audioStart));
				}
				args.push('-i');
				args.push(path);
			}

			if(validFiles.length == 1)
			{
				args.push('-map');
				args.push('0:v:0');
				args.push('-map');
				args.push('1:a:0');
				args.push('-af');
				args.push('apad');
			}
			else
			{
				var filterInputs:String = '';
				for(i in 0...validFiles.length)
					filterInputs += '[' + (i + 1) + ':a:0]';
				args.push('-filter_complex');
				args.push(filterInputs + 'amix=inputs=' + validFiles.length + ':normalize=0:dropout_transition=0,apad[aout]');
				args.push('-map');
				args.push('0:v:0');
				args.push('-map');
				args.push('[aout]');
			}
			args.push('-c:a');
			args.push('aac');
			args.push('-b:a');
			args.push('192k');
			args.push('-shortest');
		}
		else
		{
			args.push('-an');
		}

		args = args.concat([
			'-threads', '4',
			'-c:v', 'libx264',
			'-preset', 'veryfast',
			'-b:v', bitrate,
			'-maxrate', bitrate,
			'-bufsize', bufferSize,
			'-pix_fmt', 'yuv420p',
			'-movflags', '+faststart',
			outputPath + fileExts
		]);

		framesWritten = 0;
		process = new Process(executable, args);
		writeQueue = [];
		writingDone = false;
		writeError = null;
		writeMutex = new Mutex();
		writeSignal = new Lock();
		writeFinished = new Lock();
		writeThread = Thread.create(writerLoop);
		FlxG.autoPause = false;
	}

	private function writerLoop():Void
	{
		while(true)
		{
			var frame:Bytes = null;
			var done:Bool = false;
			writeMutex.acquire();
			if(writeQueue.length > 0)
				frame = writeQueue.shift();
			else if(writingDone)
				done = true;
			var failed:Bool = writeError != null;
			writeMutex.release();

			if(frame != null)
			{
				if(!failed && process != null && process.stdin != null)
				{
					try
					{
						process.stdin.write(frame);
					}
					catch(e:Dynamic)
					{
						writeMutex.acquire();
						if(writeError == null) writeError = e;
						writeMutex.release();
					}
				}
				continue;
			}
			if(done) break;
			writeSignal.wait();
		}
		writeFinished.release();
	}

	private function loadEnvelope(audioFiles:Array<String>, audioStart:Float):Void
	{
		envelopeLeft = [];
		envelopeRight = [];
		audioDuration = 0;
		if(audioFiles == null || audioFiles.length == 0) return;

		try
		{
			var executable:String = #if windows "ffmpeg.exe" #else "ffmpeg" #end;
			var args:Array<String> = ['-v', 'error', '-nostats'];
			for(path in audioFiles)
			{
				if(audioStart > 0)
				{
					args.push('-ss');
					args.push(Std.string(audioStart));
				}
				args.push('-i');
				args.push(path);
			}

			if(audioFiles.length == 1)
			{
				args.push('-map');
				args.push('0:a:0');
			}
			else
			{
				var filterInputs:String = '';
				for(i in 0...audioFiles.length)
					filterInputs += '[' + i + ':a:0]';
				args.push('-filter_complex');
				args.push(filterInputs + 'amix=inputs=' + audioFiles.length + ':normalize=0:dropout_transition=0[mix]');
				args.push('-map');
				args.push('[mix]');
			}
			args.push('-ac');
			args.push('2');
			args.push('-ar');
			args.push(Std.string(ENVELOPE_RATE));
			args.push('-f');
			args.push('s16le');
			args.push('-');

			var proc:Process = new Process(executable, args);
			var raw:Bytes = proc.stdout.readAll();
			proc.close();

			if(raw == null || raw.length < 4) return;

			var windowSamples:Int = Std.int(Math.max(1, Math.round(ENVELOPE_RATE * envelopeStep)));
			var totalFrames:Int = Std.int(raw.length / 4);
			var windowCount:Int = Std.int(Math.ceil(totalFrames / windowSamples));
			var left:Array<Float> = [];
			var right:Array<Float> = [];
			var pos:Int = 0;
			for(w in 0...windowCount)
			{
				var startFrame:Int = w * windowSamples;
				var endFrame:Int = Std.int(Math.min(totalFrames, startFrame + windowSamples));
				var peakL:Int = 0;
				var peakR:Int = 0;
				for(f in startFrame...endFrame)
				{
					var l:Int = raw.get(pos) | (raw.get(pos + 1) << 8);
					if(l >= 32768) l -= 65536;
					var r:Int = raw.get(pos + 2) | (raw.get(pos + 3) << 8);
					if(r >= 32768) r -= 65536;
					var al:Int = l < 0 ? -l : l;
					var ar:Int = r < 0 ? -r : r;
					if(al > peakL) peakL = al;
					if(ar > peakR) peakR = ar;
					pos += 4;
				}
				left.push(Math.min(1, peakL / 32768));
				right.push(Math.min(1, peakR / 32768));
			}
			envelopeLeft = left;
			envelopeRight = right;
			audioDuration = windowCount * envelopeStep;
		}
		catch(e:Dynamic)
		{
			envelopeLeft = [];
			envelopeRight = [];
			audioDuration = 0;
		}
	}

	public function sampleEnvelopeLeft(timeSeconds:Float):Float
	{
		return sampleEnvelope(envelopeLeft, timeSeconds);
	}

	public function sampleEnvelopeRight(timeSeconds:Float):Float
	{
		return sampleEnvelope(envelopeRight, timeSeconds);
	}

	private function sampleEnvelope(envelope:Array<Float>, timeSeconds:Float):Float
	{
		if(envelope == null || envelope.length == 0) return 0;
		var idx:Int = Std.int(timeSeconds / envelopeStep);
		if(idx < 0 || idx >= envelope.length) return 0;
		return envelope[idx];
	}

	public function pipeFrame():Void
	{
		// A missing capture must stop the render instead of silently dropping a frame,
		// which would make the resulting video shorter/faster than the simulated song.
		if (process == null || process.stdin == null || window == null)
			throw 'FFmpeg capture is not initialized.';

		image = window.readPixels();
		if (image == null)
			throw 'The game window did not return a frame.';

		bytes = image.getPixels(buffer);
		if (bytes == null || bytes.length <= 0)
			throw 'The captured frame was empty.';

		writeMutex.acquire();
		while(writeQueue.length >= MAX_QUEUED_FRAMES)
		{
			if(writeError != null)
			{
				var err:Dynamic = writeError;
				writeMutex.release();
				throw 'FFmpeg stopped accepting frames: ' + Std.string(err);
			}
			writeMutex.release();
			Sys.sleep(0.001);
			writeMutex.acquire();
		}
		if(writeError != null)
		{
			var err:Dynamic = writeError;
			writeMutex.release();
			throw 'FFmpeg stopped accepting frames: ' + Std.string(err);
		}
		writeQueue.push(bytes);
		writeMutex.release();
		writeSignal.release();
		framesWritten++;
	}

	public function destroy():Void
	{
		if (writeThread != null)
		{
			writeMutex.acquire();
			writingDone = true;
			writeMutex.release();
			writeSignal.release();
			writeFinished.wait();
			writeThread = null;
		}
		writeQueue = [];

		if (process != null)
		{
			try
			{
				if (process.stdin != null)
					process.stdin.close();
				// Closing stdin sends EOF; FFmpeg finalizes the MP4 before close returns.
				process.close();
			}
			catch (e:Dynamic) {}

			process = null;
		}

		FlxG.autoPause = ClientPrefs.data.autoPause;
	}
}
#end
