/// Minimal HTML scanner: locates `module="*.jsx"` placeholders inside an HTML
/// skeleton and swaps their contents for rendered JSX, plus `<style>` injection.
library;

import '../css/css_rules.dart' show styleElement;

class _ModuleTarget {
  _ModuleTarget({
    required this.name,
    required this.openTagStart,
    required this.contentStart,
    required this.openTagText,
    this.selfClosing = false,
  });

  final String name;
  final int openTagStart;
  final int contentStart;
  int? closeStart;
  final String openTagText;
  final bool selfClosing;

  /// End offset of this target's range in the original document.
  int get end => selfClosing ? contentStart : (closeStart ?? contentStart);
}

/// An HTML skeleton that can host JSX modules.
///
/// Deprecated: write a `.lah` page that returns `<html>`. This will be removed
/// in 2.0.0.
class HtmlDocument {
  HtmlDocument(this.source);

  /// The raw HTML skeleton, e.g. the contents of `index.html`.
  final String source;

  /// The `module` paths of this document, as written, in document order.
  List<String> get modulePaths => [
    for (final target in _findModuleTargets(source))
      _modulePathFromTag(target.openTagText),
  ];

  static const _voidElements = <String>{
    'area',
    'base',
    'br',
    'col',
    'embed',
    'hr',
    'img',
    'input',
    'link',
    'meta',
    'param',
    'source',
    'track',
    'wbr',
  };

  static const _rawTextElements = {'script', 'style'};

  /// Renders the document.
  ///
  /// * Every element carrying `module="path.jsx"` (or `data-module`) has its
  ///   contents replaced with the HTML produced by [renderModule].
  /// * [css] is injected as a `<style>` tag right before `</head>` (or at the
  ///   top of the document when there is no `<head>`). It is a callback so
  ///   that CSS collected while rendering the modules is included.
  String render({
    required String Function(String modulePath) renderModule,
    String Function()? css,
  }) {
    var html = source;

    // Nested module placeholders are owned by their outermost element: only
    // non-overlapping ranges can be replaced safely.
    final all = _findModuleTargets(html);
    final targets = all.where((target) => !_isNested(target, all)).toList();

    // Apply replacements back-to-front so earlier offsets stay valid.
    for (final target in targets.reversed) {
      html = _replaceTarget(
        html,
        target,
        renderModule(_modulePathFromTag(target.openTagText)),
      );
    }

    final cssText = css?.call() ?? '';
    if (cssText.trim().isNotEmpty) {
      html = _injectStyle(html, cssText);
    }
    return html;
  }

  /// Same as [render], but every module (and the CSS callback) may complete
  /// asynchronously — the pipeline `renderModuleAsync` feeds.
  Future<String> renderAsync({
    required Future<String> Function(String modulePath) renderModule,
    Future<String> Function()? css,
  }) async {
    var html = source;

    final all = _findModuleTargets(html);
    final targets = all.where((target) => !_isNested(target, all)).toList();

    for (final target in targets.reversed) {
      final rendered = await renderModule(
        _modulePathFromTag(target.openTagText),
      );
      html = _replaceTarget(html, target, rendered);
    }

    final cssText = css == null ? '' : await css();
    if (cssText.trim().isNotEmpty) {
      html = _injectStyle(html, cssText);
    }
    return html;
  }

  /// True when [target] sits inside another module target's range.
  static bool _isNested(_ModuleTarget target, List<_ModuleTarget> all) {
    for (final other in all) {
      if (identical(other, target)) continue;
      if (other.openTagStart >= target.openTagStart) continue;
      if (other.end >= target.end) return true;
    }
    return false;
  }

  /// Elements with a `module` attribute, innermost ranges ready to replace.
  List<_ModuleTarget> _findModuleTargets(String html) {
    final targets = <_ModuleTarget>[];
    final stack = <Object>[]; // String element name | _ModuleTarget
    var index = 0;

    while (index < html.length) {
      final lt = html.indexOf('<', index);
      if (lt < 0) break;

      // Comment or doctype / processing instruction.
      if (html.startsWith('<!--', lt)) {
        final end = html.indexOf('-->', lt + 4);
        index = end < 0 ? html.length : end + 3;
        continue;
      }
      if (html.startsWith('<!', lt) || html.startsWith('<?', lt)) {
        final end = html.indexOf('>', lt + 2);
        index = end < 0 ? html.length : end + 1;
        continue;
      }

      final closing = html.startsWith('</', lt);
      final gt = html.indexOf('>', lt);
      if (gt < 0) break;
      final tagText = html.substring(lt, gt + 1);

      if (closing) {
        final name = _tagName(tagText.substring(2, tagText.length - 1))
            .toLowerCase();
        if (stack.isNotEmpty) {
          final top = stack.removeLast();
          if (top is _ModuleTarget && top.name.toLowerCase() == name) {
            top.closeStart = lt;
          }
        }
        index = gt + 1;
        continue;
      }

      final inner = tagText.substring(1, tagText.length - 1);
      final name = _tagName(inner);
      final lowerName = name.toLowerCase();
      final selfClosing = inner.trimRight().endsWith('/');
      final attributes = _parseAttributes(inner.substring(name.length));

      String? modulePath;
      for (final entry in attributes.entries) {
        if (entry.key == 'module' || entry.key == 'data-module') {
          modulePath = entry.value;
          break;
        }
      }

      _ModuleTarget? target;
      if (modulePath != null && modulePath.isNotEmpty) {
        target = _ModuleTarget(
          name: name,
          openTagStart: lt,
          contentStart: gt + 1,
          openTagText: tagText,
          selfClosing: selfClosing,
        );
        targets.add(target);
      }

      if (selfClosing || _voidElements.contains(lowerName)) {
        index = gt + 1;
        continue;
      }

      if (_rawTextElements.contains(lowerName)) {
        // Skip raw text content (may contain `<`); open and close tags are
        // consumed here, so nothing is pushed on the stack.
        final closeTag = '</$lowerName';
        final closeIndex = _indexOfIgnoreCase(html, closeTag, gt + 1);
        if (closeIndex < 0) break;
        final closeGt = html.indexOf('>', closeIndex);
        if (target != null) {
          target.closeStart = closeIndex;
        }
        index = (closeGt < 0 ? html.length : closeGt + 1);
        continue;
      }

      if (target != null) {
        stack.add(target);
      } else {
        stack.add(lowerName);
      }
      index = gt + 1;
    }

    return targets
        .where((target) => target.closeStart != null || target.selfClosing)
        .toList();
  }

