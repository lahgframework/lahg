/// CSS helpers: the CSS-in-JS registry and style-object serialization.
library;

export 'package:lahg_core/language.dart' show styleObjectToCss;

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
  ///
  /// [css] is code: what a visitor entered has no place in it. It could not
  /// leave the stylesheet, but restyle the page and load addresses.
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
  String styleTag() => isEmpty ? '' : styleElement(render());

  /// Drops all collected CSS (used between renders when caching is off).
  void clear() {
    _blocks.clear();
    _seen.clear();
    _classesByDeclarations.clear();
    _fileBlocks.clear();
  }
}

/// [css] in a `<style>` element, whose end nothing in it can be: a value in a
/// `css\`...\`` template may come from a visitor. The escape means the same
/// character to CSS.
String styleElement(String css) =>
    '<style>\n${css.replaceAll(_styleEnd, r'<\/')}\n</style>';

final RegExp _styleEnd = RegExp('</(?=style)', caseSensitive: false);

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
