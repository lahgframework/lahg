/// Assembles complete HTML documents from `.lah` page modules.
library;

import 'dart:io';

import 'package:lahg_render/lahg_render.dart';

/// Turns a `.lah` page module into a full HTML document.
///
/// Pipeline per page:
///
/// 1. evaluate the module's default export through [runtime] (the JSX engine
///    of `lahg_render`, with its module cache),
/// 2. hoist `<title>`, `<meta>` and `<link>` elements out of the rendered
///    output into `<head>`,
/// 3. inject the CSS collected during rendering (`import './styles.css'` and
///    `` css`...` `` templates) as a `<style>` tag,
/// 4. wrap everything in a generated skeleton.
///
/// Nothing about the `.lah` syntax differs from `.jsx` — this class only
/// performs page assembly, never syntax translation.
class PageCompiler {
  PageCompiler({required this.runtime, this.lang = 'en'});

  /// Module loader/runtime used to evaluate `.lah` files.
  final LahgRuntime runtime;

  /// Value of the generated `<html lang="...">` attribute.
  final String lang;

  static final _titlePattern = RegExp(
    r'<title(?:\s[^>]*)?>([\s\S]*?)</title>',
    caseSensitive: false,
  );
  static final _headTagPattern = RegExp(
    r'<(?:meta|link)\b[^>]*>',
    caseSensitive: false,
  );

  /// Renders the `.lah` file at [file] into a complete HTML document.
  ///
  /// [props] is passed to the default export as its first argument, so a
  /// page route can hand its dynamic segments over:
  ///
  /// ```dart
  /// compiler.render(File('views/post.lah'), props: {'params': {'slug': 'x'}});
  /// ```
  /// ```lahg
  /// function Post({ params }) { return <article>{params.slug}</article>; }
  /// ```
  ///
  /// Throws [LahgException] when the file is missing or has no default
  /// export, and [ParseException]/[LexerException] when it is not valid
  /// JSX — the same errors a `.jsx` module produces.
  String render(File file, {Map<Object?, Object?> props = const {}}) {
    final path = LahgRuntime.normalizePath(file.absolute.path);
    final body = runtime.renderModule(path, props: props);

    final hoisted = _hoistHead(body);
    return _skeleton(
      title: (hoisted.title == null || hoisted.title!.isEmpty)
          ? _defaultTitle(file)
          : hoisted.title!,
      head: hoisted.tags,
      css: runtime.css.render(),
      body: hoisted.body,
    );
  }

  // -------------------------------------------------------------------------
  // Head hoisting
  // -------------------------------------------------------------------------

  /// Pulls the document-level tags out of the rendered component output.
  ({String body, String? title, String tags}) _hoistHead(String body) {
    String? title;
    var content = body;

    final titleMatch = _titlePattern.firstMatch(content);
    if (titleMatch != null) {
      title = titleMatch.group(1)!.trim();
      content = content.replaceRange(titleMatch.start, titleMatch.end, '');
    }

    final tags = _headTagPattern
        .allMatches(content)
        .map((match) => match.group(0)!)
        .toList();
    if (tags.isNotEmpty) {
      content = content.replaceAll(_headTagPattern, '');
    }

    return (body: content, title: title, tags: tags.join('\n'));
  }

  // -------------------------------------------------------------------------
  // Skeleton
  // -------------------------------------------------------------------------

  String _skeleton({
    required String title,
    required String head,
    required String css,
    required String body,
  }) {
    final lowerHead = head.toLowerCase();
    final hasCharset = lowerHead.contains('charset');
    final hasViewport = lowerHead.contains('name="viewport"') ||
        lowerHead.contains("name='viewport'");

    final buffer = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html lang="$lang">')
      ..writeln('<head>');
    if (!hasCharset) buffer.writeln('<meta charset="UTF-8">');
    if (!hasViewport) {
      buffer.writeln(
        '<meta name="viewport" content="width=device-width, initial-scale=1.0">',
      );
    }
    buffer.writeln('<title>$title</title>');
    if (head.isNotEmpty) buffer.writeln(head);
    if (css.isNotEmpty) {
      buffer
        ..writeln('<style>')
        ..writeln(css)
        ..writeln('</style>');
    }
    buffer
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln(body)
      ..writeln('</body>')
      ..writeln('</html>');
    return buffer.toString();
  }

  // -------------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------------

  /// `<title>` fallback: the file name, capitalized — `login.lah` → `Login`,
  /// `halaman/index.lah` → `Halaman`.
  String _defaultTitle(File file) {
    var stem = _baseName(file.path);
    final dot = stem.lastIndexOf('.');
    if (dot > 0) stem = stem.substring(0, dot);

    if (stem.toLowerCase() == 'index') {
      final parent = _baseName(file.parent.path);
      if (parent.isNotEmpty && !RegExp(r'^[a-zA-Z]:$').hasMatch(parent)) {
        stem = parent;
      }
    }
    if (stem.isEmpty) stem = 'Lahg';
    return escapeHtml('${stem[0].toUpperCase()}${stem.substring(1)}');
  }

  static String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    return normalized.substring(normalized.lastIndexOf('/') + 1);
  }
}
