/// Interpreter for the JS/JSX subset: evaluates JSX modules and renders them
/// to HTML strings for server-side rendering.
///
/// Rendering is driven by a per-render [RenderContext]: it carries the
/// globals of that render, the CSS registry it writes to, the
/// `createContext` provider stack, the hook state of every component
/// instance and the islands (stateful components) the render produced.
/// The context is threaded explicitly through every evaluation method, so
/// repeated or interleaved renders never share state.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../css/css_rules.dart';
import '../packages/package_config.dart';
import '../render/deferred.dart';
import '../render/render_context.dart';
import '../render/render_result.dart';
import '../rendering/hydration_serializer.dart';
import '../shared/source_location.dart';
import '../assets/asset_manifest.dart';
import '../module_graph.dart';
import '../optimizer/optimizer.dart';
import '../optimizer/static_markup.dart';
import 'ast.dart';
import 'operators.dart';
import 'parser.dart';
import 'print.dart';

class LahgException implements Exception {
  LahgException(this.message, {this.span, this.file});

  final String message;

  /// The code that failed: the innermost expression, tag or statement that was
  /// being evaluated. `null` when the failure has no place in a source file.
  SourceSpan? span;

  /// Path of the module concerned, also when no [span] is known.
  String? file;

  @override
  String toString() => 'Lahg error: $message';
}

/// Where in the `.lah` source [error] came up while a page was rendered, or
/// `null` when that is not known.
///
/// Also answers for errors that are not a [LahgException]: a Dart function
/// handed to a page may throw anything.
SourceSpan? sourceSpanOf(Object error) => switch (error) {
  LahgException(:final span) => span,
  Exception() || Error() => _errorSpans[error],
  _ => null,
};

final Expando<SourceSpan> _errorSpans = Expando('lahg source');

/// Records [span] as the origin of [error] unless a deeper one is known.
void _locate(Object error, SourceSpan? span) {
  if (span == null) return;
  if (error is LahgException) {
    error.span ??= span;
    error.file ??= span.file;
  } else if (error is Exception || error is Error) {
    _errorSpans[error] ??= span;
  }
}

/// A native Dart function callable from JSX (`typedef` style API).
typedef LahgFunction = Object? Function(List<Object?> arguments);

/// Escapes a value for safe interpolation into HTML text or attributes.
String escapeHtml(Object? value) {
  final text = value.toString();
  StringBuffer? out;
  var copied = 0;
  for (var i = 0; i < text.length; i++) {
    final entity = switch (text.codeUnitAt(i)) {
      0x26 => '&amp;',
      0x3c => '&lt;',
      0x3e => '&gt;',
      0x22 => '&quot;',
      0x27 => '&#39;',
      _ => null,
    };
    if (entity == null) continue;
    (out ??= StringBuffer())
      ..write(text.substring(copied, i))
      ..write(entity);
    copied = i + 1;
  }
  // Most text needs no escaping: no copy for it.
  if (out == null) return text;
  out.write(text.substring(copied));
  return out.toString();
}

// ---------------------------------------------------------------------------
// Scopes and closures
// ---------------------------------------------------------------------------

class Scope {
  Scope([this.parent]);

  final Scope? parent;
  final Map<String, Object?> values = <String, Object?>{};

  bool contains(String name) => _holderOf(name) != null;

  Object? lookup(String name) => _find(name, null);

  /// The value of [name], or [missing] when no scope declares it.
  Object? _find(String name, Object? missing) {
    for (Scope? scope = this; scope != null; scope = scope.parent) {
      final value = scope.values[name];
      if (value != null || scope.values.containsKey(name)) return value;
    }
    return missing;
  }

  /// The innermost scope that declares [name], or `null`.
  Scope? _holderOf(String name) {
    for (Scope? scope = this; scope != null; scope = scope.parent) {
      if (scope.values.containsKey(name)) return scope;
    }
    return null;
  }

  void define(String name, Object? value) => values[name] = value;

  /// Assigns to an existing binding (walks up the scope chain).
  void assign(String name, Object? value) =>
      (_holderOf(name) ?? this).values[name] = value;
}

class FunctionClosure {
  const FunctionClosure({
    required this.params,
    required this.body,
    required this.isExpressionBody,
    required this.scope,
  });

  final List<Param> params;

  /// `List<Statement>` for block bodies, `Expression` for `=> expr`.
  final Object body;
  final bool isExpressionBody;
  final Scope scope;
}

/// Marker for the `css` CSS-in-JS tagged template.
class CssTag {
  const CssTag();
}

/// JSX children passed to a component as `props.children`, rendered with the
/// scope of the place where they were written.
class ChildrenValue {
  ChildrenValue(
    this.children,
    this.scope,
    this._renderNode, [
    this._renderNodeAsync,
  ]);

  final List<JsxNode> children;
  final Scope scope;
  final String Function(JsxNode node, Scope scope, RenderContext? rc)
  _renderNode;
  final Future<String> Function(JsxNode node, Scope scope, RenderContext? rc)?
  _renderNodeAsync;

  String render([RenderContext? rc]) =>
      children.map((child) => _renderNode(child, scope, rc)).join();

  /// Renders every child through the async pipeline, so a child that yields
  /// a `Future` is awaited instead of stringified.
  Future<String> renderAsync(RenderContext? rc) async {
    final renderer = _renderNodeAsync;
    if (renderer == null) return render(rc);
    final buffer = StringBuffer();
    for (final child in children) {
      buffer.write(await renderer(child, scope, rc));
    }
    return buffer.toString();
  }
}

/// A JSX node paired with the scope it was written in, so that identifiers
/// captured by an arrow function (`items.map(x => <li>{x}</li>)`) resolve
/// when the node is eventually rendered.
class BoundJsx {
  BoundJsx(this.node, this.scope);

  final JsxNode node;
  final Scope scope;
}

/// How a statement ended when not by running to its end; what `exec` returns.
sealed class _Completion {
  const _Completion();
}

class _Return extends _Completion {
  const _Return(this.value);

  final Object? value;
}

class _Break extends _Completion {
  const _Break();
}

class _Continue extends _Completion {
  const _Continue();
}

// ---------------------------------------------------------------------------
// Modules
// ---------------------------------------------------------------------------

class LahgModule {
  LahgModule(this.path);

  /// Absolute path of the module file.
  final String path;
  final Scope scope = Scope();
  Object? defaultExpressionValue;
  String? defaultName;
  bool evaluated = false;

  /// Modification time of [path] as it was when this module was parsed.
  DateTime? selfStamp;

  /// Modification time of every imported file (modules and stylesheets) at
  /// the moment this module was evaluated. A dependency whose file changed
  /// since then invalidates this module, all the way up the import tree.
  final Map<String, DateTime> depStamps = <String, DateTime>{};

  /// Ordered CSS this module contributed while it (and its import closure)
  /// was evaluated: `('file', path)` for an imported stylesheet and
  /// `('source', text)` for a `css\`...\`` template. A file path is relative
  /// to the root, `package:<name>/...` inside a listed package, and absolute
  /// only for a file that is neither — see `LahgRuntime._displayPath`.
  ///
  /// A render that isolates its CSS replays this plan into a fresh registry,
  /// so a request only ever sees the styles its own modules pulled in.
  final List<(String, String)> cssPlan = <(String, String)>[];

  Object? get defaultExport {
    if (defaultExpressionValue != null) return defaultExpressionValue;
    final name = defaultName;
    if (name != null) return scope.lookup(name);
    return null;
  }
}

class _ParsedModule {
  const _ParsedModule(this.stamp, this.source, this.statements);

  final DateTime? stamp;
  final String source;
  final List<Statement> statements;
}

// ---------------------------------------------------------------------------
// Runtime
// ---------------------------------------------------------------------------

/// Loads, evaluates and renders JSX modules against an HTML skeleton.
class LahgRuntime {
  LahgRuntime({
    required Object root,
    CssRegistry? css,
    bool cacheModules = true,
    this.watchFiles = true,
    this.optimize = true,
    AssetManifest? assets,
  }) : root = root is Directory ? root : Directory('$root'),
       assets = assets ?? AssetManifest(const {}),
       css = css ?? CssRegistry(rewrite: assets?.rewriteCss),
       cacheModules = cacheModules;

  /// Root directory that module specifiers resolve against (usually the
  /// directory containing `index.html`).
  final Directory root;

  /// CSS collected from `import './styles.css'` and `css\`...\`` templates.
  final CssRegistry css;

  /// Whether a loaded module is kept for the next load.
  final bool cacheModules;

  /// Whether every load checks the files of a cached module for changes.
  ///
  /// With `false` nothing on disk is looked at again once it was read, until
  /// [invalidate] or [clearCache] says so: right for a deployed application,
  /// whose files do not change under it.
  final bool watchFiles;

  /// Whether modules go through the optimizer (see `optimizeModule`), which
  /// changes how fast they render and nothing else.
  final bool optimize;

  /// Addresses of the static files, for the markup and styles to use.
  final AssetManifest assets;

  /// Who imports whom among the cached modules.
  final ModuleGraph graph = ModuleGraph();

  final Map<String, LahgModule> _modules = <String, LahgModule>{};

  /// Parsed modules with the source they came from, so that a module that is
  /// evaluated again because of an import is not parsed again.
  final Map<String, _ParsedModule> _parsed = <String, _ParsedModule>{};

  /// Text of the stylesheets, with the modification time it was read at.
  final Map<String, ({DateTime? stamp, String text})> _stylesheets =
      <String, ({DateTime? stamp, String text})>{};

  /// Modification times seen during the load that is running; `null` between
  /// loads. One load sees one state of each file, however often it is
  /// imported.
  Map<String, DateTime?>? _loadStamps;

  /// Files known to be up to date in the load that is running.
  final Set<String> _checked = <String>{};

  late final Evaluator _evaluator = Evaluator(this);

  /// Module whose evaluation is running right now (`null` outside module
  /// evaluation) — used to record CSS-in-JS sources into its [LahgModule].
  LahgModule? _evaluatingModule;

  /// Modification time of [path], or `null` when the file is missing.
  DateTime? _stampOf(String path) {
    final known = _loadStamps;
    if (known == null) return _statModified(path);
    return known.putIfAbsent(path, () => _statModified(path));
  }

  static DateTime? _statModified(String path) {
    final stat = File(path).statSync();
    return stat.type == FileSystemEntityType.notFound ? null : stat.modified;
  }

  /// Drops every cached module that [path] reaches and whose files changed,
  /// together with the modules that import those, directly or not.
  void _dropStale(String path) {
    final changed = <String>[];
    final files = graph.closureOf(path);
    _checked.addAll(files);
    for (final file in files) {
      final module = _modules[file];
      if (module == null) continue;
      final current = _stampOf(file);
      if (current == null ||
          current != module.selfStamp ||
          module.depStamps.entries.any((dep) {
            final stamp = _stampOf(dep.key);
            return stamp == null || stamp != dep.value;
          })) {
        changed.add(file);
      }
    }
    if (changed.isNotEmpty) _forget(graph.affectedBy(changed));
  }

  void _forget(Iterable<String> paths) {
    for (final path in paths) {
      _modules.remove(path);
      graph.remove(path);
    }
  }

  /// Makes the next load read [files] again and evaluate again every module
  /// that depends on them; all other modules stay as they are.
  ///
  /// Returns the paths of the modules that were dropped, sorted. Only needed
  /// without [watchFiles]; with it, loads find changes themselves.
  List<String> invalidate(Iterable<String> files) {
    final paths = {
      for (final file in files) normalizePath(File(file).absolute.path),
    };
    final affected = graph.affectedBy(paths);
    final dropped = affected.where(_modules.containsKey).toList();
    _forget(affected);
    paths.forEach(_parsed.remove);
    paths.forEach(_stylesheets.remove);
    return dropped;
  }

  Evaluator get evaluator => _evaluator;

  /// Parses and evaluates [path] (absolute or relative to [root]).
  LahgModule loadModule(String path) {
    final candidate =
        path.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(path)
        ? path
        : '${root.path}${Platform.pathSeparator}$path';
    final absolute = normalizePath(File(candidate).absolute.path);
    return _oneLoad(() => _load(absolute));
  }

  /// Runs [load] and the loads inside it as one.
  T _oneLoad<T>(T Function() load) {
    if (_loadStamps != null) return load();
    _loadStamps = <String, DateTime?>{};
    try {
      return load();
    } finally {
      _loadStamps = null;
      _checked.clear();
    }
  }

  LahgModule _load(String absolute) {
    if (cacheModules) {
      if (watchFiles && !_checked.contains(absolute)) _dropStale(absolute);
      final cached = _modules[absolute];
      if (cached != null && cached.evaluated) return cached;
    }
    final file = File(absolute);
    if (!file.existsSync()) {
      _parsed.remove(absolute);
      throw LahgException('module not found: $absolute');
    }
    // Captured before reading, so a file edited while it is being evaluated
    // is detected by the next request instead of passing as fresh.
    final stamp = _stampOf(absolute);
    final module = LahgModule(absolute);
    if (cacheModules) {
      _modules[absolute] = module;
      graph.reset(absolute);
    }
    final previousModule = _evaluatingModule;
    try {
      final statements = _statementsOf(file, absolute, stamp);
      // Marked before execution so a circular import receives this module
      // (partially filled) instead of recursing forever.
      module.selfStamp = stamp;
      module.evaluated = true;
      _evaluatingModule = module;
      _evaluator._execModule(statements, module);
    } catch (_) {
      // A module that failed to parse or evaluate must never be served from
      // the cache: the next request has to see the error (or the fixed file)
      // again instead of a half-evaluated module.
      // The same goes for a module that imported it in a circle and saw only
      // half of it.
      if (identical(_modules[absolute], module)) {
        _forget(graph.affectedBy([absolute]));
      }
      rethrow;
    } finally {
      _evaluatingModule = previousModule;
    }
    return module;
  }

  /// The statements of the module at [path], parsed unless [file] still holds
  /// what was parsed last time.
  List<Statement> _statementsOf(File file, String path, DateTime? stamp) {
    final known = _parsed[path];
    if (known != null && stamp != null && known.stamp == stamp) {
      return known.statements;
    }
    final source = file.readAsStringSync();
    _parsed.remove(path);
    final statements = known != null && known.source == source
        ? known.statements
        : _parse(source, path);
    if (cacheModules) {
      _parsed[path] = _ParsedModule(stamp, source, statements);
    }
    return statements;
  }

  List<Statement> _parse(String source, String path) {
    final statements = Parser(source, file: path).parseProgram();
    return optimize
        ? optimizeModule(statements, staticMarkup: _staticMarkup)
        : statements;
  }

  late final StaticMarkup _staticMarkup = StaticMarkup(
    render: (node) => _evaluator.renderNode(node, Scope(), null),
    renderOpenTag: _evaluator._constantOpenTag,
    isComponent: _evaluator.isComponentName,
  );

  /// The text of the stylesheet at [path], or `null` when it is missing.
  String? _stylesheet(String path) {
    final known = _stylesheets[path];
    if (known != null && !watchFiles) return known.text;
    final stamp = _stampOf(path);
    if (stamp == null) {
      _stylesheets.remove(path);
      return null;
    }
    if (known != null && known.stamp == stamp) return known.text;
    final text = assets.rewriteCss(File(path).readAsStringSync());
    if (cacheModules) _stylesheets[path] = (stamp: stamp, text: text);
    return text;
  }

  /// Parses and evaluates [source] as the module at [path] — the string
  /// counterpart of [loadModule] for compilations that never touch disk
  /// (`LahgCompiler.compileDocument`).
  ///
  /// [path] must be absolute: it decides where relative imports and
  /// stylesheets inside [source] resolve against. The module is not
  /// file-backed — it is re-evaluated on every call (there is no mtime to
  /// validate), so a given source always produces the same result.
  LahgModule loadModuleSource(String path, String source) =>
      _oneLoad(() => _loadSource(path, source));

  LahgModule _loadSource(String path, String source) {
    final absolute = normalizePath(File(path).absolute.path);
    final module = LahgModule(absolute);
    final previousModule = _evaluatingModule;
    try {
      final statements = _parse(source, absolute);
      module.evaluated = true;
      _evaluatingModule = module;
      _evaluator._execModule(statements, module);
    } finally {
      _evaluatingModule = previousModule;
    }
    return module;
  }

