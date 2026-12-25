/// CSS helpers: the CSS-in-JS registry and style-object serialization.
library;

/// Collects CSS that should be injected into the served HTML document.
///
/// Sources of CSS:
/// * `import './styles.css';` in a JSX module (file contents, verbatim)
/// * `css\`...\`` tagged templates inside JSX (CSS-in-JS)
class CssRegistry {
  /// [rewrite] is applied to every `css\`...\`` template, for the addresses
  /// in it; the generated class names do not depend on it.
  CssRegistry({this.rewrite});

  final String Function(String css)? rewrite;

  final List<String> _blocks = <String>[];
  final Set<String> _seen = <String>{};
  final Map<String, String> _classesByDeclarations = <String, String>{};
  final Map<String, String> _fileBlocks = <String, String>{};

  /// Registers a CSS chunk and returns the generated class name.
  ///
  /// * Declarations (`color: red;`) are wrapped into `.lahg-<hash> { ... }`
  ///   and the generated class name is returned, ready for `className`.
  ///   The name is a hash of the declarations, so identical declarations
  ///   always map to the same class — in every registry, in every render.
  ///   A per-registry counter could not do that: two isolated renders would
  ///   disagree about which class a rule belongs to.
  /// * Full rule sets (containing `{`) are registered verbatim as global CSS
  ///   and an empty string is returned.
  String register(String css) {
    final trimmed = css.trim();
    if (trimmed.isEmpty) return '';

    if (trimmed.contains('{')) {
      _add(_rewritten(trimmed));
      return '';
    }

    final existing = _classesByDeclarations[trimmed];
    if (existing != null) {
      return existing;
    }

    final className = 'lahg${contentHash(trimmed)}';
    _classesByDeclarations[trimmed] = className;
    _add('.$className {${_rewritten(trimmed)}}');
    return className;
  }

  String _rewritten(String css) => rewrite?.call(css) ?? css;

  /// Registers file content (an imported stylesheet) verbatim.
  ///
  /// Registering the same [path] again with different content replaces the
  /// previous version in place, so an edited stylesheet never leaves its old
  /// rules behind in a long-lived server process.
  void registerFile(String source, {String? path}) {
    final trimmed = source.trim();
    if (trimmed.isEmpty) return;
    final header = path == null ? '' : '/* $path */\n';
    final block = '$header$trimmed';

    if (path == null) {
      _add(block);
      return;
    }
    final previous = _fileBlocks[path];
    if (previous == block) return; // unchanged
    if (previous != null) {
      _blocks.remove(previous);
      _seen.remove(previous);
    }
    _fileBlocks[path] = block;
    _add(block);
  }

  void _add(String block) {
    if (_seen.add(block)) {
      _blocks.add(block);
    }
  }

  bool get isEmpty => _blocks.isEmpty;

  /// The combined stylesheet body.
  String render() => _blocks.join('\n');

  /// The stylesheet as an HTML `<style>` tag (empty string when no CSS).
  String styleTag() => isEmpty ? '' : '<style>\n${render()}\n</style>';

  /// Drops all collected CSS (used between renders when caching is off).
  void clear() {
    _blocks.clear();
    _seen.clear();
    _classesByDeclarations.clear();
    _fileBlocks.clear();
  }
}

/// Stable, content-derived suffix for a generated CSS class name.
///
/// FNV-1a over the declaration text, printed in base 36: the same input
/// always produces the same name, in any process and in any registry, so a
/// class emitted by an isolated render matches the rule another render
/// collected.
String contentHash(String text) {
  var hash = 0x811C9DC5;
  for (final unit in text.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(36);
}

const _unitlessProperties = <String>{
  'animationIterationCount',
  'aspectRatio',
  'borderImageOutset',
  'borderImageSlice',
  'borderImageWidth',
  'boxFlex',
  'boxFlexGroup',
  'boxOrdinalGroup',
  'columnCount',
  'columns',
  'flex',
  'flexGrow',
  'flexPositive',
  'flexShrink',
  'flexNegative',
  'flexOrder',
  'gridArea',
  'gridRow',
  'gridRowEnd',
  'gridRowSpan',
  'gridRowStart',
  'gridColumn',
  'gridColumnEnd',
  'gridColumnSpan',
  'gridColumnStart',
  'fontWeight',
  'lineClamp',
  'lineHeight',
  'opacity',
  'order',
  'orphans',
  'scale',
  'tabSize',
  'widows',
  'zIndex',
  'zoom',
  'fillOpacity',
  'floodOpacity',
  'stopOpacity',
  'strokeDasharray',
  'strokeDashoffset',
  'strokeMiterlimit',
  'strokeOpacity',
  'strokeWidth',
};

/// Converts an inline style object (JSX `style={{ ... }}`) into a CSS
/// declaration string: `{fontSize: 12, color: 'red'}` becomes
/// `font-size: 12px; color: red;`.
String styleObjectToCss(Map<Object?, Object?> style) {
  final buffer = StringBuffer();
  style.forEach((key, value) {
    if (value == null || value is bool) return;
    final name = _kebabCase('$key');
    var text = value.toString().trim();
    if (text.isEmpty) return;
    if (value is num && !_unitlessProperties.contains('$key')) {
      text = '${text}px';
    }
    buffer.write('$name: $text; ');
  });
  return buffer.toString().trimRight();
}

/// `fontSize` -> `font-size`, `backgroundColor` -> `background-color`,
/// `--custom-prop` stays as-is.
String _kebabCase(String name) {
  if (name.startsWith('--')) return name;
  final buffer = StringBuffer();
  for (final char in name.split('')) {
    final code = char.codeUnitAt(0);
    if (code >= 65 && code <= 90) {
      buffer.write('-');
      buffer.write(char.toLowerCase());
    } else {
      buffer.write(char);
    }
  }
  return buffer.toString();
}
