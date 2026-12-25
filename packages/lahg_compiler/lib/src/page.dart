/// Assembles complete HTML documents from `.lah` page modules.
library;

import 'dart:io';

import 'jsx/interpreter.dart';
import 'render/render_result.dart';
import 'rendering/hydration_serializer.dart';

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
  PageCompiler({
    required this.runtime,
    this.lang = 'en',
    this.onWarning,
    this.runtimeScriptUrl,
    this.embedHydration = true,
    this.titleOverride,
    this.meta = const <String, String>{},
    this.link = const <String, String>{},
  });

  /// Module loader/runtime used to evaluate `.lah` files.
  final LahgRuntime runtime;

  /// Value of the generated `<html lang="...">` attribute.
  final String lang;

  /// Called once per warning a structured render produced (e.g. an event
  /// handler the browser runtime cannot evaluate). Server hosts typically
  /// forward this to their logger.
  final void Function(String warning)? onWarning;

  /// URL of the browser runtime script (e.g. `'/_lahg/runtime.js'`).
  ///
  /// When set, every assembled document ends with
  /// `<script defer src="...">` before `</body>`; `null` (default) emits no
  /// script tag, leaving delivery to the host server.
  final String? runtimeScriptUrl;

  /// Whether a non-empty hydration payload is embedded as
  /// `<script type="application/json" id="__lahg_hydration__">` before
  /// `</body>`. Static pages (no islands) never get the tag.
  final bool embedHydration;

  /// Explicit `<title>`; when `null` the title hoisted from the component
  /// (or the filename) is used.
  final String? titleOverride;

  /// `<meta name content>` pairs always injected into `<head>`.
  final Map<String, String> meta;

  /// `<link rel=stylesheet href>` pairs always injected into `<head>`.
  final Map<String, String> link;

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
          ? _defaultTitle(path)
          : hoisted.title!,
      head: hoisted.tags,
      css: runtime.css.render(),
      body: hoisted.body,
    );
  }

  // -------------------------------------------------------------------------
  // Structured and asynchronous rendering
  // -------------------------------------------------------------------------

  /// Renders [source] as the module at [filename] (relative to the
  /// runtime's root, or absolute) into a complete document — the string
  /// counterpart of [renderResult] for compilations with no file on disk.
  ///
  /// Relative imports and stylesheets inside [source] resolve against the
  /// directory [filename] lives in, exactly as if the file existed.
  RenderResult renderSource(
    String source, {
    required String filename,
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
  }) {
    final path = _resolveFilename(filename);
    final result = runtime.renderModuleSourceResult(
      path,
      source,
      props: props,
      globals: globals,
    );
    _report(result.warnings);
    return _assemblePath(path, result);
  }

  /// Like [render], but the CSS registry starts empty for this page: the
  /// document only contains the styles its own modules pulled in, and the
  /// result carries the island state and any warnings the render produced.
  RenderResult renderResult(
    File file, {
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
  }) {
    final result = runtime.renderModuleResult(
      _path(file),
      props: props,
      globals: globals,
    );
    _report(result.warnings);
    return _assemblePath(_path(file), result);
  }

  /// [render] with every render-boundary Future awaited (globals, props,
  /// component return values, expression containers).
  Future<String> renderAsync(
    File file, {
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
  }) async =>
      (await renderResultAsync(file, props: props, globals: globals)).html;

  /// The asynchronous counterpart of [renderResult].
  Future<RenderResult> renderResultAsync(
    File file, {
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
  }) async {
    final result = await runtime.renderModuleResultAsync(
      _path(file),
      props: props,
      globals: globals,
    );
    _report(result.warnings);
    return _assemblePath(_path(file), result);
  }

  /// Wraps a render's body in the generated skeleton, keeping the render's
  /// CSS, state, hydration payload and warnings intact. [path] is the
  /// module's display path — it drives the `<title>` fallback.
  RenderResult _assemblePath(String path, RenderResult result) {
    final hoisted = _hoistHead(result.html);
    return RenderResult(
      html: _skeleton(
        title: (hoisted.title == null || hoisted.title!.isEmpty)
            ? _defaultTitle(path)
            : hoisted.title!,
        head: hoisted.tags,
        css: result.css,
        body: hoisted.body,
        hydration: embedHydration ? result.hydrationOrEmpty : null,
      ),
      css: result.css,
      state: result.state,
      warnings: result.warnings,
      hydration: result.hydration,
    );
  }

  void _report(List<String> warnings) {
    final sink = onWarning;
    if (sink == null) return;
    for (final warning in warnings) {
      sink(warning);
    }
  }

  String _path(File file) => LahgRuntime.normalizePath(file.absolute.path);

  /// Absolute module path for [filename]: absolute names pass through,
  /// relative ones resolve against the runtime root.
  String _resolveFilename(String filename) {
    final file = File(filename);
    if (file.isAbsolute) return LahgRuntime.normalizePath(file.path);
    return LahgRuntime.normalizePath(
      File('${runtime.root.path}${Platform.pathSeparator}$filename').path,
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
    HydrationPayload? hydration,
  }) {
    final lowerHead = head.toLowerCase();
    final hasCharset = lowerHead.contains('charset');
    final hasViewport =
        lowerHead.contains('name="viewport"') ||
        lowerHead.contains("name='viewport'");

    // Explicit options win over what the component hoisted.
    final effectiveTitle = titleOverride ?? title;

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
    buffer.writeln('<title>$effectiveTitle</title>');
    for (final entry in meta.entries) {
      buffer.writeln(
        '<meta name="${escapeHtml(entry.key)}" '
        'content="${escapeHtml(entry.value)}">',
      );
    }
    for (final entry in link.entries) {
      buffer.writeln(
        '<link rel="stylesheet" '
        'href="${escapeHtml(entry.value)}">',
      );
    }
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
      ..writeln(body);

    // Hydration payload first (data the runtime reads), then the runtime
    // itself — both before </body>, escaped so neither can inject markup.
    final hydrationTag = hydration?.scriptTag() ?? '';
    if (hydrationTag.isNotEmpty) buffer.writeln(hydrationTag);
    final scriptUrl = runtimeScriptUrl;
    if (scriptUrl != null) {
      buffer.writeln('<script defer src="${escapeHtml(scriptUrl)}"></script>');
    }

    buffer
      ..writeln('</body>')
      ..writeln('</html>');
    return buffer.toString();
  }

  // -------------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------------

  /// `<title>` fallback: the file name, capitalized — `login.lah` → `Login`,
  /// `halaman/index.lah` → `Halaman`.
  String _defaultTitle(String path) {
    final normalized = path.replaceAll('\\', '/');
    var stem = _baseName(normalized);
    final dot = stem.lastIndexOf('.');
    if (dot > 0) stem = stem.substring(0, dot);

    if (stem.toLowerCase() == 'index') {
      final slash = normalized.lastIndexOf('/');
      final parent = slash > 0 ? _baseName(normalized.substring(0, slash)) : '';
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