  // -------------------------------------------------------------------------
  // Synchronous string APIs (legacy behaviour: shared CSS registry)
  // -------------------------------------------------------------------------

  /// Renders a JSX module to HTML (its default export, or [exportName]).
  ///
  /// [globals] are injected into the render's scope for this call only —
  /// the module cache is never mutated by them. Async data belongs in
  /// [renderModuleAsync] instead.
  String renderModule(
    String path, {
    String? exportName,
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
  }) => _renderModuleSync(
    path,
    exportName: exportName,
    props: props,
    globals: globals,
    isolated: false,
  ).html;

  /// Renders a raw JSX snippet (useful for tests and partials).
  String renderJsx(String source, {Map<Object?, Object?> globals = const {}}) =>
      _renderJsxSync(source, globals: globals, isolated: false).html;

  // -------------------------------------------------------------------------
  // Structured result APIs (isolated CSS registry + warnings + island state)
  // -------------------------------------------------------------------------

  /// Renders [path] into a [RenderResult] whose CSS registry starts empty
  /// and only receives what this render collected.
  RenderResult renderModuleResult(
    String path, {
    String? exportName,
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
  }) => _renderModuleSync(
    path,
    exportName: exportName,
    props: props,
    globals: globals,
    isolated: true,
  );

  /// Renders a source string as the module at [path] (no file I/O) into an
  /// isolated [RenderResult] — the document pipeline `compileDocument`
  /// feeds.
  RenderResult renderModuleSourceResult(
    String path,
    String source, {
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
  }) {
    final module = loadModuleSource(path, source);
    return _renderLoaded(
      module,
      path,
      props: props,
      globals: globals,
      isolated: true,
    );
  }

  /// Renders a raw JSX snippet into a [RenderResult].
  RenderResult renderJsxResult(
    String source, {
    Map<Object?, Object?> globals = const {},
  }) => _renderJsxSync(source, globals: globals, isolated: true);

  // -------------------------------------------------------------------------
  // Asynchronous APIs: Futures are awaited at render boundaries (globals,
  // props, component return values and expression containers).
  // -------------------------------------------------------------------------

  Future<String> renderModuleAsync(
    String path, {
    String? exportName,
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
  }) async => (await _renderModuleAsync(
    path,
    exportName: exportName,
    props: props,
    globals: globals,
    isolated: false,
  )).html;

  Future<String> renderJsxAsync(
    String source, {
    Map<Object?, Object?> globals = const {},
  }) async =>
      (await _renderJsxAsync(source, globals: globals, isolated: false)).html;

  Future<RenderResult> renderModuleResultAsync(
    String path, {
    String? exportName,
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
  }) => _renderModuleAsync(
    path,
    exportName: exportName,
    props: props,
    globals: globals,
    isolated: true,
  );

  /// [renderModuleResultAsync] in pieces: [Deferred] props are left to the
  /// place that shows them, and before anything is awaited there, [flush]
  /// receives the markup finished so far together with the CSS collected so
  /// far. The result holds the markup after the last flush.
  ///
  /// The render goes on when the Future of [flush] completes.
  Future<RenderResult> renderModuleStreamed(
    String path, {
    Map<Object?, Object?> props = const {},
    Map<Object?, Object?> globals = const {},
    required Future<void> Function(String html, String css) flush,
  }) => _renderModuleAsync(
    path,
    props: props,
    globals: globals,
    isolated: true,
    flush: flush,
  );

  Future<RenderResult> renderJsxResultAsync(
    String source, {
    Map<Object?, Object?> globals = const {},
  }) => _renderJsxAsync(source, globals: globals, isolated: true);

  // -------------------------------------------------------------------------
  // Render plumbing
  // -------------------------------------------------------------------------

  RenderResult _renderModuleSync(
    String path, {
    String? exportName,
    required Map<Object?, Object?> props,
    required Map<Object?, Object?> globals,
    required bool isolated,
  }) {
    final module = loadModule(path);
    return _renderLoaded(
      module,
      path,
      exportName: exportName,
      props: props,
      globals: globals,
      isolated: isolated,
    );
  }

  /// Shared tail of the synchronous module renders: resolve the export,
  /// open an isolated render context, replay the module's CSS plan and
  /// drain queued effects.
  RenderResult _renderLoaded(
    LahgModule module,
    String path, {
    String? exportName,
    required Map<Object?, Object?> props,
    required Map<Object?, Object?> globals,
    required bool isolated,
  }) {
    final target = _exportOf(module, path, exportName);
    final rc = _begin(globals: globals, isolated: isolated);
    _replayCss(module, rc);
    final scope = _scopeOf(module);

    final String html;
    if (_evaluator.isCallable(target)) {
      html = _evaluator.renderRoot(
        target,
        [props],
        scope,
        rc,
        // Root-relative (like the CSS key) so island component keys never
        // carry an absolute server path into the hydration payload.
        name: _displayPath(path),
      );
    } else {
      html = _evaluator.renderValue(target, scope, rc);
    }
    _drainEffects(rc);
    return _result(html, rc);
  }

  Future<RenderResult> _renderModuleAsync(
    String path, {
    String? exportName,
    required Map<Object?, Object?> props,
    required Map<Object?, Object?> globals,
    required bool isolated,
    Future<void> Function(String html, String css)? flush,
  }) async {
    final module = loadModule(path);
    final target = _exportOf(module, path, exportName);
    final resolvedProps = await _resolveMap(props, keepDeferred: flush != null);
    final resolvedGlobals = await _resolveMap(globals);
    final rc = _begin(globals: resolvedGlobals, isolated: isolated);
    _replayCss(module, rc);
    final scope = _scopeOf(module);
    final send = flush == null
        ? null
        : (String html) => flush(html, rc.css.render());

    final String html;
    if (_evaluator.isCallable(target)) {
      html = await _evaluator.renderRootAsync(
        target,
        [resolvedProps],
        scope,
        rc,
        name: _displayPath(path),
        flush: send,
      );
    } else {
      html = await _evaluator.renderValueAsync(target, scope, rc, send);
    }
    _drainEffects(rc);
    return _result(html, rc);
  }

  RenderResult _renderJsxSync(
    String source, {
    required Map<Object?, Object?> globals,
    required bool isolated,
  }) {
    final expression = Parser(source).parseSingleExpression();
    final rc = _begin(globals: globals, isolated: isolated);
    final scope = _scopeOf(null);
    final value = _evaluator.evalExpr(expression, scope, rc);
    final html = _evaluator.renderValue(value, scope, rc);
    _drainEffects(rc);
    return _result(html, rc);
  }

  Future<RenderResult> _renderJsxAsync(
    String source, {
    required Map<Object?, Object?> globals,
    required bool isolated,
  }) async {
    final expression = Parser(source).parseSingleExpression();
    final resolved = await _resolveMap(globals);
    final rc = _begin(globals: resolved, isolated: isolated);
    final scope = _scopeOf(null);
    final value = _evaluator.evalExpr(expression, scope, rc);
    final html = await _evaluator.renderValueAsync(value, scope, rc);
    _drainEffects(rc);
    return _result(html, rc);
  }

  RenderContext _begin({
    required Map<Object?, Object?> globals,
    required bool isolated,
  }) => RenderContext(
    globals: globals,
    css: isolated ? CssRegistry(rewrite: css.rewrite) : css,
  );

  RenderResult _result(String html, RenderContext rc) {
    // Degraded state values are reported before the payload is built, so
    // they surface as warnings alongside the (possibly degraded) state.
    final warnings = List<String>.unmodifiable(<String>[
      ...rc.warnings,
      ...HydrationSerializer.degradedStateWarnings(rc),
    ]);
    return RenderResult(
      html: html,
      css: rc.css.render(),
      state: rc.islandState,
      warnings: warnings,
      hydration: HydrationSerializer.fromRenderContext(rc),
    );
  }

  /// Scope for one render: a child of the module scope, so module-level
  /// declarations stay visible. The render's globals are *not* defined
  /// here — they live on the [RenderContext] and are resolved by the
  /// evaluator after the whole scope chain misses, which is what makes them
  /// reach component bodies (whose closure chain stops at the module scope)
  /// without ever mutating the cached module.
  Scope _scopeOf(LahgModule? module) => Scope(module?.scope);

  Object? _exportOf(LahgModule module, String path, String? exportName) {
    final value = exportName == null
        ? module.defaultExport
        : module.scope.lookup(exportName);
    if (value == null) {
      throw LahgException(
        exportName == null
            ? 'module ${_display(path)} has no default export'
            : 'module ${_display(path)} has no export "$exportName"',
        file: module.path,
      );
    }
    return value;
  }

  /// Replays a module's recorded CSS into this render's registry: imported
  /// stylesheets are read again, `css\`...\`` sources registered verbatim.
  ///
  /// Entries are [_displayPath] names — relative to [root], `package:...` for
  /// a package stylesheet, or an absolute path — so the registry key stays
  /// identical to the one the first render registered.
  void _replayCss(LahgModule module, RenderContext rc) {
    for (final entry in module.cssPlan) {
      if (entry.$1 == 'source') {
        rc.css.register(entry.$2);
        continue;
      }
      final display = entry.$2;
      try {
        final absolute = display.startsWith('package:')
            ? _resolveSpecifier(root.path, display)
            : display.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(display)
            ? display
            : '${root.path}${Platform.pathSeparator}$display';
        final text = _stylesheet(absolute);
        if (text == null) {
          rc.warn('stylesheet missing during replay: $display');
          continue;
        }
        rc.css.registerFile(text, path: display);
      } catch (error) {
        rc.warn('stylesheet unreadable during replay: $display ($error)');
      }
    }
  }

  /// Runs the queued `useEffect` callbacks once the markup is complete.
  /// Effects run inside a guard: an effect that needs a browser (`document`)
  /// degrades to a warning instead of failing the render.
  void _drainEffects(RenderContext rc) {
    var rounds = 0;
    while (rc.hasEffects && rounds < 50) {
      rounds++;
      for (final (fn, scope) in rc.takeEffects()) {
        if (scope is! Scope) continue;
        try {
          _evaluator.callTarget(fn, const <Object?>[], scope, rc);
        } catch (error) {
          rc.warn('useEffect failed: $error');
        }
      }
    }
    if (rc.hasEffects) {
      rc.warn(
        'useEffect kept queueing work; the remaining effects were dropped',
      );
      rc.takeEffects();
    }
  }

  /// Awaits every [Future] inside [map] (recursing into maps and lists).
  static Future<Map<Object?, Object?>> _resolveMap(
    Map<Object?, Object?> map, {
    bool keepDeferred = false,
  }) async {
    final out = <Object?, Object?>{};
    for (final entry in map.entries) {
      out[entry.key] = await _resolveValue(entry.value, keepDeferred);
    }
    return out;
  }

  static Future<Object?> _resolveValue(Object? value, bool keepDeferred) async {
    if (value is Deferred && !keepDeferred) value = value.future;
    if (value is Future) return _resolveValue(await value, keepDeferred);
    if (value is Map) {
      return _resolveMap(value, keepDeferred: keepDeferred);
    }
    if (value is List) {
      final out = <Object?>[];
      for (final item in value) {
        out.add(await _resolveValue(item, keepDeferred));
      }
      return out;
    }
    return value;
  }

  /// Forgets cached modules (e.g. after files change while `cacheModules` is
  /// enabled).
  void clearCache() {
    _modules.clear();
    _parsed.clear();
    _stylesheets.clear();
    graph.clear();
  }

  // -------------------------------------------------------------------------
  // Specifier resolution
  // -------------------------------------------------------------------------

  /// The `.dart_tool/package_config.json` that governs [root], re-read
  /// whenever the file changes, so a later `pub get` (or an edited config) is
  /// picked up without a restart.
  ///
  /// `null` when no ancestor of [root] carries a config. That outcome is
  /// deliberately *not* remembered: the directory walk runs again on the next
  /// `package:` specifier, so installing a package also needs no restart.
  PackageConfig? get packageConfig {
    final path = _packageConfigPath;
    if (path != null) {
      final stamp = _stampOf(path);
      if (stamp != null) {
        if (stamp == _packageConfigStamp) return _packageConfig;
        final config = _readPackageConfig(File(path));
        _packageConfig = config;
        _packageConfigStamp = stamp;
        return config;
      }
      // The config disappeared (a cleaned checkout): search again.
      _packageConfig = null;
      _packageConfigPath = null;
      _packageConfigStamp = null;
    }

    PackageConfig? found;
    try {
      found = PackageConfig.find(root);
    } on FormatException catch (error) {
      throw LahgException(error.message);
    }
    if (found == null) return null;
    _packageConfig = found;
    _packageConfigPath = found.path;
    _packageConfigStamp = _stampOf(found.path);
    return found;
  }

  PackageConfig? _packageConfig;
  String? _packageConfigPath;
  DateTime? _packageConfigStamp;

  PackageConfig _readPackageConfig(File file) {
    try {
      return PackageConfig.read(file);
    } on FormatException catch (error) {
      throw LahgException(error.message);
    }
  }

  /// The absolute, normalised path [specifier] names when the module
  /// [fromPath] imports it — for tools that follow imports without running
  /// them.
  ///
  /// Throws a [LahgException] for a `package:` specifier that cannot be
  /// resolved. Whether the file exists is not checked.
  String resolveSpecifier(String fromPath, String specifier) =>
      _resolveSpecifier(fromPath, specifier);

  /// Turns [specifier] into an absolute, normalised path.
  ///
  /// The form of the specifier decides everything — nothing is guessed:
  ///
  /// * `package:<name>/<path>` — resolved through [packageConfig] against the
  ///   package's `packageUri` (usually `lib/`), and refused when the path
  ///   climbs out of it;
  /// * anything else — relative to the directory of [fromPath], exactly the
  ///   behaviour the framework has always had.
  ///
  /// [fromPath] is the importing module's path (or [root] for a snippet), so
  /// a relative import inside a package module keeps working: it is resolved
  /// against the package's own file, not against the app.
  String _resolveSpecifier(String fromPath, String specifier) {
    if (specifier.startsWith('package:')) {
      return _resolvePackageSpecifier(specifier);
    }
    final directory = fromPath.replaceAll('\\', '/');
    final lastSlash = directory.lastIndexOf('/');
    final parent = lastSlash <= 0
        ? directory
        : directory.substring(0, lastSlash);
    return normalizePath('$parent/$specifier');
  }

  /// `package:lahg_ui/button.lah` -> `<...>/packages/lahg_ui/lib/button.lah`.
  ///
  /// Guardrails, in order: the specifier must carry a name *and* a path, the
  /// package must be listed in the config, and the normalised result must
  /// stay inside the package's `packageUri` — so `package:x/../../other`
  /// can never reach a sibling directory.
  String _resolvePackageSpecifier(String specifier) {
    final rest = specifier.substring('package:'.length);
    final slash = rest.indexOf('/');
    if (slash <= 0 || slash == rest.length - 1) {
      throw LahgException(
        'invalid package specifier "$specifier" (expected package:<name>/<path>)',
      );
    }
    final name = rest.substring(0, slash);
    final inner = rest.substring(slash + 1);

    final config = packageConfig;
    if (config == null) {
      throw LahgException(
        'cannot resolve "$specifier": no package_config.json found above '
        '${_display(root.path)}',
      );
    }
    final lib = config.libDirOf(name);
    if (lib == null) {
      throw LahgException(
        'cannot resolve "$specifier": package "$name" is not listed in '
        '${_display(config.path)}',
      );
    }

    final base = normalizePath('$lib/');
    final candidate = normalizePath('$base/$inner');
    if (candidate == base || !candidate.startsWith('$base/')) {
      throw LahgException(
        'cannot resolve "$specifier": "$inner" escapes package "$name" '
        '(${_display(base)})',
      );
    }
    return candidate;
  }

  /// [path] relative to [root], so a stylesheet's key (and the comment
  /// injected above it) never carries an absolute server path.
  String _relativeToRoot(String path) {
    final rootPath = root.path.replaceAll('\\', '/');
    final normalized = path.replaceAll('\\', '/');
    if (normalized.startsWith(rootPath)) {
      return normalized
          .substring(rootPath.length)
          .replaceFirst(RegExp(r'^/'), '');
    }
    return normalized;
  }

