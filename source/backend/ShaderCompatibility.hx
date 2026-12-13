package backend;

/**
 * Small compatibility layer for external fragment shaders loaded by Flixel.
 *
 * OpenFL/Flixel runtime shaders on the supported desktop path commonly compile
 * against GLSL ES 1.00 / GLSL 1.20. A number of Shadertoy and newer GLSL files
 * use GLSL 3.x entry points which are not available in that profile. This
 * class lowers the safe, common sampler operations without pretending that
 * every GLSL 3.x feature can be translated automatically.
 */
class ShaderCompatibility
{
	/** Prepare a fragment shader before passing it to FlxRuntimeShader. */
	public static function prepareFragment(source:String):String
	{
		if (source == null || source.length == 0) return source;

		var result:String = stripVersionDirective(stripBom(source));

		// texelFetch is unavailable in GLSL ES 1.00 / GLSL 1.20. For the
		// standard Flixel bitmap sampler (or the common Shadertoy iChannel0
		// alias), emulate a level-zero texel read at the texel's centre.
		// This is a 2D bitmap compatibility path; it is not an audio FFT input.
		result = rewriteFunctionCalls(result, 'texelFetch', function(args:Array<String>):String
		{
			if (args.length != 3 || StringTools.trim(args[2]) != '0') return null;
			var sampler:String = StringTools.trim(args[0]);
			if (!isFlixelBitmapSampler(sampler)) return null;

			var coordinate:String = StringTools.trim(args[1]);
			if (coordinate.length == 0) return null;

			// GLSL 1.20 has texture2D(), but not texelFetch(). openfl_TextureSize
			// is provided by the Flixel shader header for the bound bitmap.
			return 'texture2D($sampler, (vec2($coordinate) + vec2(0.5)) / openfl_TextureSize)';
		});

		// textureSize() is also a GLSL 1.30+ function. The dimensions of the
		// Flixel bitmap are already exposed as openfl_TextureSize.
		result = rewriteFunctionCalls(result, 'textureSize', function(args:Array<String>):String
		{
			if (args.length != 2 || StringTools.trim(args[1]) != '0') return null;
			if (!isFlixelBitmapSampler(StringTools.trim(args[0]))) return null;
			return 'openfl_TextureSize';
		});

		// textureLod() has no direct GLSL 1.20 equivalent. For Flixel's primary
		// bitmap sampler we can keep the normalized UV coordinate and use the
		// implicit-LOD texture2D lookup. The requested LOD is necessarily ignored.
		result = rewriteFunctionCalls(result, 'textureLod', function(args:Array<String>):String
		{
			if (args.length != 3) return null;
			var sampler:String = StringTools.trim(args[0]);
			if (!isFlixelBitmapSampler(sampler)) return null;
			return 'texture2D($sampler, ${StringTools.trim(args[1])})';
		});

		return result;
	}

	/** Remove an embedded #version line; OpenFL chooses the actual profile. */
	public static function prepareVertex(source:String):String
	{
		if (source == null || source.length == 0) return source;
		return stripVersionDirective(stripBom(source));
	}

	static function stripBom(source:String):String
	{
		if (source.length > 0 && source.charCodeAt(0) == 0xFEFF)
			return source.substr(1);
		return source;
	}

	static function stripVersionDirective(source:String):String
	{
		var lines:Array<String> = source.split('\n');
		var output:Array<String> = [];
		for (line in lines)
		{
			var trimmed:String = StringTools.trim(line);
			if (StringTools.startsWith(trimmed, '#version'))
			{
				// The runtime compiler owns the shader language version. Keeping
				// a Shadertoy #version 300 es directive can conflict with it.
				output.push('');
			}
			else output.push(line);
		}
		return output.join('\n');
	}

	static function isFlixelBitmapSampler(name:String):Bool
	{
		return name == 'bitmap' || name == 'iChannel0';
	}