  String _replaceTarget(String html, _ModuleTarget target, String rendered) {
    if (target.selfClosing) {
      // `<div module="app.jsx" />` -> `<div module="app.jsx">...</div>`
      final trimmed = target.openTagText.replaceFirst(
        RegExp(r'\s*/\s*>$'),
        '>',
      );
      final start = html.lastIndexOf(target.openTagText, target.contentStart);
      return html.replaceRange(
        start < 0 ? target.contentStart : start,
        target.contentStart,
        '$trimmed$rendered</${target.name}>',
      );
    }

    final closeStart = target.closeStart!;
    return html.replaceRange(target.contentStart, closeStart, rendered);
  }

  static String _modulePathFromTag(String tagText) {
    final attributes = _parseAttributes(
      tagText
          .substring(1, tagText.length - 1)
          .replaceFirst(RegExp(r'/\s*$'), ''),
    );
    attributes.removeWhere((key, _) => key != 'module' && key != 'data-module');
    return attributes.values.isEmpty ? '' : attributes.values.first;
  }

  String _injectStyle(String html, String css) {
    final styleTag = styleElement(css);
    final headClose = _indexOfIgnoreCase(html, '</head>');
    if (headClose >= 0) {
      return html.replaceRange(headClose, headClose, styleTag);
    }
    final bodyOpen = _indexOfIgnoreCase(html, '<body');
    if (bodyOpen >= 0) {
      final gt = html.indexOf('>', bodyOpen);
      if (gt >= 0) {
        return html.replaceRange(gt + 1, gt + 1, styleTag);
      }
    }
    return '$styleTag$html';
  }

  // -------------------------------------------------------------------------
  // Tag helpers
  // -------------------------------------------------------------------------

  static String _tagName(String inner) {
    var start = 0;
    while (start < inner.length && _isWhitespace(inner[start])) {
      start++;
    }
    var end = start;
    while (end < inner.length &&
        !_isWhitespace(inner[end]) &&
        inner[end] != '/' &&
        inner[end] != '>') {
      end++;
    }
    return inner.substring(start, end);
  }

  /// Parses ` name="value" other='v' bare` into a map (later keys win).
  static Map<String, String> _parseAttributes(String raw) {
    final attributes = <String, String>{};
    var index = 0;
    while (index < raw.length) {
      while (index < raw.length && _isWhitespace(raw[index])) {
        index++;
      }
      if (index >= raw.length) break;
      if (raw[index] == '/' || raw[index] == '=') {
        index++;
        continue;
      }

      final nameStart = index;
      while (index < raw.length &&
          !_isWhitespace(raw[index]) &&
          raw[index] != '=' &&
          raw[index] != '/' &&
          raw[index] != '>') {
        index++;
      }
      final name = raw.substring(nameStart, index);
      if (name.isEmpty) {
        index++;
        continue;
      }

      var value = '';
      var equalsSkipped = false;
      while (index < raw.length && _isWhitespace(raw[index])) {
        index++;
      }
      if (index < raw.length && raw[index] == '=') {
        equalsSkipped = true;
        index++;
        while (index < raw.length && _isWhitespace(raw[index])) {
          index++;
        }
        if (index < raw.length && (raw[index] == '"' || raw[index] == "'")) {
          final quote = raw[index];
          index++;
          final valueStart = index;
          while (index < raw.length && raw[index] != quote) {
            index++;
          }
          value = raw.substring(valueStart, index);
          if (index < raw.length) index++;
        } else {
          final valueStart = index;
          while (index < raw.length &&
              !_isWhitespace(raw[index]) &&
              raw[index] != '>') {
            index++;
          }
          value = raw.substring(valueStart, index);
        }
      }
      attributes[name] = equalsSkipped ? value : '';
    }
    return attributes;
  }

  static bool _isWhitespace(String char) =>
      char == ' ' || char == '\t' || char == '\n' || char == '\r';

  static int _indexOfIgnoreCase(
    String haystack,
    String needle, [
    int start = 0,
  ]) {
    final lowerHaystack = haystack.toLowerCase();
    final lowerNeedle = needle.toLowerCase();
    return lowerHaystack.indexOf(lowerNeedle, start);
  }
}