  /// Stable, portable name for a file: relative to [root] inside the app,
  /// `package:<name>/...` inside a listed package, and the absolute path
  /// only for a file that is neither (a sibling of the app, say).
  ///
  /// Used as the CSS registry key and as the `cssPlan` entry, so the same
  /// file always replays under the same name in every render.
  String _displayPath(String path) {
    final normalized = _display(path);
    final relative = _relativeToRoot(path);
    if (relative != normalized) return relative;

    final config = packageConfig;
    if (config != null) {
      for (final entry in config.libDirs.entries) {
        final lib = normalizePath('${entry.value}/');
        if (normalized.startsWith('$lib/')) {
          return 'package:${entry.key}/${normalized.substring(lib.length + 1)}';
        }
      }
    }
    return normalized;
  }

  String _display(String path) => path.replaceAll('\\', '/');

  static String normalizePath(String path) {
    final parts = <String>[];
    for (final part in path.replaceAll('\\', '/').split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
        continue;
      }
      parts.add(part);
    }
    final prefix = path.startsWith('/') ? '/' : '';
    final joined = parts.join('/');
    if (RegExp(r'^[a-zA-Z]:').hasMatch(joined)) return joined;
    return '$prefix$joined';
  }
}

// ---------------------------------------------------------------------------
// Evaluator
// ---------------------------------------------------------------------------

class Evaluator {
  Evaluator(this.runtime);

  final LahgRuntime runtime;
  static const _noBuiltin = Object();
  static const _cssTag = CssTag();

  /// Safety net for `while (true)`-style loops in untrusted templates.
  static const _loopLimit = 1000000;

  // -------------------------------------------------------------------------
  // Statements
  // -------------------------------------------------------------------------

  /// Runs [statements] in order.
  ///
  /// Returns `null` when the last one was reached and ran to its end;
  /// anything else says which `return`, `break` or `continue` ended them, for
  /// the enclosing function or loop.
  Object? execAll(
    List<Statement> statements,
    Scope scope,
    LahgModule? module,
    RenderContext? rc,
  ) {
    for (final statement in statements) {
      try {
        final completion = exec(statement, scope, module, rc);
        if (completion != null) return completion;
      } on LahgException catch (error) {
        _locate(error, statement.span);
        rethrow;
      }
    }
    return null;
  }

  void _execModule(List<Statement> statements, LahgModule module) =>
      _finish(execAll(statements, module.scope, module, null));

  /// The value returned by a function body that ended with [completion].
  Object? _finish(Object? completion, {bool function = false}) =>
      switch (completion) {
        _Return(:final value) when function => value,
        _Return() => throw LahgException('"return" outside of a function'),
        _Break() => throw LahgException('"break" outside of a loop'),
        _Continue() => throw LahgException('"continue" outside of a loop'),
        _ => null,
      };

  /// Runs one statement; see [execAll] for the result.
  Object? exec(
    Statement statement,
    Scope scope,
    LahgModule? module,
    RenderContext? rc,
  ) {
    switch (statement) {
      case ImportStatement():
        _execImport(statement, scope, module);
      case FunctionDeclaration(:final name, :final params, :final body):
        scope.define(
          name,
          FunctionClosure(
            params: params,
            body: body,
            isExpressionBody: false,
            scope: scope,
          ),
        );
      case VariableDeclaration(:final name, :final pattern, :final initializer):
        _execDeclaration(name, pattern, initializer, scope, rc);
      case ReturnStatement(:final expression):
        return _Return(
          expression == null ? null : evalExpr(expression, scope, rc),
        );
      case IfStatement(:final condition, :final thenBranch, :final elseBranch):
        if (evalTruthy(evalExpr(condition, scope, rc))) {
          return execAll(thenBranch, scope, module, rc);
        } else if (elseBranch != null) {
          return execAll(elseBranch, scope, module, rc);
        }
      case ExpressionStatement(:final expression):
        evalExpr(expression, scope, rc);
      case BlockStatement(:final statements):
        // A block is its own scope: `let`/`const` declared inside do not
        // leak into the surrounding statements.
        return execAll(statements, Scope(scope), module, rc);
      case ExportDefaultStatement(:final expression):
        if (module == null) {
          throw LahgException('export default outside of a module');
        }
        // The parser rejects duplicates, but a module assembled from
        // somewhere else must not silently overwrite its page entry point.
        if (module.defaultName != null ||
            module.defaultExpressionValue != null) {
          throw LahgException(
            'duplicate export: "export default" already declared in this module',
          );
        }
        if (expression is IdentifierExpression) {
          module.defaultName = expression.name;
        } else {
          module.defaultExpressionValue = evalExpr(expression, scope, rc);
        }
      case ThrowStatement(:final expression):
        throw LahgException('${evalExpr(expression, scope, rc)}');
      case ForStatement(
        :final init,
        :final condition,
        :final update,
        :final body,
      ):
        return _execFor(init, condition, update, body, scope, module, rc);
      case ForInOfStatement():
        return _execForInOf(statement, scope, module, rc);
      case WhileStatement(:final condition, :final body):
        return _execWhile(condition, body, scope, module, rc, doWhile: false);
      case DoWhileStatement(:final body, :final condition):
        return _execWhile(condition, body, scope, module, rc, doWhile: true);
      case BreakStatement():
        return const _Break();
      case ContinueStatement():
        return const _Continue();
      case TryStatement():
        return _execTry(statement, scope, module, rc);
    }
    return null;
  }

  /// `const` / `let` / `var`, with and without a destructuring pattern.
  ///
  /// A `const [value, set] = useState(...)` declaration pairs the freshly
  /// created state cell with the first binding name, which is what the
  /// island payload later uses as its state key.
  void _execDeclaration(
    String? name,
    List<Binding>? pattern,
    Expression initializer,
    Scope scope,
    RenderContext? rc,
  ) {
    if (pattern == null) {
      final frame = rc?.currentFrame;
      // Reset before evaluating so only a state call made by *this*
      // initializer can claim the cell (same rule as the pattern branch).
      frame?.lastCell = null;
      final value = evalExpr(initializer, scope, rc);
      // `const count = cycle.state(0)` / `const count = useState(0)` —
      // name the cell after the variable so island state, bindings and
      // `count.set(...)` handler updates all key on `count`.
      final cell = frame?.lastCell;
      if (cell != null && name != null) {
        final oldName = cell.name;
        cell.name = name;
        if (frame != null && oldName != null && oldName != name) {
          for (final pq in frame.pendingQueries) {
            if (pq.stateKey == oldName) pq.stateKey = name;
          }
        }
      }
      scope.define(name!, value);
      return;
    }

    final frame = rc?.currentFrame;
    // Reset before evaluating so only a `useState` call made by *this*
    // initializer can claim the cell.
    frame?.lastCell = null;
    final value = evalExpr(initializer, scope, rc);
    final cell = frame?.lastCell;

    if (cell != null &&
        value is List &&
        value.isNotEmpty &&
        pattern.isNotEmpty) {
      final oldName = cell.name;
      final newName = pattern.first.name;
      cell.name = newName;
      if (frame != null && oldName != null && oldName != newName) {
        for (final pq in frame.pendingQueries) {
          if (pq.stateKey == oldName) pq.stateKey = newName;
        }
      }
    }

    for (final binding in pattern) {
      Object? extracted;
      if (value is List) {
        final index = binding.index ?? 0;
        extracted = index < value.length ? value[index] : null;
      } else if (value is Map) {
        extracted = value[binding.key ?? binding.name];
      }
      if (extracted == null && binding.defaultValue != null) {
        extracted = evalExpr(binding.defaultValue!, scope, rc);
      }
      scope.define(binding.name, extracted);
    }
  }

  Object? _execFor(
    Statement? init,
    Expression? condition,
    Expression? update,
    List<Statement> body,
    Scope scope,
    LahgModule? module,
    RenderContext? rc,
  ) {
    if (init != null) exec(init, scope, module, rc);
    var iterations = 0;
    while (condition == null || evalTruthy(evalExpr(condition, scope, rc))) {
      _countIteration(++iterations);
      final completion = execAll(body, Scope(scope), module, rc);
      if (completion is _Break) break;
      if (completion is _Return) return completion;
      // `continue` still runs the update expression.
      if (update != null) evalExpr(update, scope, rc);
    }
    return null;
  }

  Object? _execWhile(
    Expression condition,
    List<Statement> body,
    Scope scope,
    LahgModule? module,
    RenderContext? rc, {
    required bool doWhile,
  }) {
    var iterations = 0;
    while ((doWhile && iterations == 0) ||
        evalTruthy(evalExpr(condition, scope, rc))) {
      _countIteration(++iterations);
      final completion = execAll(body, Scope(scope), module, rc);
      if (completion is _Break) break;
      if (completion is _Return) return completion;
    }
    return null;
  }

  Object? _execForInOf(
    ForInOfStatement statement,
    Scope scope,
    LahgModule? module,
    RenderContext? rc,
  ) {
    final iterable = evalExpr(statement.iterable, scope, rc);
    final values = _iterate(iterable, statement.kind);
    var iterations = 0;
    for (final value in values) {
      _countIteration(++iterations);
      // Each iteration gets its own binding scope, so `const` inside the
      // body does not leak and closures capture the iteration's value.
      final iteration = statement.declaration ? Scope(scope) : scope;
      iteration.define(statement.name, value);
      final completion = execAll(statement.body, iteration, module, rc);
      if (completion is _Break) break;
      if (completion is _Return) return completion;
    }
    return null;
  }

  static void _countIteration(int iterations) {
    if (iterations > _loopLimit) {
      throw LahgException('loop exceeded $_loopLimit iterations');
    }
  }

  List<Object?> _iterate(Object? value, String kind) {
    if (kind == 'of') {
      if (value is List) return List<Object?>.of(value);
      if (value is String) return value.split('');
      if (value == null) return const <Object?>[];
      throw LahgException('for...of expects a list or string');
    }
    if (value is Map) return value.keys.map((key) => '$key').toList();
    if (value is List) {
      return [for (var i = 0; i < value.length; i++) i];
    }
    if (value is String) {
      return [for (var i = 0; i < value.length; i++) i];
    }
    if (value == null) return const <Object?>[];
    throw LahgException('for...in expects an object');
  }

  Object? _execTry(
    TryStatement statement,
    Scope scope,
    LahgModule? module,
    RenderContext? rc,
  ) {
    try {
      return execAll(statement.body, Scope(scope), module, rc);
    } on LahgException catch (error) {
      // Only a [LahgException] carries a thrown JS value; real Dart errors
      // keep propagating untouched.
      final handler = statement.catchBody;
      if (handler == null) rethrow;
      final local = Scope(scope);
      if (statement.catchParam != null) {
        local.define(statement.catchParam!, error.message);
      }
      return execAll(handler, local, module, rc);
    } finally {
      final cleanup = statement.finallyBody;
      if (cleanup != null) {
        final completion = execAll(cleanup, Scope(scope), module, rc);
        // As in JavaScript, `return` in `finally` wins over everything, a
        // pending error included.
        // ignore: control_flow_in_finally
        if (completion != null) return completion;
      }
    }
  }

  void _execImport(ImportStatement statement, Scope scope, LahgModule? module) {
    final base = module == null ? runtime.root.path : module.path;
    final resolved = runtime._resolveSpecifier(base, statement.source);
    // Remember when the imported file last changed, so editing it later
    // invalidates this module (and every module importing it).
    if (module != null) {
      module.depStamps[resolved] = runtime._stampOf(resolved) ?? DateTime(0);
      if (identical(runtime._modules[module.path], module)) {
        runtime.graph.add(module.path, resolved);
      }
    }

    if (resolved.toLowerCase().endsWith('.css')) {
      final text = runtime._stylesheet(resolved);
      if (text == null) {
        throw LahgException(
          'stylesheet not found: ${runtime._displayPath(resolved)}',
        );
      }
      // The registry key doubles as the comment above the rules, so it is a
      // path relative to the root (or a `package:` name) — never an absolute
      // server path.
      final display = runtime._displayPath(resolved);
      module?.cssPlan.add(('file', display));
      runtime.css.registerFile(text, path: display);
      return;
    }

    final imported = runtime.loadModule(resolved);
    // The importer replays the whole import closure's CSS, so the imported
    // plan is flattened into it in execution order.
    if (!identical(imported, module)) {
      module?.cssPlan.addAll(imported.cssPlan);
    }
    final defaultName = statement.defaultName;
    if (defaultName != null) {
      scope.define(defaultName, imported.defaultExport);
    }
    statement.named.forEach((local, exported) {
      if (!imported.scope.contains(exported)) {
        throw LahgException(
          'module ${runtime._displayPath(resolved)} has no export "$exported"',
        );
      }
      scope.define(local, imported.scope.lookup(exported));
    });
  }

  // -------------------------------------------------------------------------
  // Expressions
  // -------------------------------------------------------------------------

  Object? evalExpr(Expression expression, Scope scope, [RenderContext? rc]) {
    if (expression is LiteralExpression) return expression.value;
    try {
      return _evalExpr(expression, scope, rc);
    } catch (error) {
      _locate(error, expression.span);
      rethrow;
    }
  }

  Object? _evalExpr(Expression expression, Scope scope, RenderContext? rc) {
    switch (expression) {
      case LiteralExpression(:final value):
        return value;
      case IdentifierExpression(:final name):
        return _lookup(name, scope, rc);
      case MemberExpression(
        :final object,
        :final property,
        :final computed,
        :final optional,
      ):
        final target = evalExpr(object, scope, rc);
        // `a?.b` short-circuits: the property is not even read when `a` is
        // null/undefined.
        if (optional && target == null) return null;
        final key = computed
            ? evalExpr(property, scope, rc)
            : (property as LiteralExpression).value;
        return _member(target, key);
      case CallExpression():
        return _evalCall(expression, scope, rc);
      case AssignmentExpression(:final target, :final operator, :final value):
        return _assign(target, operator, evalExpr(value, scope, rc), scope, rc);
      case UpdateExpression(:final target, :final operator, :final prefix):
        return _update(target, operator, prefix, scope, rc);
      case SpreadExpression(:final target):
        // Only valid inside a literal or argument list (handled there);
        // evaluating it standalone yields the underlying value.
        return evalExpr(target, scope, rc);
      case BinaryExpression(:final operator, :final left, :final right):
        return binaryOperation(
          operator,
          evalExpr(left, scope, rc),
          evalExpr(right, scope, rc),
        );
      case LogicalExpression(:final operator, :final left, :final right):
        final l = evalExpr(left, scope, rc);
        return switch (operator) {
          '&&' => evalTruthy(l) ? evalExpr(right, scope, rc) : l,
          '||' => evalTruthy(l) ? l : evalExpr(right, scope, rc),
          _ => l == null ? evalExpr(right, scope, rc) : l,
        };
      case UnaryExpression(:final operator, :final operand):
        return _unary(operator, evalExpr(operand, scope, rc));
      case ConditionalExpression(
        :final condition,
        :final consequent,
        :final alternate,
      ):
        return evalTruthy(evalExpr(condition, scope, rc))
            ? evalExpr(consequent, scope, rc)
            : evalExpr(alternate, scope, rc);
      case ObjectExpression(:final properties):
        final map = <String, Object?>{};
        properties.forEach((key, value) {
          map[key] = evalExpr(value, scope, rc);
        });
        return map;
      case ObjectWithSpreads(:final object, :final spreads):
        final map = <String, Object?>{};
        for (final spread in spreads) {
          final value = evalExpr(spread, scope, rc);
          if (value is Map) {
            value.forEach((key, entry) => map['$key'] = entry);
          }
        }
        object.properties.forEach((key, value) {
          map[key] = evalExpr(value, scope, rc);
        });
        return map;
      case ArrayExpression(:final elements):
        return _evalArguments(elements, scope, rc);
      case ArrowFunctionExpression():
        return FunctionClosure(
          params: expression.params,
          body: expression.body,
          isExpressionBody: expression.isExpressionBody,
          scope: scope,
        );
      case TemplateExpression(:final parts):
        final buffer = StringBuffer();
        for (final part in parts) {
          buffer.write(
            part is String ? part : evalExpr(part as Expression, scope, rc),
          );
        }
        return buffer.toString();
      case JsxExpression(:final element):
        return BoundJsx(element, scope);
    }
  }