	/**
	 * Rewrites function calls while respecting nested parentheses and comments.
	 * Return null from the callback to leave a call unchanged.
	 */
	static function rewriteFunctionCalls(source:String, functionName:String, replace:Array<String>->String):String
	{
		var output = new StringBuf();
		var i:Int = 0;
		var copiedFrom:Int = 0;
		var lineComment:Bool = false;
		var blockComment:Bool = false;
		var stringQuote:Int = 0;
		var escaped:Bool = false;

		while (i < source.length)
		{
			var ch:Int = source.charCodeAt(i);
			var next:Int = i + 1 < source.length ? source.charCodeAt(i + 1) : -1;

			if (lineComment)
			{
				if (ch == 10) lineComment = false;
				i++;
				continue;
			}
			if (blockComment)
			{
				if (ch == 42 && next == 47) { blockComment = false; i += 2; }
				else i++;
				continue;
			}
			if (stringQuote != 0)
			{
				if (escaped) escaped = false;
				else if (ch == 92) escaped = true;
				else if (ch == stringQuote) stringQuote = 0;
				i++;
				continue;
			}

			if (ch == 47 && next == 47) { lineComment = true; i += 2; continue; }
			if (ch == 47 && next == 42) { blockComment = true; i += 2; continue; }
			if (ch == 34 || ch == 39) { stringQuote = ch; i++; continue; }

			if (matchesFunctionAt(source, i, functionName))
			{
				var openParen:Int = i + functionName.length;
				while (openParen < source.length && isWhitespace(source.charCodeAt(openParen))) openParen++;
				var parsed = parseArguments(source, openParen);
				if (parsed != null)
				{
					var replacement:String = replace(parsed.args);
					if (replacement != null)
					{
						output.add(source.substring(copiedFrom, i));
						output.add(replacement);
						copiedFrom = parsed.end;
						i = parsed.end;
						continue;
					}
				}
			}
			i++;
		}

		output.add(source.substr(copiedFrom));
		return output.toString();
	}

	static function matchesFunctionAt(source:String, index:Int, functionName:String):Bool
	{
		if (index > 0 && isIdentifierChar(source.charCodeAt(index - 1))) return false;
		if (index + functionName.length > source.length) return false;
		if (source.substr(index, functionName.length) != functionName) return false;
		var after:Int = index + functionName.length;
		if (after < source.length && isIdentifierChar(source.charCodeAt(after))) return false;
		while (after < source.length && isWhitespace(source.charCodeAt(after))) after++;
		return after < source.length && source.charCodeAt(after) == 40;
	}

	static function parseArguments(source:String, openParen:Int):Dynamic
	{
		if (openParen >= source.length || source.charCodeAt(openParen) != 40) return null;
		var args:Array<String> = [];
		var argStart:Int = openParen + 1;
		var parenDepth:Int = 0;
		var bracketDepth:Int = 0;
		var braceDepth:Int = 0;
		var lineComment:Bool = false;
		var blockComment:Bool = false;
		var quote:Int = 0;
		var escaped:Bool = false;
		var i:Int = openParen + 1;

		while (i < source.length)
		{
			var ch:Int = source.charCodeAt(i);
			var next:Int = i + 1 < source.length ? source.charCodeAt(i + 1) : -1;
			if (lineComment) { if (ch == 10) lineComment = false; i++; continue; }
			if (blockComment) { if (ch == 42 && next == 47) { blockComment = false; i += 2; } else i++; continue; }
			if (quote != 0)
			{
				if (escaped) escaped = false;
				else if (ch == 92) escaped = true;
				else if (ch == quote) quote = 0;
				i++;
				continue;
			}
			if (ch == 47 && next == 47) { lineComment = true; i += 2; continue; }
			if (ch == 47 && next == 42) { blockComment = true; i += 2; continue; }
			if (ch == 34 || ch == 39) { quote = ch; i++; continue; }

			switch (ch)
			{
				case 40: parenDepth++;
				case 41:
					if (parenDepth == 0)
					{
						args.push(StringTools.trim(source.substring(argStart, i)));
						return {args: args, end: i + 1};
					}
					parenDepth--;
				case 91: bracketDepth++;
				case 93: if (bracketDepth > 0) bracketDepth--;
				case 123: braceDepth++;
				case 125: if (braceDepth > 0) braceDepth--;
				case 44:
					if (parenDepth == 0 && bracketDepth == 0 && braceDepth == 0)
					{
						args.push(StringTools.trim(source.substring(argStart, i)));
						argStart = i + 1;
					}
				default:
			}
			i++;
		}
		return null;
	}

	static inline function isWhitespace(code:Int):Bool
		return code == 32 || code == 9 || code == 10 || code == 13;

	static inline function isIdentifierChar(code:Int):Bool
		return (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code == 95;
}
