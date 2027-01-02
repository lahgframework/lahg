/// Assembles complete HTML documents from `.lah` page modules.
library;

import 'dart:io';

import 'css/css_rules.dart' show styleElement;
import 'jsx/interpreter.dart';
import 'render/render_result.dart';
import 'rendering/hydration_serializer.dart';

/// Turns a `.lah` page module into a full HTML document.
///
/// Pipeline per page:
///
/// 1. evaluate the module's default export through [runtime] (the JSX engine
///    of `lahg_render`, with its module cache),
/// 2. take the attributes of `<html>` and `<body>` and the content of `<head>`
///    from a page that returns `<html>` as its root, and hoist `<title>`, `<meta>` and `<link>` elements out of the rendered
///    output into `<head>`,
/// 3. inject the CSS collected during rendering (`import './styles.css'` and
///    `` css`...` `` templates) as a `<style>` tag,
/// 4. wrap everything in a document, unless the page returned `<html>`.
///
/// This class only performs page assembly, never syntax translation.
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
    this.styles = styleElement,
  });

  /// Module loader/runtime used to evaluate `.lah` files.
  final LahgRuntime runtime;

  /// Value of the generated `<html lang="...">` attribute, for pages that do
  /// not return an `<html lang="...">` themselves.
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

  /// The elements that bring collected CSS: one `<style>` by default. A server
  /// may link files with the same rules instead.
  final String Function(String css) styles;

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
  /// LAH.
  String render(File file, {Map<Object?, Object?> props = const {}}) {
    final path = LahgRuntime.normalizePath(file.absolute.path);
    final body = runtime.renderModule(path, props: props);

    return runtime.finishDocument(
      _skeleton(_partsOf(body), path: path, css: runtime.css.render()),
      path,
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

  /// [renderResultAsync] in pieces, for props that contain a [Deferred].
  ///
  /// Each time the render has to wait, [write] receives the document as far
  /// as it is finished: the first piece holds the whole `<head>`, the `last`
  /// one the hydration payload and the end of the document. Pieces arrive in
  /// document order and never end inside a tag.
  ///
  /// When the render never had to wait, nothing is written and the complete
  /// document is returned; `null` otherwise. When it fails after the first
  /// piece the document stays incomplete, and the caller has to break the
  /// transfer rather than end it.
  ///
  /// The `<head>` is fixed by the first piece. A `<title>` or `<meta>`
  /// rendered later is reported as a warning; CSS that only turns up later
  /// follows in a `<style>` at the end.
  Future<RenderResult?> renderStreamed(
    File file, {
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
    required Future<void> Function(String html, {required bool last}) write,
  }) async {
    if (runtime.plugins?.transformsDocuments ?? false) {
      // They get complete pages only.
      return renderResultAsync(file, props: props, globals: globals);
    }
    final path = _path(file);
    String? sentCss;
    var ownsDocument = false;
    var late = false;
    void look(String html) =>
        late = late || _lateHead.hasMatch(html.replaceAll(_svg, ''));

    final result = await runtime.renderModuleStreamed(
      path,
      props: props,
      globals: globals,
      flush: (html, css) {
        if (sentCss != null) {
          look(html);
          return write(html, last: false);
        }
        sentCss = css;
        final parts = _partsOf(html);
        ownsDocument = parts.html != null;
        return write(
          _opening(parts, path: path, css: css) + parts.content,
          last: false,
        );
      },
    );
    final sent = sentCss;
    if (sent == null) {
      _report(result.warnings);
      return _assemblePath(path, result);
    }
    look(result.html);
    _report([
      ...result.warnings,
      if (late)
        '${file.path}: a <title> or <meta> below deferred content is sent too '
            'late to be part of the <head>',
    ]);
    final css = result.css;
    final rest = ownsDocument
        ? result.html.replaceFirst(_documentEnd, '')
        : result.html;
    await write(
      '$rest\n${_closing(hydration: embedHydration ? result.hydrationOrEmpty : null, css: css.startsWith(sent) ? css.substring(sent.length).trim() : css)}',
      last: true,
    );
    return null;
  }

  static final _svg = RegExp(r'<svg\b[\s\S]*?</svg>', caseSensitive: false);
  static final _lateHead = RegExp(r'<(?:title|meta)\b', caseSensitive: false);

  /// Wraps a render's body in the document, keeping the render's
  /// CSS, state, hydration payload and warnings intact. [path] is the
  /// module's display path — it drives the `<title>` fallback.
  RenderResult _assemblePath(String path, RenderResult result) {
    return RenderResult(
      html: runtime.finishDocument(
        _skeleton(
          _partsOf(result.html),
          path: path,
          css: result.css,
          hydration: embedHydration ? result.hydrationOrEmpty : null,
        ),
        path,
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

  // Attributes, whose values may hold a `>`.
  static const _attributes = r'''((?:[^>"']|"[^"]*"|'[^']*')*)''';
  static final _htmlStart = RegExp('^\\s*<html(?=[\\s>])$_attributes>');
  static final _headPart = RegExp(
    '^\\s*<head(?=[\\s>])$_attributes>([\\s\\S]*?)(?:</head>|\$)',
  );
  static final _bodyStart = RegExp('^\\s*<body(?=[\\s>])$_attributes>');
  static final _documentEnd = RegExp(r'(?:\s*</body>)?\s*</html>\s*$');
  static final _langAttribute = RegExp(r'(?:^|\s)lang\s*=');

  /// Takes the [rendered] page apart. One that starts with `<html>` says
  /// itself what the attributes of `<html>` and `<body>` are, and what
  /// `<head>` holds; it may not have come to its end yet.
  _PageParts _partsOf(String rendered) {
    final start = _htmlStart.firstMatch(rendered);
    if (start == null) {
      final (:body, :title, :tags) = _hoistHead(rendered);
      return _PageParts(title: title, head: tags, content: body);
    }
    var rest = rendered.substring(start.end).replaceFirst(_documentEnd, '');
    var head = '';
    if (_headPart.firstMatch(rest) case final part?) {
      head = part.group(2)!;
      rest = rest.substring(part.end);
    }
    var bodyAttributes = '';
    if (_bodyStart.firstMatch(rest) case final part?) {
      bodyAttributes = part.group(1)!;
      rest = rest.substring(part.end);
    }
    String? headTitle;
    if (_titlePattern.firstMatch(head) case final match?) {
      headTitle = match.group(1)!.trim();
      head = head.replaceRange(match.start, match.end, '');
    }
    final (:body, :title, :tags) = _hoistHead(rest);
    return _PageParts(
      html: start.group(1)!,
      title: headTitle ?? title,
      head: [head.trim(), tags].where((part) => part.isNotEmpty).join('\n'),
      body: bodyAttributes,
      content: body,
    );
  }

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

  String _skeleton(
    _PageParts parts, {
    required String path,
    required String css,
    HydrationPayload? hydration,
  }) =>
      '${_opening(parts, path: path, css: css)}'
      '${parts.content}\n'
      '${_closing(hydration: hydration)}';

  /// The document up to its content. Without a title it is named after the
  /// module at [path].
  String _opening(
    _PageParts parts, {
    required String path,
    required String css,
  }) {
    final head = parts.head;
    final title = parts.title ?? '';
    final attributes = parts.html ?? '';
    final lowerHead = head.toLowerCase();
    final hasCharset = lowerHead.contains('charset');
    final hasViewport =
        lowerHead.contains('name="viewport"') ||
        lowerHead.contains("name='viewport'");

    // Explicit options win over what the component hoisted.
    final effectiveTitle =
        titleOverride ?? (title.isEmpty ? _defaultTitle(path) : title);

    final buffer = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln(
        _langAttribute.hasMatch(attributes)
            ? '<html$attributes>'
            : '<html lang="$lang"$attributes>',
      )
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
    if (css.isNotEmpty) buffer.writeln(styles(css));
    buffer
      ..writeln('</head>')
      ..writeln('<body${parts.body}>');
    return buffer.toString();
  }

  /// The document after its content, with [css] the head did not have.
  String _closing({HydrationPayload? hydration, String css = ''}) {
    final buffer = StringBuffer();
    if (css.isNotEmpty) buffer.writeln(styles(css));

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

/// A rendered page, taken apart for the document around it.
class _PageParts {
  const _PageParts({
    this.html,
    required this.title,
    required this.head,
    this.body = '',
    required this.content,
  });

  /// The attributes of the page's own `<html>`; `null` when it has none.
  final String? html;
  final String? title;
  final String head;

  /// The attributes of its `<body>`.
  final String body;
  final String content;
}