  Object? _lookup(String name, Scope scope, RenderContext? rc) {
    final found = scope._find(name, _noBuiltin);
    if (!identical(found, _noBuiltin)) return found;
    // The render's globals reach every scope, including component bodies
    // whose closure chain stops at the (cached) module scope.
    final globals = rc?.globals;
    if (globals != null && globals.containsKey(name)) return globals[name];
    switch (name) {
      case 'css':
        return _cssTag;
      case 'asset':
        final LahgFunction asset = (List<Object?> args) {
          final url = args.isEmpty ? null : args.first;
          if (url is String) return runtime.assets.urlOf(url);
          throw LahgException('asset() expects the URL of a file');
        };
        return asset;
      case 'NaN':
        return double.nan;
      case 'Infinity':
        return double.infinity;
      case 'undefined':
        return null;
      case 'createContext':
        final LahgFunction createContext = (List<Object?> args) =>
            Context(args.isNotEmpty ? args.first : null);
        return createContext;
      case 'useState':
      case 'useReducer':
      case 'useRef':
      case 'useEffect':
      case 'useLayoutEffect':
      case 'useInsertionEffect':
      case 'useMemo':
      case 'useCallback':
      case 'useId':
      case 'useContext':
      case 'useDebugValue':
      case 'useDeferredValue':
      case 'useTransition':
        if (rc == null) {
          throw LahgException('$name can only be called during a render');
        }
        return _hook(name, scope, rc);
    }
    throw LahgException('undefined variable "$name"');
  }

  // -------------------------------------------------------------------------
  // Assignment and update
  // -------------------------------------------------------------------------

  Object? _assign(
    Expression target,
    String operator,
    Object? value,
    Scope scope,
    RenderContext? rc,
  ) {
    if (target is IdentifierExpression) {
      final current = scope.contains(target.name)
          ? scope.lookup(target.name)
          : _lookup(target.name, scope, rc);
      final next = _assignValue(current, operator, value);
      scope.assign(target.name, next);
      _syncState(rc, target.name, next);
      return next;
    }
    if (target is MemberExpression) {
      final object = evalExpr(target.object, scope, rc);
      final key = target.computed
          ? evalExpr(target.property, scope, rc)
          : (target.property as LiteralExpression).value;
      if (object == null) {
        throw LahgException('cannot set a property of null');
      }
      if (object is Map) {
        final current = object['$key'];
        final next = _assignValue(current, operator, value);
        object['$key'] = next;
        return next;
      }
      if (object is List) {
        final index = _indexOf(object.length, key);
        if (index == null) {
          throw LahgException('invalid list index "$key"');
        }
        final current = index < object.length ? object[index] : null;
        final next = _assignValue(current, operator, value);
        while (object.length <= index) {
          object.add(null);
        }
        object[index] = next;
        return next;
      }
      throw LahgException(
        'cannot assign to a property of ${object.runtimeType}',
      );
    }
    throw LahgException('invalid assignment target');
  }

  Object? _assignValue(Object? current, String operator, Object? value) {
    switch (operator) {
      case '=':
        return value;
      case '&&=':
        return evalTruthy(current) ? value : current;
      case '||=':
        return evalTruthy(current) ? current : value;
      case '??=':
        return current ?? value;
    }
    return binaryOperation(
      operator.substring(0, operator.length - 1),
      current,
      value,
    );
  }

  Object? _update(
    Expression target,
    String operator,
    bool prefix,
    Scope scope,
    RenderContext? rc,
  ) {
    final delta = operator == '++' ? 1 : -1;
    if (target is IdentifierExpression) {
      final current = scope.contains(target.name)
          ? scope.lookup(target.name)
          : _lookup(target.name, scope, rc);
      final after = toNumber(current) + delta;
      scope.assign(target.name, after);
      _syncState(rc, target.name, after);
      return prefix ? after : toNumber(current);
    }
    if (target is MemberExpression) {
      final object = evalExpr(target.object, scope, rc);
      final key = target.computed
          ? evalExpr(target.property, scope, rc)
          : (target.property as LiteralExpression).value;
      if (object is Map) {
        final after = toNumber(object['$key']) + delta;
        object['$key'] = after;
        return prefix ? after : toNumber(object['$key']) - delta;
      }
      if (object is List) {
        final index = _indexOf(object.length, key);
        if (index == null || index >= object.length) {
          throw LahgException('invalid list index "$key"');
        }
        final after = toNumber(object[index]) + delta;
        object[index] = after;
        return prefix ? after : after - delta;
      }
      throw LahgException('cannot update a property of ${object.runtimeType}');
    }
    throw LahgException('invalid ${operator} target');
  }

  int? _indexOf(int length, Object? key) {
    if (key is num) {
      final index = key.toInt();
      return index >= 0 ? index : null;
    }
    return int.tryParse('$key');
  }

  /// Writes an assignment back into the state cell it names, so island
  /// payloads and the rendered markup never disagree.
  void _syncState(RenderContext? rc, String name, Object? value) {
    final frame = rc?.currentFrame;
    if (frame == null) return;
    for (final cell in frame.cells) {
      if (cell.name == name || cell.slot == name) {
        cell.value = value;
        return;
      }
    }
  }

  // -------------------------------------------------------------------------
  // Calls
  // -------------------------------------------------------------------------

  Object? _evalCall(CallExpression expression, Scope scope, RenderContext? rc) {
    final callee = expression.callee;
    if (callee is MemberExpression) {
      final target = evalExpr(callee.object, scope, rc);
      // `a?.b()` — nothing happens when `a` is null.
      if (callee.optional && target == null) return null;
      final key = callee.computed
          ? evalExpr(callee.property, scope, rc)
          : (callee.property as LiteralExpression).value;
      final args = _evalArguments(expression.arguments, scope, rc);
      final builtin = _listBuiltin(target, key, args, scope, rc);
      if (builtin != _noBuiltin) return builtin;
      final stringBuiltin = _stringBuiltin(target, key, args);
      if (stringBuiltin != _noBuiltin) return stringBuiltin;
      return callTarget(_member(target, key), args, scope, rc);
    }

    final fn = evalExpr(callee, scope, rc);
    if (expression.optional && fn == null) return null;
    return callTarget(
      fn,
      _evalArguments(expression.arguments, scope, rc),
      scope,
      rc,
    );
  }

  /// Evaluates an argument/element list, expanding `...spread` entries.
  List<Object?> _evalArguments(
    List<Expression> arguments,
    Scope scope,
    RenderContext? rc,
  ) {
    final args = <Object?>[];
    for (final argument in arguments) {
      if (argument is SpreadExpression) {
        final spread = evalExpr(argument.target, scope, rc);
        if (spread is List) {
          args.addAll(spread);
        } else if (spread != null) {
          args.add(spread);
        }
        continue;
      }
      args.add(evalExpr(argument, scope, rc));
    }
    return args;
  }

  /// Invokes any callable value: closures, native [LahgFunction]s, the `css`
  /// tag and plain Dart `Function`s taking a single `List<Object?>`.
  Object? callTarget(
    Object? target,
    List<Object?> args,
    Scope scope,
    RenderContext? rc,
  ) {
    if (target is FunctionClosure) return _callClosure(target, args, rc);
    if (target is CssTag) {
      final source = args.isNotEmpty ? '${args.first}' : '';
      // Sources seen while a module is being evaluated belong to that
      // module's CSS plan so isolated renders can replay them.
      runtime._evaluatingModule?.cssPlan.add(('source', source));
      final sink = rc?.css ?? runtime.css;
      return sink.register(source);
    }
    if (target is LahgFunction) return target(args);
    if (target is Function) {
      // Plain Dart function: called with the arguments list.
      return Function.apply(target, [args]);
    }
    throw LahgException('value is not callable: ${target.runtimeType}');
  }

  Object? _callClosure(
    FunctionClosure closure,
    List<Object?> args,
    RenderContext? rc,
  ) {
    final local = Scope(closure.scope);
    for (final param in closure.params) {
      Object? raw;
      if (param.rest) {
        raw = param.argIndex < args.length
            ? List<Object?>.of(args.sublist(param.argIndex))
            : <Object?>[];
      } else {
        raw = param.argIndex < args.length ? args[param.argIndex] : null;
        if (raw == null && param.defaultValue != null) {
          raw = evalExpr(param.defaultValue!, local, rc);
        }
        if (param.destructured) {
          raw = raw is Map ? raw[param.name] : null;
        }
      }
      local.define(param.name, raw);
    }
    if (closure.isExpressionBody) {
      return evalExpr(closure.body as Expression, local, rc);
    }
    return _finish(
      execAll(closure.body as List<Statement>, local, null, rc),
      function: true,
    );
  }

  // -------------------------------------------------------------------------
  // Hooks (`useState`, `useRef`, `useEffect`, `useMemo`, `useId`,
  // `useContext`) — resolved from the render context, never from scope.
  // -------------------------------------------------------------------------

  Object? _hook(String name, Scope scope, RenderContext rc) {
    switch (name) {
      case 'useState':
        final LahgFunction useState = (List<Object?> args) =>
            _useState(args, rc);
        return useState;
      case 'useReducer':
        final LahgFunction useReducer = (List<Object?> args) =>
            _useReducer(args, scope, rc);
        return useReducer;
      case 'useRef':
        final LahgFunction useRef = (List<Object?> args) => _useRef(args, rc);
        return useRef;
      case 'useMemo':
        final LahgFunction useMemo = (List<Object?> args) =>
            _useMemo(args, scope, rc);
        return useMemo;
      case 'useCallback':
        final LahgFunction useCallback = (List<Object?> args) =>
            _useCallback(args, rc);
        return useCallback;
      case 'useEffect':
      case 'useLayoutEffect':
      case 'useInsertionEffect':
        final LahgFunction useEffect = (List<Object?> args) =>
            _useEffect(args, scope, rc);
        return useEffect;
      case 'useId':
        final LahgFunction useId = (List<Object?> args) => rc.nextId();
        return useId;
      case 'useContext':
        final LahgFunction useContext = (List<Object?> args) =>
            _useContext(args, rc);
        return useContext;
      case 'useDebugValue':
        return (List<Object?> args) => null;
      case 'useDeferredValue':
        return (List<Object?> args) => args.isNotEmpty ? args.first : null;
      case 'useTransition':
        return (List<Object?> args) => <Object?>[
          false,
          (List<Object?> cbArgs) {
            final cb = cbArgs.isNotEmpty ? cbArgs.first : null;
            if (cb != null) return callTarget(cb, const <Object?>[], scope, rc);
            return null;
          },
        ];
    }
    throw LahgException('unknown hook "$name"');
  }

  InstanceFrame _frameOf(String hook, RenderContext rc) {
    final frame = rc.currentFrame;
    if (frame == null) {
      throw LahgException('$hook must be called inside a component');
    }
    return frame;
  }

  Object? _useState(List<Object?> args, RenderContext rc) {
    final frame = _frameOf('useState', rc);
    final initial = args.isNotEmpty ? args.first : null;
    final cell = StateCell(slot: frame.nextSlot(), initial: initial);
    frame.cells.add(cell);
    frame.lastCell = cell;

    Object? setter(List<Object?> values) {
      cell.value = values.isNotEmpty ? values.first : null;
      return null;
    }

    frame.lastSetter = setter;
    frame.setters.add((setter, cell));
    return <Object?>[cell.value, setter];
  }

  Object? _useRef(List<Object?> args, RenderContext rc) {
    final frame = _frameOf('useRef', rc);
    final slot = frame.nextSlot();
    final existing = frame.slots[slot];
    if (existing != null) return existing.value;
    final ref = <String, Object?>{
      'current': args.isNotEmpty ? args.first : null,
    };
    frame.slots[slot] = HookSlot(null, ref);
    return ref;
  }

  Object? _useMemo(List<Object?> args, Scope scope, RenderContext rc) {
    final frame = _frameOf('useMemo', rc);
    final slot = frame.nextSlot();
    final fn = args.isNotEmpty ? args.first : null;
    final deps = args.length > 1 && args[1] is List ? args[1] as List : null;
    final existing = frame.slots[slot];
    if (existing != null && existing.deps != null && deps != null) {
      if (_depsEqual(existing.deps!, deps)) return existing.value;
    }
    final value = callTarget(fn, const <Object?>[], scope, rc);
    frame.slots[slot] = HookSlot(deps, value);
    return value;
  }

  Object? _useCallback(List<Object?> args, RenderContext rc) {
    final frame = _frameOf('useCallback', rc);
    final slot = frame.nextSlot();
    final fn = args.isNotEmpty ? args.first : null;
    final deps = args.length > 1 && args[1] is List ? args[1] as List : null;
    final existing = frame.slots[slot];
    if (existing != null && existing.deps != null && deps != null) {
      if (_depsEqual(existing.deps!, deps)) return existing.value;
    }
    frame.slots[slot] = HookSlot(deps, fn);
    return fn;
  }

  Object? _useReducer(List<Object?> args, Scope scope, RenderContext rc) {
    final frame = _frameOf('useReducer', rc);
    final reducer = args.isNotEmpty ? args.first : null;
    final initialArg = args.length > 1 ? args[1] : null;
    final init = args.length > 2 ? args[2] : null;
    final initial = init != null
        ? callTarget(init, <Object?>[initialArg], scope, rc)
        : initialArg;
    final cell = StateCell(slot: frame.nextSlot(), initial: initial);
    frame.cells.add(cell);
    frame.lastCell = cell;

    Object? dispatch(List<Object?> values) {
      final action = values.isNotEmpty ? values.first : null;
      cell.value = callTarget(
        reducer,
        <Object?>[cell.value, action],
        scope,
        rc,
      );
      return null;
    }

    frame.lastSetter = dispatch;
    frame.setters.add((dispatch, cell));
    return <Object?>[cell.value, dispatch];
  }

  Object? _useEffect(List<Object?> args, Scope scope, RenderContext rc) {
    final frame = _frameOf('useEffect', rc);
    final slot = frame.nextSlot();
    final fn = args.isNotEmpty ? args.first : null;
    final deps = args.length > 1 && args[1] is List ? args[1] as List : null;
    final existing = frame.slots[slot];
    if (existing != null && existing.deps != null && deps != null) {
      if (_depsEqual(existing.deps!, deps)) return null;
    }
    frame.slots[slot] = HookSlot(deps, null);
    if (fn != null) rc.addEffect(fn, scope);
    return null;
  }

  Object? _useContext(List<Object?> args, RenderContext rc) {
    final context = args.isNotEmpty ? args.first : null;
    if (context is! Context) {
      throw LahgException(
        'useContext expects a context created by createContext',
      );
    }
    return rc.readProvider(context);
  }

  bool _depsEqual(List<Object?> previous, List<Object?> next) {
    if (previous.length != next.length) return false;
    for (var i = 0; i < previous.length; i++) {
      if (previous[i] != next[i]) return false;
    }
    return true;
  }

  Object? _listBuiltin(
    Object? target,
    Object? key,
    List<Object?> args,
    Scope scope,
    RenderContext? rc,
  ) {
    if (target is! List) return _noBuiltin;
    final name = '$key';
    switch (name) {
      case 'map':
        final fn = args.isNotEmpty ? args.first : null;
        return [
          for (var i = 0; i < target.length; i++)
            callTarget(fn, [target[i], i], scope, rc),
        ];
      case 'filter':
        final fn = args.isNotEmpty ? args.first : null;
        return [
          for (var i = 0; i < target.length; i++)
            if (evalTruthy(callTarget(fn, [target[i], i], scope, rc)))
              target[i],
        ];
      case 'forEach':
        final fn = args.isNotEmpty ? args.first : null;
        for (var i = 0; i < target.length; i++) {
          callTarget(fn, [target[i], i], scope, rc);
        }
        return null;
      case 'join':
        final separator = args.isNotEmpty ? '${args.first}' : ',';
        return target.map((item) => '${item ?? ''}').join(separator);
      case 'includes':
        return target.contains(args.isNotEmpty ? args.first : null);
      case 'indexOf':
        return target.indexOf(args.isNotEmpty ? args.first : null);
      case 'slice':
        final start = args.isNotEmpty && args.first is num
            ? (args.first as num).toInt()
            : 0;
        final end = args.length > 1 && args[1] is num
            ? (args[1] as num).toInt()
            : target.length;
        final s = _clamp(
          start < 0 ? target.length + start : start,
          0,
          target.length,
        );
        final e = _clamp(end < 0 ? target.length + end : end, 0, target.length);
        return s <= e ? target.sublist(s, e) : <Object?>[];
      case 'reverse':
        return target.reversed.toList();
      case 'some':
        final fn = args.isNotEmpty ? args.first : null;
        return target.any(
          (item) => evalTruthy(callTarget(fn, [item], scope, rc)),
        );
      case 'every':
        final fn = args.isNotEmpty ? args.first : null;
        return target.every(
          (item) => evalTruthy(callTarget(fn, [item], scope, rc)),
        );
      case 'reduce':
        final fn = args.isNotEmpty ? args.first : null;
        var acc = args.length > 1 ? args[1] : null;
        var started = args.length > 1;
        for (final item in target) {
          if (!started) {
            acc = item;
            started = true;
            continue;
          }
          acc = callTarget(fn, [acc, item], scope, rc);
        }
        return acc;
      case 'concat':
        final result = List<Object?>.from(target);
        for (final arg in args) {
          if (arg is List) {
            result.addAll(arg);
          } else {
            result.add(arg);
          }
        }
        return result;
      case 'fill':
        return List<Object?>.filled(
          target.length,
          args.isNotEmpty ? args.first : null,
        );
      case 'at':
        final index = args.isNotEmpty && args.first is num
            ? (args.first as num).toInt()
            : 0;
        final real = index < 0 ? target.length + index : index;
        return (real >= 0 && real < target.length) ? target[real] : null;
    }
    return _noBuiltin;
  }

  Object? _stringBuiltin(Object? target, Object? key, List<Object?> args) {
    if (target is! String) return _noBuiltin;
    final name = '$key';
    String arg(int i, [String fallback = '']) =>
        i < args.length && args[i] != null ? '${args[i]}' : fallback;
    switch (name) {
      case 'toUpperCase':
        return target.toUpperCase();
      case 'toLowerCase':
        return target.toLowerCase();
      case 'trim':
        return target.trim();
      case 'trimStart':
        return target.trimLeft();
      case 'trimEnd':
        return target.trimRight();
      case 'split':
        return target.split(arg(0));
      case 'replace':
        return target.replaceFirst(arg(0), arg(1));
      case 'replaceAll':
        return target.replaceAll(arg(0), arg(1));
      case 'contains':
        return target.contains(arg(0));
      case 'startsWith':
        return target.startsWith(arg(0));
      case 'endsWith':
        return target.endsWith(arg(0));
      case 'indexOf':
        return target.indexOf(arg(0));
      case 'substring':
        final start = args.isNotEmpty && args.first is num
            ? (args.first as num).toInt()
            : 0;
        final end = args.length > 1 && args[1] is num
            ? (args[1] as num).toInt()
            : target.length;
        final s = _clamp(start, 0, target.length);
        final e = _clamp(end, 0, target.length);
        return s <= e ? target.substring(s, e) : target.substring(s);
      case 'padStart':
        return target.padLeft(
          args.isNotEmpty && args.first is num
              ? (args.first as num).toInt()
              : 0,
          arg(1, ' '),
        );
      case 'padEnd':
        return target.padRight(
          args.isNotEmpty && args.first is num
              ? (args.first as num).toInt()
              : 0,
          arg(1, ' '),
        );
      case 'repeat':
        final count = args.isNotEmpty && args.first is num
            ? (args.first as num).toInt()
            : 0;
        final buffer = StringBuffer();
        for (var i = 0; i < count; i++) {
          buffer.write(target);
        }
        return buffer.toString();
      case 'charAt':
        final index = args.isNotEmpty && args.first is num
            ? (args.first as num).toInt()
            : 0;
        return (index >= 0 && index < target.length) ? target[index] : '';
      case 'toString':
        return target;
    }
    return _noBuiltin;
  }

  // -------------------------------------------------------------------------
  // Operators and members
  // -------------------------------------------------------------------------

  bool evalTruthy(Object? value) => isTruthy(value);

  Object? _unary(String operator, Object? operand) =>
      operator == 'typeof' && isCallable(operand)
      ? 'function'
      : unaryOperation(operator, operand);

  Object? _member(Object? object, Object? key) {
    if (object == null) return null;
    if (object is Map) return object['$key'];
    if (object is List) {
      if (key == 'length') return object.length;
      if (key is num) {
        final index = key.toInt();
        return index >= 0 && index < object.length ? object[index] : null;
      }
      final parsed = int.tryParse('$key');
      if (parsed != null) {
        return parsed >= 0 && parsed < object.length ? object[parsed] : null;
      }
      return null;
    }
    if (object is String) {
      if (key == 'length') return object.length;
      final parsed = int.tryParse('$key');
      if (parsed != null) {
        return parsed >= 0 && parsed < object.length ? object[parsed] : null;
      }
      return null;
    }
    if (object is FunctionClosure) return null;
    if (object is Deferred) {
      throw LahgException(
        '"$key" of a value that is not there yet: show it with '
        '<Await value={…}>{(value) => …}</Await>',
      );
    }
    if (object is UICycle) return _cycleMember(object, '$key');
    if (object is CycleState) return _cycleStateMember(object, '$key');
    if (object is CycleQuery) return _cycleQueryMember(object, '$key');
    if (object is CycleServiceStub)
      return _cycleServiceStubMember(object, '$key');
    return null;
  }

  /// Methods and properties exposed on `cycle` in JSX.
  Object? _cycleMember(UICycle cycle, String key) {
    switch (key) {
      case 'state':
        return (List<Object?> args) => cycle.state(
          args.isNotEmpty ? args.first : null,
          key: args.length > 1 && args[1] is Map
              ? (args[1] as Map)['key'] as String?
              : null,
        );
      case 'effect':
        return (List<Object?> args) => cycle.effect(
          args.isNotEmpty ? args.first : null,
          args.length > 1 && args[1] is List ? args[1] as List : null,
        );
      case 'cleanup':
        return (List<Object?> args) =>
            cycle.cleanup(args.isNotEmpty ? args.first : null);
      case 'memo':
        return (List<Object?> args) => cycle.memo(
          args.isNotEmpty ? args.first : null,
          args.length > 1 && args[1] is List ? args[1] as List : null,
        );
      case 'ref':
        return (List<Object?> args) =>
            cycle.ref(args.isNotEmpty ? args.first : null);
      case 'query':
        return (List<Object?> args) => cycle.query(
          args.isNotEmpty ? args.first : null,
          args.length > 1 && args[1] is List ? args[1] as List : null,
        );
      case 'id':
        return (List<Object?> args) => cycle.id();
      case 'service':
        return (List<Object?> args) =>
            cycle.service(args.isNotEmpty ? '${args[0]}' : '');
      default:
        return null;
    }
  }

  /// Methods and properties exposed on a `CycleServiceStub`.
  Object? _cycleServiceStubMember(CycleServiceStub stub, String key) {
    switch (key) {
      case 'name':
        return stub.name;
      case 'call':
        return (List<Object?> args) => stub.call(
          args.isNotEmpty ? '${args[0]}' : '',
          args.length > 1 && args[1] is Map
              ? (args[1] as Map).map((k, v) => MapEntry('$k', v))
              : <String, Object?>{},
        );
      default:
        return null;
    }
  }

  /// Methods and properties exposed on a `CycleState`.
  Object? _cycleStateMember(CycleState state, String key) {
    switch (key) {
      case 'value':
        return state.value;
      case 'set':
        return (List<Object?> args) =>
            state.set(args.isNotEmpty ? args.first : null);
      case 'update':
        return (List<Object?> args) =>
            state.update(args.isNotEmpty ? args.first : null);
      case 'key':
        return state.key;
      default:
        return null;
    }
  }

  /// Methods and properties exposed on a `CycleQuery`.
  Object? _cycleQueryMember(CycleQuery query, String key) {
    switch (key) {
      case 'status':
        return query.status;
      case 'data':
        return query.data;
      case 'error':
        return query.error;
      case 'isIdle':
        return query.isIdle;
      case 'isBusy':
        return query.isBusy;
      case 'isSuccess':
        return query.isSuccess;
      case 'isError':
        return query.isError;
      default:
        return null;
    }
  }

  // -------------------------------------------------------------------------
  // JSX rendering
  //
  // One renderer writes into a sink. It works synchronously as long as it can
  // and returns a Future only where it met one, so a page without
  // asynchronous values costs no event loop turns — the `...Async` methods
  // differ from the others only in accepting Futures at all.
  // -------------------------------------------------------------------------

  String renderValue(Object? value, Scope scope, [RenderContext? rc]) =>
      _collect((pass) => _value(value, scope, pass, pass.out), rc);

  String renderNode(JsxNode node, Scope scope, [RenderContext? rc]) =>
      _collect((pass) => _node(node, scope, pass, pass.out), rc);

  /// Renders the value a callable export produced, opening an island when
  /// the call used `useState`.
  String renderRoot(
    Object? target,
    List<Object?> args,
    Scope scope,
    RenderContext rc, {
    String name = 'App',
  }) => _collect(
    (pass) => _component(target, args, name, scope, pass, pass.out),
    rc,
  );

  /// [renderValue], awaiting every [Future] it meets.
  Future<String> renderValueAsync(
    Object? value,
    Scope scope, [
    RenderContext? rc,
    Future<void> Function(String html)? flush,
  ]) =>
      _collectAsync((pass) => _value(value, scope, pass, pass.out), rc, flush);

  /// [renderNode], awaiting every [Future] it meets.
  Future<String> renderNodeAsync(
    JsxNode node,
    Scope scope, [
    RenderContext? rc,
  ]) => _collectAsync((pass) => _node(node, scope, pass, pass.out), rc);

  /// [renderRoot], awaiting every [Future] it meets. What was rendered
  /// before one goes to [flush] first, when given.
  Future<String> renderRootAsync(
    Object? target,
    List<Object?> args,
    Scope scope,
    RenderContext rc, {
    String name = 'App',
    Future<void> Function(String html)? flush,
  }) => _collectAsync(
    (pass) => _component(target, args, name, scope, pass, pass.out),
    rc,
    flush,
  );

  static String _collect(
    FutureOr<void> Function(_Pass pass) body,
    RenderContext? rc,
  ) {
    final out = StringBuffer();
    body(_Pass(rc, out, isAsync: false));
    return out.toString();
  }

  static Future<String> _collectAsync(
    FutureOr<void> Function(_Pass pass) body,
    RenderContext? rc, [
    Future<void> Function(String html)? flush,
  ]) async {
    final out = StringBuffer();
    final pass = _Pass(
      rc,
      out,
      isAsync: true,
      flush: flush == null
          ? null
          : () {
              final html = out.toString();
              out.clear();
              return flush(html);
            },
    );
    await body(pass);
    return out.toString();
  }

  FutureOr<void> _value(
    Object? value,
    Scope scope,
    _Pass pass,
    StringSink out,
  ) {
    if (value == null || value is bool) return null;
    if (value is String) {
      out.write(escapeHtml(value));
      return null;
    }
    if (value is Deferred) value = value.future;
    if (value is Future) {
      _requireAsync(pass);
      return _awaited(value, scope, pass, out);
    }
    if (value is BoundJsx) return _node(value.node, value.scope, pass, out);
    if (value is JsxNode) return _node(value, scope, pass, out);
    if (value is ChildrenValue) {
      return _nodes(value.children, value.scope, pass, out);
    }
    if (value is List) {
      return _sequence(value, (item) => _value(item, scope, pass, out));
    }
    // Numbers stringify like JavaScript: integral doubles print without the
    // trailing `.0` (`5 - 3` renders `2`, not `2.0`).
    out.write(escapeHtml(stringify(value)));
  }

  Future<void> _awaited(
    Future<Object?> value,
    Scope scope,
    _Pass pass,
    StringSink out,
  ) async {
    // Without a turn of the event loop in between, or a failure of [value]
    // would go unnoticed for that long.
    if (pass.beforeWait(value, out) case final sent?) await sent;
    return _value(await value, scope, pass, out);
  }

  static void _requireAsync(_Pass pass) {
    if (pass.isAsync) return;
    throw LahgException(
      'async value reached the synchronous renderer: '
      'use renderModuleAsync or renderJsxAsync',
    );
  }

  /// `<Await value={…} error={…}>{(value) => …}</Await>`: shows a value once
  /// it is there, or `error` — when there is one — if it fails.
  FutureOr<void> _await(
    JsxElementNode node,
    Scope scope,
    _Pass pass,
    StringSink out,
  ) {
    final rc = pass.rc;
    final props = collectProps(node.attributes, scope, rc);
    final children = [
      for (final child in node.children)
        if (child is! JsxTextNode || child.text.trim().isNotEmpty) child,
    ];
    final show = switch (children) {
      [JsxExpressionContainerNode(:final expression?, spread: false)] =>
        evalExpr(expression, scope, rc),
      _ => null,
    };
    if (!isCallable(show)) {
      throw LahgException(
        '<Await> needs one function as its child: '
        '<Await value={notes}>{(notes) => …}</Await>',
      );
    }
    FutureOr<void> render(Object? value) =>
        _value(callTarget(show, [value], scope, rc), scope, pass, out);

    var value = props['value'];
    if (value is Deferred) value = value.future;
    if (value is! Future) return render(value);
    _requireAsync(pass);
    final future = value;
    return () async {
      if (pass.beforeWait(future, out) case final sent?) await sent;
      final Object? result;
      try {
        result = await future;
      } catch (error) {
        if (!props.containsKey('error')) rethrow;
        rc?.warn('<Await> shows its error: $error');
        return _value(props['error'], scope, pass, out);
      }
      await render(result);
    }();
  }

  FutureOr<void> _nodes(
    List<JsxNode> nodes,
    Scope scope,
    _Pass pass,
    StringSink out,
  ) => _sequence(nodes, (node) => _node(node, scope, pass, out));

  FutureOr<void> _node(JsxNode node, Scope scope, _Pass pass, StringSink out) {
    switch (node) {
      case JsxTextNode(:final text):
        out.write(escapeHtml(text));
      case JsxStaticNode(:final html):
        out.write(html);
      case JsxExpressionContainerNode(:final expression, :final spread):
        if (expression == null || spread) return null;
        final value = evalExpr(expression, scope, pass.rc);
        if (value == null || value is bool) return null;
        return _located(
          expression.span ?? node.span,
          () => _value(value, scope, pass, out),
        );
      case JsxFragmentNode(:final children):
        return _nodes(children, scope, pass, out);
      case JsxElementNode():
        return _located(
          node.nameSpan ?? node.span,
          () => _element(node, scope, pass, out),
        );
    }
  }

  // Control flow over steps that may or may not be asynchronous.

  /// Runs [step] for each of [items], one after the other.
  static FutureOr<void> _sequence<T>(
    Iterable<T> items,
    FutureOr<void> Function(T item) step,
  ) {
    final iterator = items.iterator;
    while (iterator.moveNext()) {
      final result = step(iterator.current);
      if (result is Future<void>) return _resume(result, iterator, step);
    }
  }

  static Future<void> _resume<T>(
    Future<void> pending,
    Iterator<T> rest,
    FutureOr<void> Function(T item) step,
  ) async {
    await pending;
    while (rest.moveNext()) {
      final result = step(rest.current);
      if (result is Future<void>) await result;
    }
  }

  /// [next] once [first] is done.
  static FutureOr<void> _then(
    FutureOr<void> first,
    FutureOr<void> Function() next,
  ) => first is Future<void> ? first.then((_) => next()) : next();

  /// Runs [cleanup] when [body] is done, or failed.
  static FutureOr<void> _finally(
    FutureOr<void> Function() body,
    void Function() cleanup,
  ) {
    final FutureOr<void> result;
    try {
      result = body();
    } catch (_) {
      cleanup();
      rethrow;
    }
    if (result is Future<void>) return result.whenComplete(cleanup);
    cleanup();
  }

  /// Runs [onError] in place of whatever [body] fails with.
  static FutureOr<void> _recover(
    FutureOr<void> Function() body,
    FutureOr<void> Function() onError,
  ) {
    final FutureOr<void> result;
    try {
      result = body();
    } catch (_) {
      return onError();
    }
    if (result is! Future<void>) return null;
    return result.then<void>((_) {}, onError: (Object _) => onError());
  }

  /// Records [span] as the origin of an error in [body].
  static FutureOr<void> _located(
    SourceSpan? span,
    FutureOr<void> Function() body,
  ) {
    final FutureOr<void> result;
    try {
      result = body();
    } catch (error) {
      _locate(error, span);
      rethrow;
    }
    return result is Future<void> ? _locatedLater(span, result) : null;
  }

  static Future<void> _locatedLater(
    SourceSpan? span,
    Future<void> result,
  ) async {
    try {
      await result;
    } catch (error) {
      _locate(error, span);
      rethrow;
    }
  }

  /// Whether [value] renders exactly one host element — the shape that lets
  /// an island decorate that element instead of wrapping it in a `<div>`.
  bool isSingleElement(Object? value) {
    if (value is BoundJsx) return value.node is JsxElementNode;
    if (value is JsxElementNode) return true;
    if (value is ChildrenValue) {
      return value.children.length == 1 &&
          value.children.first is JsxElementNode;
    }
    return false;
  }

  /// Adds the island marker to [inner] unless an element inside already
  /// carried it.
  String _finishIsland(Island island, String inner) {
    if (island.rootConsumed) return inner;
    final state = escapeHtml(RenderContext.encodeState(island.state));
    return '<div data-lahg-island="${island.id}" data-lahg-state="$state">'
        '$inner</div>';
  }

  FutureOr<void> _element(
    JsxElementNode node,
    Scope scope,
    _Pass pass,
    StringSink out,
  ) {
    if (!isComponentName(node.name)) return _host(node, scope, pass, out);
    if (node.name == 'Await' && !scope.contains('Await')) {
      return _await(node, scope, pass, out);
    }

    final rc = pass.rc;
    final props = collectProps(node.attributes, scope, rc);
    final provider = _providerContext(node, scope);
    if (provider != null && rc != null) {
      final value = props.containsKey('value')
          ? props['value']
          : provider.defaultValue;
      rc.pushProvider(provider, value);
      return _finally(
        () => _nodes(node.children, scope, pass, out),
        () => rc.popProvider(provider),
      );
    }

    props['children'] = ChildrenValue(
      node.children,
      scope,
      renderNode,
      renderNodeAsync,
    );
    final target = resolveComponent(node.name, scope, rc);
    return _component(target, [props], node.name, scope, pass, out);
  }

  /// Calls component [target] and renders what it returned, as an island
  /// when it declared state.
  FutureOr<void> _component(
    Object? target,
    List<Object?> args,
    String name,
    Scope scope,
    _Pass pass,
    StringSink out,
  ) {
    final rc = pass.rc;
    if (rc == null) {
      return _value(callTarget(target, args, scope, rc), scope, pass, out);
    }
    final frame = rc.enterInstance(name);
    final cycle = UICycle(
      frame,
      rc,
      invoke: (fn, args) => callTarget(fn, args, scope, rc),
    )..setFrameScope(scope);
    final Object? result;
    try {
      // `function Comp(props, cycle) { ... }`: components that do not declare
      // the last argument simply ignore it.
      result = callTarget(target, [...args, cycle], scope, rc);
    } finally {
      rc.exitInstance();
    }
    if (frame.cells.isEmpty) return _value(result, scope, pass, out);

    final island = rc.openIsland(frame, decorateRoot: isSingleElement(result));
    return _finally(() {
      // A host element at the root is certain to take the island's marker.
      if (result case BoundJsx(node: JsxElementNode(:final name))
          when !isComponentName(name)) {
        return _value(result, scope, pass, out);
      }
      final inner = StringBuffer();
      return _then(
        _value(result, scope, pass, inner),
        () => out.write(_finishIsland(island, inner.toString())),
      );
    }, rc.closeIsland);
  }

  /// `<Theme.Provider value={...}>` — resolves only when the qualifier is a
  /// `createContext` object, otherwise the element is an ordinary component.
  Context? _providerContext(JsxElementNode node, Scope scope) {
    if (!node.name.endsWith('.Provider')) return null;
    final dot = node.name.lastIndexOf('.');
    final qualifier = node.name.substring(0, dot);
    if (!scope.contains(qualifier)) return null;
    final value = scope.lookup(qualifier);
    return value is Context ? value : null;
  }

  Map<String, Object?> collectProps(
    List<JsxAttribute> attributes,
    Scope scope, [
    RenderContext? rc,
  ]) {
    final props = <String, Object?>{};
    for (final attribute in attributes) {
      switch (attribute) {
        case JsxSpreadAttributeNode(:final expression):
          final value = evalExpr(expression, scope, rc);
          if (value is Map) {
            value.forEach((key, entry) => props['$key'] = entry);
          }
        case JsxNameAttribute(:final name, :final value):
          props[name] = value == null ? true : evalExpr(value, scope, rc);
      }
    }
    return props;
  }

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

  /// Elements whose content the parser treats as raw text: markup inside
  /// them is literal characters, so a reactive `<span>` wrapper would
  /// render as visible source instead of an element. Their expression
  /// children stay unwrapped (the single-expression child still binds
  /// through the element's own `data-lahg-bind`, which replaces
  /// textContent wholesale).
  static const _rawTextElements = <String>{
    'textarea',
    'title',
    'script',
    'style',
  };

  static const _attributeRenames = <String, String>{
    'className': 'class',
    'htmlFor': 'for',
  };

  FutureOr<void> _host(
    JsxElementNode node,
    Scope scope,
    _Pass pass,
    StringSink out,
  ) {
    final rc = pass.rc;
    if (pass.flush != null &&
        identical(out, pass.out) &&
        _rawTextElements.contains(node.name)) {
      // A <title> has to be complete to be moved into the head.
      final whole = StringBuffer();
      return _then(_host(node, scope, pass, whole), () => out.write(whole));
    }
    final rawInnerHtml = _openTag(node, scope, rc, out);
    final island = rc?.island;
    FutureOr<void> children;
    if (rawInnerHtml != null) {
      out.write(rawInnerHtml);
    } else if (island == null) {
      children = _nodes(node.children, scope, pass, out);
    } else {
      children = _sequence(
        node.children,
        (child) => _islandChild(node, child, scope, pass, rc!, island, out),
      );
    }
    if (_voidElements.contains(node.name)) return children;
    return _then(children, () => out.write('</${node.name}>'));
  }

  /// Renders [child] of host [parent], wrapping a reactive expression in
  /// `<span data-lahg-bind="…">` so the browser runtime can follow it
  /// after SSR.
  ///
  /// The element-level `data-lahg-bind` only exists for the
  /// single-expression-child case ([_writeIslandBindings]), so any other
  /// state-reading child — `count: {q.length}`, a sibling among static
  /// text — would stay static forever without this span. Anything the
  /// island subset cannot re-evaluate (no state read, an identifier
  /// outside state, JSX, an arrow function) gets `null` from
  /// [_childBindingSource] and renders exactly as before.
  FutureOr<void> _islandChild(
    JsxElementNode parent,
    JsxNode child,
    Scope scope,
    _Pass pass,
    RenderContext rc,
    Island island,
    StringSink out,
  ) {
    if (child is! JsxExpressionContainerNode) {
      return _node(child, scope, pass, out);
    }
    final conditional = _conditionalPlan(parent, child, scope, rc, island);
    if (conditional != null) {
      return _conditionalBlock(child, conditional, scope, pass, island, out);
    }
    final each = _eachPlan(parent, child, scope, rc, island);
    if (each != null) {
      return _eachBlock(child, each, scope, pass, rc, island, out);
    }
    final source = _childBindingSource(parent, child, island, rc);
    if (source == null) return _node(child, scope, pass, out);
    out.write('<span data-lahg-bind="${escapeHtml(source)}">');
    return _then(_node(child, scope, pass, out), () => out.write('</span>'));
  }

  // -------------------------------------------------------------------------
  // Structural conditional blocks (`cond && <x/>`, `cond ? <a/> : <b/>`)
  // -------------------------------------------------------------------------

  FutureOr<void> _conditionalBlock(
    JsxNode child,
    _ConditionalPlan plan,
    Scope scope,
    _Pass pass,
    Island island,
    StringSink out,
  ) {
    final id = island.nextBlockId();
    // Render templates first; if a branch can't be rendered safely in the
    // current state (e.g. `user && <b>{user.name}</b>` when user is null)
    // we fall back to static rendering rather than crashing SSR.
    final templates = StringBuffer();
    var failed = false;
    final rendered = _sequence(plan.branches, (branch) {
      if (failed) return null;
      return _recover(() {
        templates.write(
          '<template data-lahg-block="if" data-lahg-block-id="$id" '
          'data-lahg-test="${escapeHtml(plan.test)}" '
          'data-lahg-kind="${plan.kind}" '
          'data-lahg-branch="${branch.index}">',
        );
        return _then(
          _branch(branch.value, scope, pass, templates),
          () => templates.write('</template>'),
        );
      }, () => failed = true);
    });
    return _then(rendered, () {
      if (failed) return _node(child, scope, pass, out);
      out.write('<!--lahg:block:$id-->');
      return _then(_branch(plan.live, scope, pass, out), () {
        out.write(templates);
        out.write('<!--/lahg:block-->');
      });
    });
  }

  _ConditionalPlan? _conditionalPlan(
    JsxElementNode parent,
    JsxNode child,
    Scope scope,
    RenderContext rc,
    Island island,
  ) {
    if (child is! JsxExpressionContainerNode) return null;
    if (child.spread || child.expression == null) return null;
    if (_rawTextElements.contains(parent.name)) return null;
    final expression = child.expression!;
    final keys = island.stateKeys;
    final extra = rc.extraBindingKeys;

    if (expression is LogicalExpression && expression.operator == '&&') {
      if (!_containsJsx(expression.right)) return null;
      final test = _bindingSource(
        expression.left,
        island,
        keys,
        const {},
        extraAllowed: extra,
      );
      if (test == null) return null;
      final live = evalTruthy(evalExpr(expression.left, scope, rc))
          ? evalExpr(expression.right, scope, rc)
          : null;
      return _ConditionalPlan(
        test: test,
        kind: 'show',
        live: live,
        branches: [(index: 1, value: expression.right)],
      );
    }

    if (expression is ConditionalExpression) {
      if (!_containsJsx(expression.consequent) &&
          !_containsJsx(expression.alternate)) {
        return null;
      }
      final test = _bindingSource(
        expression.condition,
        island,
        keys,
        const {},
        extraAllowed: extra,
      );
      if (test == null) return null;
      final live = evalTruthy(evalExpr(expression.condition, scope, rc))
          ? evalExpr(expression.consequent, scope, rc)
          : evalExpr(expression.alternate, scope, rc);
      return _ConditionalPlan(
        test: test,
        kind: 'ternary',
        live: live,
        branches: [
          (index: 0, value: expression.consequent),
          (index: 1, value: expression.alternate),
        ],
      );
    }

    return null;
  }

  bool _containsJsx(Expression expression) {
    if (expression is JsxExpression) return true;
    if (expression is ConditionalExpression) {
      return _containsJsx(expression.consequent) ||
          _containsJsx(expression.alternate);
    }
    if (expression is LogicalExpression) {
      return _containsJsx(expression.left) || _containsJsx(expression.right);
    }
    return false;
  }

  FutureOr<void> _branch(
    Object? value,
    Scope scope,
    _Pass pass,
    StringSink out,
  ) => _value(
    value is Expression ? evalExpr(value, scope, pass.rc) : value,
    scope,
    pass,
    out,
  );

  // -------------------------------------------------------------------------
  // Structural each blocks (`items.map((item, i) => <li>...</li>)`)
  // -------------------------------------------------------------------------

  FutureOr<void> _eachBlock(
    JsxNode child,
    _EachPlan plan,
    Scope scope,
    _Pass pass,
    RenderContext rc,
    Island island,
    StringSink out,
  ) {
    final id = island.nextBlockId();
    final items = _evalEachItems(plan, scope, rc);
    if (items == null) return _node(child, scope, pass, out);

    final block = StringBuffer()..write('<!--lahg:each:$id-->');
    final outerKeys = rc.extraBindingKeys;
    FutureOr<void> row(Object? item, int index, {Object? key}) {
      final itemScope = _eachItemScope(scope, plan, item, index);
      key ??= _eachKey(plan, itemScope, rc, index);
      final html = StringBuffer();
      return _finally(() {
        rc.extraBindingKeys = {...outerKeys, ...plan.bindableNames};
        return _then(
          _value(evalExpr(plan.body, itemScope, rc), itemScope, pass, html),
          () => block.write(_injectEachKey(html.toString(), key)),
        );
      }, () => rc.extraBindingKeys = outerKeys);
    }

    var index = 0;
    final rows = _sequence(items, (item) => row(item, index++));
    var failed = false;
    return _then(rows, () {
      block.write(
        '<template data-lahg-block="each" data-lahg-block-id="$id" '
        'data-lahg-each="${escapeHtml(plan.source)}" '
        'data-lahg-item="${escapeHtml(plan.itemName)}"'
        '${plan.indexName == null ? '' : ' data-lahg-index="${escapeHtml(plan.indexName!)}"'}'
        '${plan.keyExpr == null ? '' : ' data-lahg-key="${escapeHtml(plan.keyExpr!)}"'}'
        '>',
      );
      // Rendered with the first item (or a dummy) to capture the bindings.
      final sample = items.isNotEmpty ? items.first : _dummyEachItem();
      final template = _recover(
        () => row(sample, 0, key: '__tpl__'),
        () => failed = true,
      );
      return _then(template, () {
        if (failed) return _node(child, scope, pass, out);
        out
          ..write(block)
          ..write('</template><!--/lahg:each:$id-->');
      });
    });
  }

  _EachPlan? _eachPlan(
    JsxElementNode parent,
    JsxNode child,
    Scope scope,
    RenderContext rc,
    Island island,
  ) {
    if (child is! JsxExpressionContainerNode) return null;
    if (child.spread || child.expression == null) return null;
    if (_rawTextElements.contains(parent.name)) return null;
    final expr = child.expression!;
    if (expr is! CallExpression) return null;
    final callee = expr.callee;
    if (callee is! MemberExpression) return null;
    if (callee.computed) return null;
    final prop = callee.property;
    if (prop is! LiteralExpression || prop.value != 'map') return null;
    if (expr.arguments.isEmpty) return null;
    final cb = expr.arguments.first;
    if (cb is! ArrowFunctionExpression) return null;
    if (cb.params.isEmpty) return null;

    final itemParam = cb.params.first;
    final itemName = itemParam.name;
    String? indexName;
    if (cb.params.length > 1) {
      indexName = cb.params[1].name;
    }

    final keys = island.stateKeys;
    final extra = rc.extraBindingKeys;
    final source = _bindingSource(
      callee.object,
      island,
      keys,
      const {},
      extraAllowed: extra,
    );
    if (source == null) return null;

    Expression? bodyExpr;
    if (cb.isExpressionBody && cb.body is Expression) {
      bodyExpr = cb.body as Expression;
    } else if (cb.body is BlockStatement) {
      final stmts = (cb.body as BlockStatement).statements;
      for (final s in stmts) {
        if (s is ReturnStatement && s.expression != null) {
          bodyExpr = s.expression;
          break;
        }
      }
    }
    if (bodyExpr == null) return null;
    if (!_containsJsx(bodyExpr)) return null;

    String? keyExpr;
    Expression? keyExprAst;
    if (bodyExpr is JsxExpression) {
      final el = bodyExpr.element;
      if (el is JsxElementNode) {
        for (final attr in el.attributes) {
          if (attr is JsxNameAttribute &&
              attr.name == 'key' &&
              attr.value != null) {
            final k = _bindingSource(
              attr.value!,
              island,
              keys,
              const {},
              extraAllowed: {
                ...extra,
                itemName,
                if (indexName != null) indexName,
              },
              requireState: false,
            );
            if (k != null) {
              keyExpr = k;
              keyExprAst = attr.value;
            }
            break;
          }
        }
      }
    }

    return _EachPlan(
      source: source,
      sourceExpr: callee.object,
      itemName: itemName,
      indexName: indexName,
      body: bodyExpr,
      keyExpr: keyExpr,
      keyExprAst: keyExprAst,
      bindableNames: {itemName, if (indexName != null) indexName},
    );
  }

  List<Object?>? _evalEachItems(_EachPlan plan, Scope scope, RenderContext rc) {
    try {
      final value = evalExpr(plan.sourceExpr, scope, rc);
      if (value is List) return value;
      if (value == null) return const <Object?>[];
      return const <Object?>[];
    } catch (_) {
      return null;
    }
  }

  Scope _eachItemScope(Scope parent, _EachPlan plan, Object? item, int index) {
    final scope = Scope(parent);
    scope.define(plan.itemName, item);
    if (plan.indexName != null) scope.define(plan.indexName!, index);
    return scope;
  }

  Object? _eachKey(
    _EachPlan plan,
    Scope itemScope,
    RenderContext rc,
    int index,
  ) {
    final keyExprAst = plan.keyExprAst;
    if (keyExprAst == null) return index;
    try {
      final value = evalExpr(keyExprAst, itemScope, rc);
      return value ?? index;
    } catch (_) {
      return index;
    }
  }

  String _injectEachKey(String html, Object? key) {
    final k = escapeHtml('$key');
    final m = RegExp(r'^<([A-Za-z][A-Za-z0-9:-]*)').firstMatch(html);
    if (m == null) return '<span data-lahg-k="$k">$html</span>';
    final tag = m.group(1)!;
    return '<$tag data-lahg-k="$k"${html.substring(m.end)}';
  }

  Object? _dummyEachItem() => <String, Object?>{};

  /// The `data-lahg-bind` source that makes [child] a standalone reactive
  /// span, or `null` when the child must render unwrapped.
  String? _childBindingSource(
    JsxElementNode parent,
    JsxNode child,
    Island island,
    RenderContext? rc,
  ) {
    if (child is! JsxExpressionContainerNode) return null;
    if (child.spread || child.expression == null) return null;
    // A lone expression child binds through the host element's own
    // data-lahg-bind; a span inside it would double-bind, and an
    // explicit host bind replaces textContent wholesale anyway.
    if (parent.children.length == 1) return null;
    if (_rawTextElements.contains(parent.name)) return null;
    for (final attribute in parent.attributes) {
      if (attribute is JsxNameAttribute && attribute.name == 'data-lahg-bind') {
        return null;
      }
    }
    return _bindingSource(
      child.expression!,
      island,
      island.stateKeys,
      const {},
      extraAllowed: rc?.extraBindingKeys ?? const {},
    );
  }

  /// Writes the opening tag of [node]. Returns the markup given with
  /// `dangerouslySetInnerHTML`, which replaces the children.
  String? _openTag(
    JsxElementNode node,
    Scope scope,
    RenderContext? rc,
    StringSink out,
  ) {
    final openTag = node.openTag;
    String? rawInnerHtml;
    if (openTag != null) {
      out.write(openTag);
    } else {
      rawInnerHtml = _writeAttributes(node, scope, rc, out);
    }
    final island = rc?.island;
    if (island != null) _writeIslandExtras(out, node, island, rc!, scope);
    out.write('>');
    return rawInnerHtml;
  }

  /// [JsxElementNode.openTag] of an element with constant attributes.
  String _constantOpenTag(JsxElementNode node) {
    final out = StringBuffer();
    _writeAttributes(node, Scope(), null, out);
    return out.toString();
  }

  /// Writes `<name` and the attributes written in the source.
  String? _writeAttributes(
    JsxElementNode node,
    Scope scope,
    RenderContext? rc,
    StringSink out,
  ) {
    final props = collectProps(node.attributes, scope, rc);
    out.write('<${node.name}');
    String? rawInnerHtml;

    props.forEach((name, value) {
      if (name == 'children') return;
      if (name == 'key' || name == 'ref') return;
      if (name == 'dangerouslySetInnerHTML') {
        if (value is Map) {
          final html = value['__html'];
          if (html != null) rawInnerHtml = '$html';
        }
        return;
      }
      // Event handlers are client-side only; string attributes are kept.
      if (name.startsWith('on') && isCallable(value)) return;

      if (value == null || value == false) return;
      final attributeName = _attributeRenames[name] ?? name;
      if (value == true) {
        out.write(' $attributeName=""');
        return;
      }
      if (name == 'style' && value is Map) {
        final cssText = runtime.assets.rewriteCss(styleObjectToCss(value));
        if (cssText.isNotEmpty) {
          out.write(' style="${escapeHtml(cssText)}"');
        }
        return;
      }
      var rendered = value is List ? value.join(' ') : stringify(value);
      if (!runtime.assets.isEmpty) {
        rendered = runtime.assets.rewriteAttribute(
          node.name,
          attributeName,
          rendered,
          rel: props['rel'] is String ? props['rel'] as String : null,
        );
      }
      out.write(' $attributeName="${escapeHtml(rendered)}"');
    });
    return rawInnerHtml;
  }

  // -------------------------------------------------------------------------
  // Island markup: marker, derived event bindings, auto bindings
  // -------------------------------------------------------------------------

  /// Writes everything an island needs on one host element: the root marker
  /// (once), `data-lahg-rpc` for `rpc()` calls, `data-lahg-on`/
  /// `data-lahg-update` for event handlers and the automatic
  /// `data-lahg-bind`/`-value`/`-class`/`-attrs` bindings.
  ///
  /// Manual `data-lahg-*` attributes always win over the derived ones.
  void _writeIslandExtras(
    StringSink out,
    JsxElementNode node,
    Island island,
    RenderContext rc,
    Scope scope,
  ) {
    final keys = island.stateKeys;
    final explicit = <String>{};
    for (final attribute in node.attributes) {
      if (attribute is JsxNameAttribute &&
          attribute.name.startsWith('data-lahg-')) {
        explicit.add(attribute.name);
      }
    }

    // The element that carries the root marker owns the island's marker
    // and state; every element inside the island contributes its derived
    // bindings to the payload record.
    final isRoot = island.decorateRoot && !island.rootConsumed;
    if (isRoot) {
      island.rootConsumed = true;
      final state = escapeHtml(RenderContext.encodeState(island.state));
      out.write(' data-lahg-island="${island.id}"');
      out.write(' data-lahg-state="$state"');

      // Emit pending queries for the browser to resolve via ServiceStub.
      if (island.pendingQueries.isNotEmpty) {
        final queryJson = jsonEncode(
          island.pendingQueries.map((q) => q.toJson()).toList(),
        );
        out.write(' data-lahg-query="${escapeHtml(queryJson)}"');
      }
    }

    final derived = _writeIslandHandlers(
      out,
      node,
      island,
      rc,
      scope,
      keys,
      explicit,
    );
    _recordBindings(island, derived, itemNames: rc.extraBindingKeys);

    _writeIslandBindings(
      out,
      node,
      island,
      keys,
      explicit,
      extraAllowed: rc.extraBindingKeys,
    );
  }

  /// Merges one element's derived bindings into the island's payload
  /// record. Render order decides conflicts: events union their state
  /// keys, updates and rpcs keep the first expression per key.
  void _recordBindings(
    Island island,
    ({
      Map<String, List<String>> events,
      Map<String, String> updates,
      Map<String, Map<String, String>> rpcs,
    })
    derived, {
    Set<String> itemNames = const {},
  }) {
    // The payload describes the island as a whole and is checked against its
    // state; what reads a list item only makes sense inside that row.
    final perItem = itemNames.isEmpty
        ? null
        : RegExp('\\b(${itemNames.map(RegExp.escape).join('|')})\\b');
    bool isPerItem(String? source) =>
        source != null && (perItem?.hasMatch(source) ?? false);
    if (derived.updates.values.any(isPerItem)) return;
    if (derived.rpcs.values.any((rpc) => isPerItem(rpc['args']))) return;

    derived.events.forEach((event, keys) {
      final merged = island.events.putIfAbsent(event, () => <String>[]);
      for (final key in keys) {
        if (!merged.contains(key)) merged.add(key);
      }
    });
    derived.updates.forEach(
      (key, expression) => island.updates.putIfAbsent(key, () => expression),
    );
    derived.rpcs.forEach(
      (event, rpc) => island.rpcs.putIfAbsent(event, () => rpc),
    );
  }

  /// Derives and writes `data-lahg-rpc` / `data-lahg-update` /
  /// `data-lahg-on` for one element; returns the derived maps so the
  /// island can record them for the hydration payload.
  ({
    Map<String, List<String>> events,
    Map<String, String> updates,
    Map<String, Map<String, String>> rpcs,
  })
  _writeIslandHandlers(
    StringSink out,
    JsxElementNode node,
    Island island,
    RenderContext rc,
    Scope scope,
    Set<String> keys,
    Set<String> explicit,
  ) {
    final deriveUpdates =
        !explicit.contains('data-lahg-on') &&
        !explicit.contains('data-lahg-update');
    final deriveRpc = !explicit.contains('data-lahg-rpc');

    final updates = <String, String>{};
    final events = <String, List<String>>{};
    final rpcs = <String, Map<String, String>>{};
    var broken = false;

    for (final attribute in node.attributes) {
      if (attribute is! JsxNameAttribute) continue;
      if (!_isEventAttribute(attribute.name)) continue;
      final event = _eventName(attribute.name);

      // `rpc('action', args)` owns its event outright — one event, one
      // mechanism — so a local update in the same handler is dropped and
      // the server decides the resulting state.
      if (deriveRpc) {
        final call = _rpcCall(
          attribute.value,
          island,
          scope,
          keys,
          rc,
          attribute.name,
        );
        if (call != null) {
          rpcs[event] = call;
          continue;
        }
      }
      if (!deriveUpdates) continue;

      final analysis = _analyzeHandler(
        attribute.value,
        island,
        scope,
        keys,
        rc.extraBindingKeys,
      );
      if (analysis == null) {
        if (_referencesSetter(attribute.value, island, scope)) {
          broken = true;
          rc.warn(
            'event handler ${attribute.name} updates island state in a way '
            'the browser runtime cannot evaluate',
          );
        }
        continue;
      }
      if (analysis.broken) {
        broken = true;
        rc.warn(
          'event handler ${attribute.name} updates island state in a way '
          'the browser runtime cannot evaluate',
        );
        continue;
      }
      if (analysis.updates.isEmpty) continue;

      analysis.updates.forEach((key, source) {
        final previous = updates[key];
        if (previous != null && previous != source) {
          broken = true;
          return;
        }
        updates[key] = source;
        final keysForEvent = events[event] ??= <String>[];
        if (!keysForEvent.contains(key)) keysForEvent.add(key);
      });
    }

    if (rpcs.isNotEmpty) {
      out.write(' data-lahg-rpc="${escapeHtml(jsonEncode(rpcs))}"');
    }
    // A broken update analysis means the browser cannot evaluate the
    // handler: the warning was already recorded, and the payload must not
    // invent a binding the runtime could not honour.
    if (broken || updates.isEmpty) {
      return (
        events: const <String, List<String>>{},
        updates: const <String, String>{},
        rpcs: Map<String, Map<String, String>>.unmodifiable(rpcs),
      );
    }
    out.write(' data-lahg-update="${escapeHtml(jsonEncode(updates))}"');
    out.write(' data-lahg-on="${escapeHtml(jsonEncode(events))}"');
    return (
      events: Map<String, List<String>>.unmodifiable(events),
      updates: Map<String, String>.unmodifiable(updates),
      rpcs: Map<String, Map<String, String>>.unmodifiable(rpcs),
    );
  }

  void _writeIslandBindings(
    StringSink out,
    JsxElementNode node,
    Island island,
    Set<String> keys,
    Set<String> explicit, {
    Set<String> extraAllowed = const {},
  }) {
    // `{count}` as the only child → the text node follows the state.
    if (!explicit.contains('data-lahg-bind') && node.children.length == 1) {
      final child = node.children.first;
      if (child is JsxExpressionContainerNode &&
          child.expression != null &&
          !child.spread) {
        final source = _bindingSource(
          child.expression!,
          island,
          keys,
          const {},
          extraAllowed: extraAllowed,
        );
        if (source != null)
          out.write(' data-lahg-bind="${escapeHtml(source)}"');
      }
    }

    String? valueSource;
    String? classSource;
    final attributeSources = <String, String>{};

    for (final attribute in node.attributes) {
      if (attribute is! JsxNameAttribute) continue;
      final name = attribute.name;
      final expression = attribute.value;
      if (expression == null) continue;
      if (_isEventAttribute(name)) continue;
      if (name == 'children' ||
          name == 'key' ||
          name == 'ref' ||
          name == 'style' ||
          name == 'dangerouslySetInnerHTML') {
        continue;
      }
      final source = _bindingSource(
        expression,
        island,
        keys,
        const {},
        extraAllowed: extraAllowed,
      );
      if (source == null) continue;
      if (name == 'value') {
        valueSource ??= source;
      } else if (name == 'className' || name == 'class') {
        classSource ??= source;
      } else {
        attributeSources[name] = source;
      }
    }

    if (valueSource != null && !explicit.contains('data-lahg-value')) {
      out.write(' data-lahg-value="${escapeHtml(valueSource)}"');
    }
    if (classSource != null && !explicit.contains('data-lahg-class')) {
      out.write(' data-lahg-class="${escapeHtml(classSource)}"');
    }
    if (attributeSources.isNotEmpty && !explicit.contains('data-lahg-attrs')) {
      out.write(
        ' data-lahg-attrs="${escapeHtml(jsonEncode(attributeSources))}"',
      );
    }
  }

  /// Prints [expression] for the browser runtime.
  ///
  /// With [requireState] (the default, used for bindings) the expression
  /// must read at least one piece of island state — a static expression has
  /// nothing to re-evaluate. With it off (used for handler update values)
  /// an expression may read only the event (`setQ($event.target.value)`).
  ///
  /// Either way every identifier must be island state or a renamed handler
  /// parameter: props and free functions would be unresolvable client-side.
  String? _bindingSource(
    Expression expression,
    Island island,
    Set<String> keys,
    Map<String, String> rename, {
    bool requireState = true,
    Set<String> extraAllowed = const {},
  }) {
    final identifiers = <String>{};
    _collectIdentifiers(expression, identifiers);
    final allowed = extraAllowed.isEmpty ? keys : {...keys, ...extraAllowed};
    if (requireState && !identifiers.any(allowed.contains)) return null;
    if (!identifiers.every(
      (id) => allowed.contains(id) || rename.containsKey(id),
    )) {
      return null;
    }
    return printExpression(expression, rename: rename);
  }

  // -------------------------------------------------------------------------
  // Handler analysis: `() => setCount(count + 1)` →
  // data-lahg-update {"count": "count + 1"} + data-lahg-on {"click": [...]}
  // -------------------------------------------------------------------------

  /// `onClick` → the DOM event name the browser runtime listens for.
  static String _eventName(String attribute) {
    final event =
        attribute.substring(2, 3).toLowerCase() + attribute.substring(3);
    return event == 'doubleclick' ? 'dblclick' : event;
  }

  /// React-style event attributes: `on` followed by an upper-case letter.
  static bool _isEventAttribute(String name) =>
      name.length > 2 &&
      name.startsWith('on') &&
      name.codeUnitAt(2) >= 65 &&
      name.codeUnitAt(2) <= 90;

  ({Object body, bool isExpressionBody, List<Param> params})? _handlerBody(
    Expression? expression,
    Scope scope,
  ) {
    if (expression is ArrowFunctionExpression) {
      return (
        body: expression.body,
        isExpressionBody: expression.isExpressionBody,
        params: expression.params,
      );
    }
    if (expression is IdentifierExpression) {
      final value = scope.lookup(expression.name);
      if (value is FunctionClosure) {
        return (
          body: value.body,
          isExpressionBody: value.isExpressionBody,
          params: value.params,
        );
      }
    }
    return null;
  }

  _HandlerAnalysis? _analyzeHandler(
    Expression? expression,
    Island island,
    Scope scope,
    Set<String> keys,
    Set<String> itemNames,
  ) {
    final body = _handlerBody(expression, scope);
    if (body == null) return null;

    final statements = <Expression>[];
    if (body.isExpressionBody) {
      statements.add(body.body as Expression);
    } else {
      for (final statement in body.body as List<Statement>) {
        // Anything beyond plain calls cannot be turned into a declarative
        // update, so the handler stays server-side only.
        if (statement is! ExpressionStatement) return null;
        statements.add(statement.expression);
      }
    }

    // The event parameter becomes `$event` in the printed source
    // (`e => setQuery(e.target.value)` → `"$event.target.value"`).
    final rename = <String, String>{};
    if (body.params.isNotEmpty) rename[body.params.first.name] = r'$event';

    final analysis = _HandlerAnalysis();
    for (final statement in statements) {
      _analyzeUpdate(
        statement,
        island,
        scope,
        keys,
        itemNames,
        rename,
        analysis,
      );
    }
    return analysis;
  }

  /// `() => rpc('todos.toggle', {id: item.id})` → `{"action": ..., "args":
  /// ...}` — the shape written into `data-lahg-rpc`.
  ///
  /// Also recognises the service-call form:
  /// `() => service('todos').toggle({id: item.id})` → the same payload with
  /// action `todos.toggle`. The compiler resolves the service name and
  /// method name at compile time; the browser runtime needs no new
  /// machinery — it sees the identical `data-lahg-rpc` attribute.
  ///
  /// The action must be a string literal (it travels in the URL); the args
  /// stay **source**, printed as they were written, to be evaluated against
  /// the island's live state the moment the event fires — so `item.id` reads
  /// the current state, not a value frozen at render time. Every identifier
  /// in the args must be island state (or the `$event` parameter), exactly
  /// like a derived binding.
  ///
  /// A last argument names the setters receiving the outcome — `rpc('name',
  /// args, {data: setNote, error: setError, busy: setBusy})` — and travels as
  /// the state keys behind them.
  ///
  /// Returns `null` when the handler is not an rpc call at all; a *malformed*
  /// one warns and is left to the normal analysis, which drops it — a broken
  /// handler must never ship as a dead button without a trace.
  Map<String, String>? _rpcCall(
    Expression? expression,
    Island island,
    Scope scope,
    Set<String> keys,
    RenderContext rc,
    String attribute,
  ) {
    final body = _handlerBody(expression, scope);
    if (body == null) return null;

    final statements = <Expression>[];
    if (body.isExpressionBody) {
      statements.add(body.body as Expression);
    } else {
      for (final statement in body.body as List<Statement>) {
        if (statement is! ExpressionStatement) return null;
        statements.add(statement.expression);
      }
    }

    CallExpression? call;
    String? serviceName;
    String? methodName;
    for (final statement in statements) {
      // A user-defined `rpc` function in scope keeps its own meaning; the
      // magic only applies to the free identifier.
      if (statement is CallExpression &&
          statement.callee is IdentifierExpression &&
          (statement.callee as IdentifierExpression).name == 'rpc' &&
          scope.lookup('rpc') == null) {
        call = statement;
        break;
      }
      // `service('name').method(args)` — the service-call form.
      // A user-defined `service` function in scope keeps its own meaning.
      final serviceCall = _serviceCallOf(statement, scope);
      if (serviceCall != null) {
        serviceName = serviceCall.$1;
        methodName = serviceCall.$2;
        call = serviceCall.$3;
        break;
      }
    }
    if (call == null) return null;

    // Service calls: `service('name').method(args)` — the method takes the
    // args object, rpc() the action name before it; both may be followed by
    // the setters for the outcome.
    final isService = serviceName != null && methodName != null;
    final expected = isService ? 1 : 2;
    var targets = const <String, String>{};
    if (call.arguments.length == expected + 1) {
      final found = _rpcTargets(call.arguments.last, island, scope, keys);
      if (found == null) {
        rc.warn(
          'event handler $attribute: the last argument of a server call names '
          'state setters — {data: setNote, error: setError, busy: setBusy}',
        );
        return null;
      }
      targets = found;
    }
    final argumentCount = call.arguments.length - (targets.isEmpty ? 0 : 1);
    if (isService) {
      if (argumentCount != 1) {
        rc.warn(
          'event handler $attribute: service method takes one args '
          'object — service(\'todos\').toggle({id: 1})',
        );
        return null;
      }
      final rename = <String, String>{};
      if (body.params.isNotEmpty) rename[body.params.first.name] = r'$event';
      final args = _bindingSource(
        call.arguments.first,
        island,
        keys,
        rename,
        requireState: false,
        extraAllowed: rc.extraBindingKeys,
      );
      if (args == null) {
        rc.warn(
          'event handler $attribute: service method args may only read '
          'island state and list items',
        );
        return null;
      }
      return {'action': '$serviceName.$methodName', 'args': args, ...targets};
    }

    if (argumentCount != 2) {
      rc.warn(
        'event handler $attribute: rpc() takes an action name and an args '
        'object — rpc(\'todos.toggle\', {id: 1})',
      );
      return null;
    }
    final name = call.arguments.first;
    if (name is! LiteralExpression || name.value is! String) {
      rc.warn(
        'event handler $attribute: rpc() action must be a string literal',
      );
      return null;
    }
    final rename = <String, String>{};
    if (body.params.isNotEmpty) rename[body.params.first.name] = r'$event';
    final args = _bindingSource(
      call.arguments[1],
      island,
      keys,
      rename,
      requireState: false,
      extraAllowed: rc.extraBindingKeys,
    );
    if (args == null) {
      rc.warn(
        'event handler $attribute: rpc() args may only read island state '
        'and list items',
      );
      return null;
    }
    return {'action': name.value as String, 'args': args, ...targets};
  }

  /// `{data: setNote, error: setError}` → `{data: note, error: error}`: the
  /// state keys the outcome of a server call is written to, or `null` when
  /// [expression] is anything else.
  Map<String, String>? _rpcTargets(
    Expression expression,
    Island island,
    Scope scope,
    Set<String> keys,
  ) {
    if (expression is! ObjectExpression || expression.properties.isEmpty) {
      return null;
    }
    final targets = <String, String>{};
    for (final MapEntry(key: name, :value) in expression.properties.entries) {
      if (!const {'data', 'error', 'busy'}.contains(name)) return null;
      final String? key;
      if (value is IdentifierExpression) {
        final setter = scope.lookup(value.name);
        key = setter == null
            ? null
            : RenderContext.cellOfSetter(island, setter)?.key;
      } else if (value is MemberExpression) {
        // `note.set`, the setter of a UICycle state.
        final state = value.object;
        final property = value.property;
        key =
            state is IdentifierExpression &&
                keys.contains(state.name) &&
                property is LiteralExpression &&
                property.value == 'set'
            ? state.name
            : null;
      } else {
        key = null;
      }
      if (key == null) return null;
      targets[name] = key;
    }
    return targets;
  }

  /// Recognises `service('name').method(args)` and returns
  /// `(serviceName, methodName, call)` — or `null` when [statement] is not
  /// that pattern (or `service` is shadowed by a user definition).
  ///
  /// The AST shape is:
  /// ```
  /// CallExpression(
  ///   callee: MemberExpression(
  ///     object: CallExpression(callee: Identifier('service'), args: [Literal]),
  ///     property: Identifier('method'),
  ///   ),
  ///   arguments: [...],
  /// )
  /// ```
  (String, String, CallExpression)? _serviceCallOf(
    Expression statement,
    Scope scope,
  ) {
    if (statement is! CallExpression) return null;
    final callee = statement.callee;
    if (callee is! MemberExpression) return null;
    if (scope.lookup('service') != null) return null;

    final object = callee.object;
    if (object is! CallExpression) return null;
    if (object.callee is! IdentifierExpression) return null;
    if ((object.callee as IdentifierExpression).name != 'service') return null;
    if (object.arguments.length != 1) return null;

    final serviceNameArg = object.arguments.first;
    if (serviceNameArg is! LiteralExpression ||
        serviceNameArg.value is! String) {
      return null;
    }

    final property = callee.property;
    // The parser wraps non-computed property names in LiteralExpression
    // (see parser.dart: `LiteralExpression(name.value)`).
    String? propertyName;
    if (property is IdentifierExpression) {
      propertyName = property.name;
    } else if (property is LiteralExpression && property.value is String) {
      propertyName = property.value as String;
    }
    if (propertyName == null) return null;

    return (serviceNameArg.value as String, propertyName, statement);
  }

  void _analyzeUpdate(
    Expression expression,
    Island island,
    Scope scope,
    Set<String> keys,
    Set<String> itemNames,
    Map<String, String> rename,
    _HandlerAnalysis analysis,
  ) {
    if (expression is CallExpression) {
      final callee = expression.callee;

      // Pattern: count.set(value) — UICycle state setter
      if (callee is MemberExpression) {
        final obj = callee.object;
        if (obj is IdentifierExpression &&
            keys.contains(obj.name) &&
            callee.property is LiteralExpression &&
            (callee.property as LiteralExpression).value == 'set' &&
            expression.arguments.length == 1) {
          final argument = expression.arguments.first;
          if (argument is SpreadExpression) {
            analysis.broken = true;
            return;
          }
          final source = _bindingSource(
            argument,
            island,
            keys,
            rename,
            requireState: false,
            extraAllowed: itemNames,
          );
          if (source == null) {
            analysis.broken = true;
            return;
          }
          _recordUpdate(analysis, obj.name, source);
          return;
        }
        return;
      }

      if (callee is! IdentifierExpression) return;
      if (expression.arguments.length != 1) return;
      final setter = scope.lookup(callee.name);
      if (setter == null) return;
      // Only calls to this island's own setters are state updates; other
      // calls are left to the server-side handler (or dropped silently).
      if (RenderContext.cellOfSetter(island, setter) == null) return;

      final argument = expression.arguments.first;
      if (argument is SpreadExpression) {
        analysis.broken = true;
        return;
      }
      final source = _bindingSource(
        argument,
        island,
        keys,
        rename,
        requireState: false,
        extraAllowed: itemNames,
      );
      if (source == null) {
        analysis.broken = true;
        return;
      }
      final cell = RenderContext.cellOfSetter(island, setter)!;
      _recordUpdate(analysis, cell.key, source);
      return;
    }

    if (expression is AssignmentExpression) {
      final target = expression.target;
      if (target is! IdentifierExpression || !keys.contains(target.name)) {
        return;
      }
      // `count *= a + b` updates to `count * (a + b)`.
      final operator = expression.operator;
      final binary = operator.substring(0, operator.length - 1);
      final source = _bindingSource(
        switch (operator) {
          '=' => expression.value,
          '&&=' ||
          '||=' ||
          '??=' => LogicalExpression(binary, target, expression.value),
          _ => BinaryExpression(binary, target, expression.value),
        },
        island,
        keys,
        rename,
        requireState: false,
        extraAllowed: itemNames,
      );
      if (source == null) {
        analysis.broken = true;
        return;
      }
      _recordUpdate(analysis, target.name, source);
      return;
    }

    if (expression is UpdateExpression) {
      final target = expression.target;
      if (target is! IdentifierExpression || !keys.contains(target.name)) {
        return;
      }
      final sign = expression.operator == '++' ? '+' : '-';
      _recordUpdate(analysis, target.name, '${target.name} $sign 1');
    }
  }

  void _recordUpdate(_HandlerAnalysis analysis, String key, String source) {
    final previous = analysis.updates[key];
    if (previous != null && previous != source) {
      analysis.broken = true;
      return;
    }
    analysis.updates[key] = source;
  }

  /// Whether [expression] reaches one of the island's setters at all — used
  /// to decide if an unanalysable handler deserves a warning.
  bool _referencesSetter(Expression? expression, Island island, Scope scope) {
    if (expression == null) return false;
    final identifiers = <String>{};
    _collectIdentifiers(expression, identifiers);
    for (final name in identifiers) {
      final value = scope.lookup(name);
      if (value != null && RenderContext.cellOfSetter(island, value) != null) {
        return true;
      }
    }
    return false;
  }

  /// Every identifier an expression reads (object keys and non-computed
  /// property names are not identifiers).
  void _collectIdentifiers(Expression expression, Set<String> out) {
    switch (expression) {
      case IdentifierExpression(:final name):
        out.add(name);
      case MemberExpression(:final object, :final property, :final computed):
        _collectIdentifiers(object, out);
        if (computed) _collectIdentifiers(property, out);
      case CallExpression(:final callee, :final arguments):
        _collectIdentifiers(callee, out);
        for (final argument in arguments) {
          _collectIdentifiers(argument, out);
        }
      case BinaryExpression(:final left, :final right):
        _collectIdentifiers(left, out);
        _collectIdentifiers(right, out);
      case LogicalExpression(:final left, :final right):
        _collectIdentifiers(left, out);
        _collectIdentifiers(right, out);
      case UnaryExpression(:final operand):
        _collectIdentifiers(operand, out);
      case ConditionalExpression(
        :final condition,
        :final consequent,
        :final alternate,
      ):
        _collectIdentifiers(condition, out);
        _collectIdentifiers(consequent, out);
        _collectIdentifiers(alternate, out);
      case ArrayExpression(:final elements):
        for (final element in elements) {
          _collectIdentifiers(
            element is SpreadExpression ? element.target : element,
            out,
          );
        }
      case ObjectExpression(:final properties):
        for (final value in properties.values) {
          _collectIdentifiers(value, out);
        }
      case ObjectWithSpreads(:final object, :final spreads):
        for (final spread in spreads) {
          _collectIdentifiers(spread, out);
        }
        for (final value in object.properties.values) {
          _collectIdentifiers(value, out);
        }
      case TemplateExpression(:final parts):
        for (final part in parts) {
          if (part is Expression) _collectIdentifiers(part, out);
        }
      case AssignmentExpression(:final target, :final value):
        _collectIdentifiers(target, out);
        _collectIdentifiers(value, out);
      case UpdateExpression(:final target):
        _collectIdentifiers(target, out);
      case SpreadExpression(:final target):
        _collectIdentifiers(target, out);
      // Literal, JSX and arrow-function nodes contribute no free reads that
      // the island subset could resolve (arrows fail in printExpression).
      case LiteralExpression():
      case JsxExpression():
      case ArrowFunctionExpression():
        break;
    }
  }

  // -------------------------------------------------------------------------
  // Shared helpers
  // -------------------------------------------------------------------------

  bool isCallable(Object? value) =>
      value is FunctionClosure || value is LahgFunction || value is Function;

  static int _clamp(int value, int low, int high) =>
      value < low ? low : (value > high ? high : value);

  bool isComponentName(String name) {
    if (name.isEmpty) return false;
    if (name.contains('.')) return true;
    final code = name.codeUnitAt(0);
    return code >= 65 && code <= 90;
  }

  /// Resolves a component reference (`Card`, `Layout.Header`) in [scope].
  Object? resolveComponent(String name, Scope scope, [RenderContext? rc]) {
    final parts = name.split('.');
    var current = _lookup(parts[0], scope, rc);
    for (var i = 1; i < parts.length; i++) {
      current = _member(current, parts[i]);
    }
    return current;
  }
}

/// What one render carries along.
class _Pass {
  _Pass(this.rc, this.out, {required this.isAsync, this.flush});

  final RenderContext? rc;

  /// Where the finished document goes; parts are collected elsewhere first.
  final StringSink out;

  /// Whether Futures are awaited; otherwise they are errors.
  final bool isAsync;

  /// Hands over what [out] holds and empties it.
  final Future<void> Function()? flush;

  /// Called when [out] will not grow until [value] is there. Parts that are
  /// collected elsewhere are not finished, so nothing leaves until they are.
  Future<void>? beforeWait(Future<Object?> value, StringSink out) {
    final flush = this.flush;
    if (flush == null || !identical(out, this.out)) return null;
    // It may fail before it is awaited, which is not unhandled for that.
    value.ignore();
    return flush();
  }
}

class _ConditionalPlan {
  const _ConditionalPlan({
    required this.test,
    required this.kind,
    required this.live,
    required this.branches,
  });

  final String test;
  final String kind;
  final Object? live;
  final List<({int index, Object? value})> branches;
}

class _EachPlan {
  const _EachPlan({
    required this.source,
    required this.sourceExpr,
    required this.itemName,
    required this.indexName,
    required this.body,
    required this.keyExpr,
    required this.keyExprAst,
    required this.bindableNames,
  });

  final String source;
  final Expression sourceExpr;
  final String itemName;
  final String? indexName;
  final Expression body;
  final String? keyExpr;
  final Expression? keyExprAst;
  final Set<String> bindableNames;
}

/// The derivable updates of one event handler.
class _HandlerAnalysis {
  /// Island state key → expression the browser runtime evaluates.
  final Map<String, String> updates = <String, String>{};

  /// Set when a setter was used in a way that cannot be serialised.
  bool broken = false;
}
