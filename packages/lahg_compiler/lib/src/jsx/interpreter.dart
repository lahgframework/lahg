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

import 'package:lahg_dom/lahg_dom.dart';

import '../css/css_rules.dart';
import '../diagnostics/diagnose.dart' show diagnosticOf;
import '../diagnostics/diagnostic.dart';
import '../packages/package_config.dart';
import '../plugins/compiler_plugin.dart';
import '../plugins/source_editor.dart' show SourceMapping;
import '../render/deferred.dart';
import '../render/render_context.dart';
import '../render/render_result.dart';
import '../rendering/hydration_serializer.dart';
import '../shared/source_location.dart';
import '../assets/asset_manifest.dart';
import '../module_graph.dart';
import '../optimizer/optimizer.dart';
import '../optimizer/rewriter.dart' show childrenOf;
import '../optimizer/static_markup.dart';
import 'ast.dart';

import 'package:lahg_core/lahg_core.dart' show closestName;
import 'package:lahg_core/language.dart'
    show
        addressParameters,
        attributeText,
        isAttributeName,
        isRootedAddress,
        isScriptAttribute,
        safeAttribute;

import 'operators.dart';
import 'origin.dart';
import 'parser.dart';
import 'print.dart';

/// Something a page did wrong: an unknown name, a method that does not exist,
/// an endless loop. [span] says where.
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
  if (error is StackOverflowError) {
    // One object stands for all of them, and the stack is of no use.
    throw LahgException(
      'too much recursion: a component or function that uses itself has to '
      'stop at some point',
      span: span,
      file: span?.file,
    );
  }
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

/// The names visible in a block, over those of the blocks around it.
class Scope {
  Scope([this.parent]);

  final Scope? parent;
  final Map<String, Object?> values = <String, Object?>{};

  /// Where the values come from, for names declared inside a component;
  /// `null` everywhere else. In a [tracked] scope, what is not here is fixed.
  Map<String, Origin>? origins;

  /// The origin of [name], which is declared here; `null` when it has none.
  Origin? originOf(String name) =>
      origins?[name] ?? (tracked ? const FixedOrigin() : null);

  /// Where the results of hooks called here come from.
  Map<Expression, Origin>? calls;

  /// Whether this is the body of a component, or of a function one calls:
  /// what has no origin in it is fixed.
  bool tracked = false;

  /// The component this is the body of.
  InstanceFrame? component;

  /// The origin of what [call] gave, when it was made here or around here.
  Origin? originOfCall(Expression call) {
    for (Scope? scope = this; scope != null; scope = scope.parent) {
      final origin = scope.calls?[call];
      if (origin != null) return origin;
    }
    return null;
  }

  /// Whether this scope is, or lies inside, the body of a component.
  bool get isTracked {
    for (Scope? scope = this; scope != null; scope = scope.parent) {
      if (scope.tracked) return true;
    }
    return false;
  }

  bool contains(String name) => holderOf(name) != null;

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
  Scope? holderOf(String name) {
    for (Scope? scope = this; scope != null; scope = scope.parent) {
      if (scope.values.containsKey(name)) return scope;
    }
    return null;
  }

  void define(String name, Object? value) => values[name] = value;

  /// Assigns to an existing binding (walks up the scope chain).
  void assign(String name, Object? value) {
    final holder = holderOf(name) ?? this;
    holder.values[name] = value;
  }

  /// Adds [more] to what the value of [name] is made of: it is no constant,
  /// and which value it has depends on the path the component took.
  void mix(String name, Iterable<Origin> more) {
    final holder = holderOf(name);
    final known = holder?.originOf(name);
    if (known == null || known is StateOrigin) return;
    (holder!.origins ??= {})[name] = MixedOrigin([known, ...more]);
  }
}

/// A function of the language, with the names it can see.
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

/// A call of a method that its target does not have.
class _NoMethod extends LahgException {
  _NoMethod(super.message, {required this.isCertain});

  /// Whether no data would make a difference.
  final bool isCertain;
}

/// A module that a compiler plugin does not accept.
class ModuleRejected extends LahgException {
  ModuleRejected(this.diagnostic)
    : super(diagnostic.message, span: diagnostic.span, file: diagnostic.file);

  /// What the plugin reported.
  final Diagnostic diagnostic;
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

/// A loaded `.lah` file with what it exports.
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

/// Loads, evaluates and renders `.lah` modules.
class LahgRuntime {
  LahgRuntime({
    required Object root,
    CssRegistry? css,
    bool cacheModules = true,
    this.watchFiles = true,
    this.optimize = true,
    AssetManifest? assets,
    this.plugins,
    this.textOf,
  }) : root = root is Directory ? root : Directory('$root'),
       assets = assets ?? AssetManifest(const {}),
       css = css ?? CssRegistry(rewrite: assets?.rewriteCss),
       cacheModules = cacheModules;

  /// Root directory that module specifiers resolve against (usually the
  /// directory the pages are in).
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

  /// Extends how modules and stylesheets are read.
  final PluginPipeline? plugins;

  /// Gives the text of a module that is not to be read from its file, such as
  /// one being edited, and where that text came from; `null` for all others.
  (String, SourceMapping?)? Function(String path)? textOf;

  /// Addresses of the static files, for the markup and styles to use.
  final AssetManifest assets;

  /// Says what is wrong with the name of a server function a page calls, or
  /// `null` when it is known. A server that has the functions sets it; what it
  /// says becomes a warning of the render.
  String? Function(String name)? checkServerFunction;

  /// The same for an address that `cycle.navigator` is given, such as
  /// `/tasks/:id`: what is wrong when nothing answers there.
  String? Function(String address)? checkAddress;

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
    if (!absolute.toLowerCase().endsWith('.lah')) {
      throw LahgException(
        '${_displayPath(absolute)} is no .lah file; components and pages are '
        'written in LAH',
      );
    }
    if (cacheModules) {
      if (watchFiles && !_checked.contains(absolute)) _dropStale(absolute);
      final cached = _modules[absolute];
      if (cached != null && cached.evaluated) return cached;
    }
    final file = File(absolute);
    if (textOf?.call(absolute) == null && !file.existsSync()) {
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
    final given = textOf?.call(path);
    if (given == null &&
        known != null &&
        stamp != null &&
        known.stamp == stamp) {
      return known.statements;
    }
    final source = given?.$1 ?? file.readAsStringSync();
    _parsed.remove(path);
    final statements = known != null && known.source == source
        ? known.statements
        : _parse(source, path, given?.$2);
    if (cacheModules) {
      _parsed[path] = _ParsedModule(
        given == null ? stamp : null,
        source,
        statements,
      );
    }
    return statements;
  }

  List<Statement> _parse(String source, String path, [SourceMapping? mapping]) {
    final plugins = this.plugins;
    final List<Statement> statements;
    if (plugins == null) {
      statements = Parser(source, file: path, mapping: mapping).parseProgram();
    } else {
      final name = _pluginPath(path);
      statements = plugins.parse(source, name, file: path);
      for (final problem in plugins.check(
        ParsedModule(name, statements),
        file: path,
      )) {
        if (problem.isError) {
          throw ModuleRejected(problem);
        }
        plugins.onWarning?.call(problem);
      }
    }
    if (!optimize) return statements;
    try {
      return optimizeModule(statements, staticMarkup: _staticMarkup);
    } on StackOverflowError {
      throw ParseException('nested too deeply', 1, 1, file: path);
    }
  }

  late final StaticMarkup _staticMarkup = StaticMarkup(
    render: (node) => _evaluator.renderNode(node, Scope(), null),
    renderOpenTag: _evaluator._constantOpenTag,
    isComponent: _evaluator.isComponentName,
  );

  /// The name plugins know the file at [path] by, the same in a build.
  String _pluginPath(String path) => _displayPath(path).replaceFirstMapped(
    RegExp('^[.]lahg/packages/([^/]+)/lib/'),
    (match) => 'package:${match[1]}/',
  );

  /// What to send for the finished page [html], rendered from the module at
  /// [path].
  String finishDocument(String html, String path) =>
      plugins?.document(html, _pluginPath(path)) ?? html;

  /// The text of the module at [path] as the parser gets it.
  String readSource(String path) {
    final text = File(path).readAsStringSync();
    return plugins?.source(text, _pluginPath(path)).$1 ?? text;
  }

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
    final source = File(path).readAsStringSync();
    final text = assets.rewriteCss(
      plugins?.stylesheet(source, _pluginPath(path)) ?? source,
    );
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

  /// What on the page at [path] would do nothing in the browser, or stay what
  /// it was: warnings, in the modules they are about.
  ///
  /// The page is rendered without props, and everything that depends on them
  /// is tried with a value that is missing. Where a component cannot do
  /// without, the rest of it is not looked at: an empty result does not mean
  /// that a render with data has nothing to report. Effects do not run.
  List<Diagnostic> tryPage(String path) {
    final rc = _begin(globals: const {}, isolated: true)
      ..isExample = true
      ..samples = 200;
    try {
      final module = loadModule(path);
      final target = _exportOf(module, path, null);
      if (_evaluator.isCallable(target)) {
        _evaluator.renderRoot(
          target,
          [<Object?, Object?>{}],
          _scopeOf(module),
          rc,
          name: _displayPath(path),
        );
      } else {
        _evaluator.renderValue(target, _scopeOf(module), rc);
      }
    } on CycleUseException catch (error) {
      rc.misuses.add(error);
    } catch (error) {
      // Without data most of them were to be expected.
      if (error is LahgException) Evaluator._noteMissing(error, rc);
    }
    _evaluator.checkSharedNames(rc);
    return [
      for (final error in rc.misuses) ?diagnosticOf(error, file: path),
      for (final error in rc.missing)
        Diagnostic(
          code: LahgErrorCodes.notAFunction,
          message: error.message,
          severity: DiagnosticSeverity.warning,
          file: error.file ?? path,
          line: error.span?.start.line,
          column: error.span?.start.column,
          span: error.span,
        ),
      for (final (message, span) in rc.withoutEffect)
        Diagnostic(
          code: LahgErrorCodes.nonAnalyzableHandler,
          message: message,
          severity: DiagnosticSeverity.warning,
          file: span?.file ?? path,
          line: span?.start.line,
          column: span?.start.column,
          span: span,
        ),
    ];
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
    _evaluator.checkSharedNames(rc);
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

/// Runs the statements and expressions of a module, and renders its markup.
///
/// A [LahgRuntime] has one; use that to render.
class Evaluator {
  Evaluator(this.runtime);

  final LahgRuntime runtime;
  static const _noBuiltin = Object();
  static const _cssTag = CssTag();
  static final Map<String, Object?> _math = Map.unmodifiable({
    for (final name in mathFunctions)
      name: (List<Object?> args) => mathFunction(name, args),
  });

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
        if (_conditionOf(expression) case final condition?) {
          _decides(condition, scope);
        }
        return _Return(
          expression == null ? null : evalExpr(expression, scope, rc),
        );
      case IfStatement(:final condition, :final thenBranch, :final elseBranch):
        final holds = evalTruthy(evalExpr(condition, scope, rc));
        if (scope.isTracked) {
          _mixAssigned(statement, scope, condition);
          if (_returns(statement)) _decides(condition, scope);
        }
        if (holds) return execAll(thenBranch, scope, module, rc);
        if (elseBranch != null) return execAll(elseBranch, scope, module, rc);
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

  /// What decides which value [expression] gives, when it chooses one.
  static Expression? _conditionOf(Expression? expression) =>
      switch (expression) {
        ConditionalExpression(:final condition) => condition,
        LogicalExpression(:final left) => left,
        CallExpression(callee: MemberExpression(:final object))
            when BindingResolver.isView(expression) =>
          MemberExpression(
            object,
            const LiteralExpression('status'),
            span: expression.span,
          ),
        _ => null,
      };

  /// Remembers that [condition] decides what a component returns.
  static void _decides(Expression condition, Scope scope) {
    for (Scope? at = scope; at != null; at = at.parent) {
      if (at.component case final frame?) {
        frame.decisions.add((condition, scope));
      }
      if (at.tracked) return; // the body of a function
    }
  }

  /// [statement] ran, or did not, because of [reason]: so did what it assigns.
  static void _mixAssigned(
    Statement statement,
    Scope scope,
    Expression reason,
  ) {
    for (final name in _assignedIn(statement)) {
      scope.mix(name, [ExpressionOrigin(reason, scope)]);
    }
  }

  /// The names [statement] assigns to, functions inside of it aside.
  static Set<String> _assignedIn(Statement statement) =>
      _assigned[statement] ??= () {
        final names = <String>{};
        void visit(Object node) {
          if (node is ArrowFunctionExpression || node is FunctionDeclaration) {
            return;
          }
          if (node
              case AssignmentExpression(:final target) ||
                  UpdateExpression(:final target)) {
            if (_baseOf(target) case final name?) names.add(name);
          }
          childrenOf(node).forEach(visit);
        }

        visit(statement);
        return names;
      }();

  /// Whether [statement] contains a `return`, functions inside of it aside.
  static bool _returns(Statement statement) => _returning[statement] ??= () {
    bool visit(Object node) =>
        node is ReturnStatement ||
        node is Statement &&
            node is! FunctionDeclaration &&
            childrenOf(node).any(visit);
    return visit(statement);
  }();

  // Modules are parsed once and rendered often.
  static final Expando<Set<String>> _assigned = Expando('assigned');
  static final Expando<bool> _returning = Expando('returning');

  /// `a` of `a`, `a.b` and `a[0].c`.
  static String? _baseOf(Expression target) => switch (target) {
    IdentifierExpression(:final name) => name,
    MemberExpression(:final object) => _baseOf(object),
    _ => null,
  };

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
    final frame = rc?.currentFrame;
    // Reset before evaluating so only a state call made by *this* initializer
    // can claim the cell.
    frame?.lastCell = null;
    final before = frame?.cells.length ?? 0;
    final value = evalExpr(initializer, scope, rc);
    final tracked = scope.isTracked;

    /// Declares [local], a [binding] of the pattern or all of the value.
    void declare(String local, Binding? binding) {
      final part = binding == null
          ? value
          : _extract(binding, value, scope, rc);
      if (tracked) {
        final known = follow(initializer, scope);
        final whole = known is UnknownOrigin
            ? ExpressionOrigin(initializer, scope)
            : known;
        var origin = binding == null
            ? whole
            : originOfBinding(binding, whole, scope);
        if (frame != null && frame.cells.length > before) {
          final settled = settle(origin);
          final claimed = switch (settled) {
            StateOrigin(:final cell) => cell,
            // `const [n, setN] = first ? useState(1) : useState(2)`
            _ when known is UnknownOrigin && (binding?.index ?? 0) == 0 =>
              frame.lastCell,
            _ => null,
          };
          // The browser knows the state by the name of the variable.
          if (claimed != null && frame.cells.indexOf(claimed) >= before) {
            _nameCell(frame, claimed, local);
            origin = settled is StateOrigin ? settled : StateOrigin.of(claimed);
          }
        }
        _track(scope, local, origin);
      }
      scope.define(local, part);
    }

    if (pattern == null) {
      declare(name!, null);
    } else {
      for (final binding in pattern) {
        declare(binding.name, binding);
      }
    }
  }

  /// Names [cell] after the variable [name], or something like it when another
  /// one of the component has that name.
  static void _nameCell(InstanceFrame frame, StateCell cell, String name) {
    final old = cell.name;
    if (old == name) return;
    var unique = name;
    for (var i = 2; frame.cells.any((c) => c != cell && c.key == unique); i++) {
      unique = '${name}_$i';
    }
    cell.name = unique;
    if (old == null) return;
    for (final query in frame.pendingQueries) {
      if (query.stateKey == old) query.stateKey = unique;
    }
  }

  /// What [binding] takes out of [value], the value of the whole pattern.
  Object? _extract(
    Binding binding,
    Object? value,
    Scope scope,
    RenderContext? rc,
  ) {
    Object? extracted;
    final rest = binding.rest;
    if (value is List) {
      final index = binding.index ?? 0;
      if (rest != null) return value.skip(index).toList();
      extracted = index < value.length ? value[index] : null;
    } else if (rest != null) {
      return <String, Object?>{
        if (value is Map)
          for (final entry in value.entries)
            if (!rest.contains(entry.key)) '${entry.key}': entry.value,
      };
    } else if (value is Map) {
      extracted = value[binding.key ?? binding.name];
    } else if (value is CycleState ||
        value is CycleQuery ||
        value is CycleAction ||
        value is CycleNavigator ||
        value is CycleWindow ||
        value is UICycle &&
            const {
              'navigator',
              'window',
            }.contains(binding.key ?? binding.name)) {
      extracted = _member(value, binding.key ?? binding.name);
    }
    if (extracted == null && binding.defaultValue != null) {
      return evalExpr(binding.defaultValue!, scope, rc);
    }
    return extracted;
  }

  /// Remembers that [name], about to be defined in [scope], has [origin].
  void _track(Scope scope, String name, Origin origin) {
    final isKnown = scope.values.containsKey(name);
    // Most values of most pages; the scope says it without a map.
    if (!isKnown && scope.tracked && origin is FixedOrigin) return;
    (scope.origins ??= <String, Origin>{})[name] = isKnown
        ? MixedOrigin([scope.origins?[name] ?? const FixedOrigin(), origin])
        : origin;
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
    if (condition != null && scope.isTracked) {
      for (final statement in body) {
        _mixAssigned(statement, scope, condition);
      }
    }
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
    if (scope.isTracked) {
      for (final statement in body) {
        _mixAssigned(statement, scope, condition);
      }
    }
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
    final tracked = scope.isTracked;
    if (tracked) _mixAssigned(statement, scope, statement.iterable);
    var iterations = 0;
    for (final value in values) {
      _countIteration(++iterations);
      // Each iteration gets its own binding scope, so `const` inside the
      // body does not leak and closures capture the iteration's value.
      final iteration = statement.declaration ? Scope(scope) : scope;
      if (tracked) {
        _track(
          iteration,
          statement.name,
          MixedOrigin([ExpressionOrigin(statement.iterable, scope)]),
        );
      }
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
      if (value is String) return [...value.runes.map(String.fromCharCode)];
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
      if (exported == 'default') {
        final value = imported.defaultExport;
        if (value == null) {
          throw LahgException(
            'module ${runtime._displayPath(resolved)} has no default export',
          );
        }
        return scope.define(local, value);
      }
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
        if (scope.isTracked) {
          if (_baseOf(target) case final name?) {
            scope.mix(name, [ExpressionOrigin(value, scope)]);
          }
        }
        return _assign(target, operator, evalExpr(value, scope, rc), scope, rc);
      case UpdateExpression(:final target, :final operator, :final prefix):
        if (scope.isTracked) {
          if (_baseOf(target) case final name?) scope.mix(name, const []);
        }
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
        if (l == null &&
            operator == '&&' &&
            rc?.samples != null &&
            _containsJsx(right)) {
          return evalExpr(right, scope, rc);
        }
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
        final test = evalExpr(condition, scope, rc);
        if (test == null && rc?.samples != null && _containsJsx(expression)) {
          return [
            evalExpr(consequent, scope, rc),
            evalExpr(alternate, scope, rc),
          ];
        }
        return evalTruthy(test)
            ? evalExpr(consequent, scope, rc)
            : evalExpr(alternate, scope, rc);
      case ObjectExpression(:final properties):
        final map = <String, Object?>{};
        properties.forEach((key, value) {
          map[key] = evalExpr(value, scope, rc);
        });
        return map;
      case ComputedPropertyExpression(:final key, :final value):
        return {'${evalExpr(key, scope, rc)}': evalExpr(value, scope, rc)};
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
            part is String
                ? part
                : stringify(evalExpr(part as Expression, scope, rc)),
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
      case 'Math':
        return _math;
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
      _syncState(rc, target.name, scope, next);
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
        _write(() => object['$key'] = next);
        return next;
      }
      if (object is List) {
        final index = listIndex(key);
        if (index == null) {
          throw LahgException('invalid list index "$key"');
        }
        final current = index < object.length ? object[index] : null;
        final next = _assignValue(current, operator, value);
        if (index - object.length > _loopLimit) {
          throw LahgException('list index "$key" is far beyond the end');
        }
        _write(() {
          while (object.length <= index) {
            object.add(null);
          }
          object[index] = next;
        });
        return next;
      }
      throw LahgException(
        'cannot assign to a property of ${_describe(object)}',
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
      _syncState(rc, target.name, scope, after);
      return prefix ? after : toNumber(current);
    }
    if (target is MemberExpression) {
      final object = evalExpr(target.object, scope, rc);
      final key = target.computed
          ? evalExpr(target.property, scope, rc)
          : (target.property as LiteralExpression).value;
      if (object is Map) {
        final after = toNumber(object['$key']) + delta;
        _write(() => object['$key'] = after);
        return prefix ? after : after - delta;
      }
      if (object is List) {
        final index = listIndex(key);
        if (index == null || index >= object.length) {
          throw LahgException('invalid list index "$key"');
        }
        final after = toNumber(object[index]) + delta;
        _write(() => object[index] = after);
        return prefix ? after : after - delta;
      }
      throw LahgException('cannot update a property of ${_describe(object)}');
    }
    throw LahgException('invalid ${operator} target');
  }

  /// Changes a value that may have come from outside: Dart lets nobody change
  /// some of those, and a `List<int>` takes no text.
  static void _write(void Function() change) {
    try {
      change();
    } on UnsupportedError {
      throw LahgException('cannot change this value: it is read-only');
    } on TypeError {
      throw LahgException(
        'cannot change this value: what holds it takes another type',
      );
    }
  }

  /// Writes an assignment back into the state cell it names, so island
  /// payloads and the rendered markup never disagree.
  void _syncState(RenderContext? rc, String name, Scope scope, Object? value) {
    if (rc?.currentFrame == null) return;
    if (scope.holderOf(name)?.origins?[name] case StateOrigin(:final cell)) {
      cell.value = value;
    }
  }

  // -------------------------------------------------------------------------
  // Calls
  // -------------------------------------------------------------------------

  /// Whether there is a `?.` in the chain [node] ends.
  static bool _isOptional(Expression node) => switch (node) {
    MemberExpression(:final object, :final optional) =>
      optional || _isOptional(object),
    CallExpression(:final callee, :final optional) =>
      optional || _isOptional(callee),
    _ => false,
  };

  Object? _evalCall(CallExpression expression, Scope scope, RenderContext? rc) {
    final callee = expression.callee;
    if (callee is MemberExpression) {
      var target = evalExpr(callee.object, scope, rc);
      if (target == null) {
        // While a page is tried, a list that is missing has one item.
        if (rc?.samples case final left? when left > 0) {
          if (callee.property case LiteralExpression(value: 'map')) {
            rc!.samples = left - 1;
            target = const <Object?>[null];
          }
        }
      }
      // `a?.b()`, `a?.b().c()` — nothing happens when `a` is null.
      if (target == null && _isOptional(callee)) return null;
      final key = callee.computed
          ? evalExpr(callee.property, scope, rc)
          : (callee.property as LiteralExpression).value;
      if (key == 'view' && (target is CycleQuery || target is CycleAction)) {
        return _view(target!, expression, scope, rc);
      }
      final args = _evalArguments(expression.arguments, scope, rc);
      if (target == null && (rc?.isExample ?? false)) return null;
      // What a callback is given comes out of the list.
      final builtin = _listBuiltin(
        target,
        key,
        args,
        scope,
        rc,
        target is! List || !scope.isTracked
            ? const UnknownOrigin()
            : follow(callee.object, scope) is FixedOrigin
            ? const FixedOrigin()
            : MixedOrigin([ExpressionOrigin(callee.object, scope)]),
      );
      if (builtin != _noBuiltin) return builtin;
      final result = callMethod(target, '$key', args);
      if (!identical(result, noSuchMethodResult)) return result;
      final method = _member(target, key);
      if (rc != null && runtime.checkServerFunction != null) {
        _checkCycleCall(target, key, expression, args, rc);
      }
      if (method == null) {
        if (expression.optional) return null;
        if (target == null) throw LahgException('cannot call "$key" of null');
        throw _NoMethod(
          '${_describe(target)} has no method "$key"',
          // An object may only lack it because the page has no data.
          isCertain: switch (target) {
            String() || List() || num() =>
              !isMethodName('$key') && key != 'forEach' && key != 'reduce',
            UICycle() || CycleQuery() || CycleAction() => true,
            _ => false,
          },
        );
      }
      final frame = rc?.currentFrame;
      if (target is! UICycle || frame == null) {
        return callTarget(method, args, scope, rc);
      }
      if (key == 'effect') frame.effectCalls.add((expression, scope));
      if (key == 'state') {
        if (expression.arguments.elementAtOrNull(1) case ObjectExpression(
          properties: {'share': final name},
        )) {
          frame.shareNames.add((name, scope));
        }
      }
      if (key == 'action') {
        if (expression.arguments.elementAtOrNull(1) case ObjectExpression(
          properties: {'open': final address},
        )) {
          frame.openings.add((address, scope));
          if (address case LiteralExpression(value: final String written)) {
            _checkAddress('open of cycle.action()', written, address.span, rc!);
          }
        }
      }
      frame.lastCell = null;
      frame.lastReaction = null;
      rc!.lastCall = null;
      final made = callTarget(method, args, scope, rc);
      frame.lastReaction
        ?..call = expression
        ..scope = scope;
      if (key == 'query' && args.firstOrNull is String) {
        if (expression.arguments case [_, final input, ...]) {
          frame.queryInputs.add((input, scope, frame.lastCell!.slot));
        }
      }
      if (key == 'state' && rc.isExample) {
        _keepFirst(frame, expression.arguments.firstOrNull, scope);
      }
      if (frame.lastCell?.share case final share?) {
        final isKept = frame.lastCell!.isKept;
        _checkShared(share, expression, args.firstOrNull, isKept, rc);
      }
      frame.lastCell?.action?.cellNamed = (name) =>
          rc.resolver(this)?.cellOf(IdentifierExpression(name), scope) ??
          // A name a hook was given is one of the component around it.
          frame.cells.where((cell) => cell.key == name).firstOrNull;
      (scope.calls ??= Map.identity())[expression] = switch (key) {
        'state' || 'query' || 'action' => switch (frame.lastCell) {
          final cell? => StateOrigin.of(cell),
          null => const UnknownOrigin(),
        },
        'memo' => _returnedLast(rc),
        _ => const FixedOrigin(),
      };
      return made;
    }

    final fn = evalExpr(callee, scope, rc);
    if (expression.optional && fn == null) return null;
    final args = _evalArguments(expression.arguments, scope, rc);
    if (rc == null) return callTarget(fn, args, scope, rc);
    final frame = rc.currentFrame;
    final hook = frame != null && callee is IdentifierExpression
        ? callee.name
        : '';
    if (fn is! FunctionClosure) {
      if (!_isHookName(hook) || scope.contains(hook)) {
        return callTarget(fn, args, scope, rc);
      }
      if (_effectHooks.contains(hook)) {
        frame!.effectCalls.add((expression, scope));
      }
      rc.lastCall = null;
      final result = callTarget(fn, args, scope, rc);
      if (rc.isExample && (hook == 'useState' || hook == 'useReducer')) {
        final first = expression.arguments.elementAtOrNull(
          hook == 'useState' ? 0 : 1,
        );
        _keepFirst(frame!, first, scope);
      }
      (scope.calls ??= Map.identity())[expression] = _originOfHook(
        hook,
        expression,
        args,
        scope,
        rc,
        frame!,
      );
      return result;
    }
    final origins = scope.isTracked
        ? _originsOf(expression.arguments, scope)
        : null;
    if (frame == null) return _callClosure(fn, args, rc, origins: origins);
    // A hook of the application: what it returns is followed into it. Other
    // functions depend on their arguments only.
    final states = frame.cells.length;
    final contexts = frame.contextReads;
    final result = _callClosure(fn, args, rc, origins: origins);
    final used = frame.cells.length > states || frame.contextReads > contexts;
    if (used || _isHookName(hook)) {
      final known = _returnedLast(rc);
      (scope.calls ??=
          Map.identity())[expression] = used || known is! UnknownOrigin
          ? known
          : MixedOrigin(origins ?? const [UnknownOrigin()]);
    }
    return result;
  }

  /// Remembers that the state [frame] has got just now began with [first].
  static void _keepFirst(InstanceFrame frame, Expression? first, Scope scope) {
    final value = switch (first) {
      ArrowFunctionExpression(params: [], :final Expression body) => body,
      _ => first,
    };
    if (value == null) return;
    frame.firstValues.add((frame.cells.last, value, scope));
  }

  static const _effectHooks = {
    'useEffect',
    'useLayoutEffect',
    'useInsertionEffect',
  };

  static bool _isHookName(String name) =>
      name.length > 3 &&
      name.startsWith('use') &&
      name.codeUnitAt(3) >= 65 &&
      name.codeUnitAt(3) <= 90;

  /// Where the values of [arguments] come from; `null` with a `...spread`,
  /// which leaves their places unknown.
  static List<Origin>? _originsOf(List<Expression> arguments, Scope scope) =>
      arguments.any((argument) => argument is SpreadExpression)
      ? null
      : [
          for (final argument in arguments)
            switch (follow(argument, scope)) {
              UnknownOrigin() => ExpressionOrigin(argument, scope),
              final known => known,
            },
        ];

  /// Where the result of the function of the language that ran last comes
  /// from. With a `return` before its end that depends on the path it took.
  static Origin _returnedLast(RenderContext rc) {
    final last = rc.lastCall;
    if (last == null) return const FixedOrigin(); // a Dart function
    final (closure, scope) = last;
    final expression = switch (closure.body) {
      final Expression body => body,
      final body => _onlyReturn(body as List<Statement>),
    };
    if (expression == null) return const UnknownOrigin();
    final known = follow(expression, scope);
    return known is UnknownOrigin ? ExpressionOrigin(expression, scope) : known;
  }

  /// What a function with the body [statements] returns, `null` when it has a
  /// `return` before the end.
  static Expression? _onlyReturn(List<Statement> statements) {
    final last = statements.lastOrNull;
    final before = last is ReturnStatement
        ? statements.take(statements.length - 1)
        : statements;
    if (before.any(_returns)) return null;
    return last is ReturnStatement && last.expression != null
        ? last.expression
        : const LiteralExpression(null);
  }

  /// Where the result of [call], a call of the built-in [hook], comes from.
  static Origin _originOfHook(
    String hook,
    CallExpression call,
    List<Object?> args,
    Scope scope,
    RenderContext rc,
    InstanceFrame frame,
  ) => switch (hook) {
    'useState' || 'useReducer' => TupleOrigin([
      StateOrigin(frame.cells.last),
      const FixedOrigin(),
    ]),
    'useMemo' => _returnedLast(rc),
    'useCallback' || 'useDeferredValue' => switch (_originsOf(
      call.arguments,
      scope,
    )) {
      [final first, ...] => first,
      _ => const UnknownOrigin(),
    },
    'useContext' => rc.originOfProvider(args.first as Context),
    // A ref keeps what it was given first.
    _ => const FixedOrigin(),
  };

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
    throw LahgException('${_describe(target)} is not a function');
  }

  /// [value] as an error message names it, never with its content.
  static String _describe(Object? value) => switch (value) {
    null => 'null',
    bool() => 'a boolean',
    num() => 'a number',
    String() => 'a text',
    List() => 'a list',
    Map() => 'an object',
    BoundJsx() || JsxNode() || ChildrenValue() => 'markup',
    _ => 'a ${value.runtimeType}',
  };

  /// Calls [closure]; [props] says where the props of a component rendered
  /// within an island come from, [origins] where [args] do, and [component]
  /// that it is the body of one.
  Object? _callClosure(
    FunctionClosure closure,
    List<Object?> args,
    RenderContext? rc, {
    PropsOrigin? props,
    List<Origin>? origins,
    InstanceFrame? component,
  }) {
    final local = Scope(closure.scope)..component = component;
    final follows =
        component != null || origins != null || closure.scope.isTracked;
    local.tracked = follows;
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
        if (param.binding case final binding?) {
          raw = _extract(binding, raw, local, rc);
        }
      }
      if (follows) {
        final Origin given = switch (component) {
          // Outside of an island props are what they are.
          != null =>
            param.argIndex == 0
                ? props ?? const FixedOrigin()
                : switch (args.elementAtOrNull(param.argIndex)) {
                    final UICycle cycle => CycleOrigin(cycle),
                    _ => const FixedOrigin(),
                  },
          _ when raw is UICycle => CycleOrigin(raw),
          _ when origins == null || param.rest => const UnknownOrigin(),
          _ when param.argIndex < origins.length => origins[param.argIndex],
          _ => const FixedOrigin(),
        };
        final binding = param.binding;
        _track(
          local,
          param.name,
          binding != null
              ? originOfBinding(binding, given, local)
              : param.defaultValue == null || given is FixedOrigin
              ? given
              : MixedOrigin([given]),
        );
      }
      local.define(param.name, raw);
    }
    final Object? result;
    if (closure.isExpressionBody) {
      final body = closure.body as Expression;
      if (component != null) {
        if (_conditionOf(body) case final condition?) {
          _decides(condition, local);
        }
      }
      result = evalExpr(body, local, rc);
    } else {
      result = _finish(
        execAll(closure.body as List<Statement>, local, null, rc),
        function: true,
      );
    }
    rc?.lastCall = (closure, local);
    return result;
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
      final next = values.isNotEmpty ? values.first : null;
      cell.value = next is FunctionClosure
          ? callTarget(next, [cell.value], next.scope, rc)
          : next;
      return null;
    }

    RenderContext.addSetter(frame, setter, cell);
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
    if (reducer is FunctionClosure) cell.reducer = reducer;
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

    RenderContext.addSetter(frame, dispatch, cell);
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
    rc.currentFrame?.contextReads++;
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
    Origin origin,
  ) {
    if (target is! List) return _noBuiltin;
    final name = '$key';
    final origins = [origin, origin];
    Object? call(Object? fn, List<Object?> given) => fn is FunctionClosure
        ? _callClosure(fn, given, rc, origins: origins)
        : callTarget(fn, given, scope, rc);
    if (listMethods.contains(name)) {
      final fn = args.isNotEmpty ? args.first : null;
      return callListMethod(target, name, (item, i) => call(fn, [item, i]));
    }
    switch (name) {
      case 'sort' when args.firstOrNull != null:
        return sortList(target, (a, b) => call(args.first, [a, b]));
      case 'forEach':
        final fn = args.isNotEmpty ? args.first : null;
        for (var i = 0; i < target.length; i++) {
          call(fn, [target[i], i]);
        }
        return null;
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
          acc = call(fn, [acc, item]);
        }
        return acc;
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
      final index = listIndex(key);
      return index != null && index < object.length ? object[index] : null;
    }
    if (object is String) {
      if (key == 'length') return object.length;
      final index = listIndex(key);
      return index != null && index < object.length ? object[index] : null;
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
    if (object is CycleAction) return _cycleActionMember(object, '$key');
    if (object is CycleNavigator) return CycleNavigator.method('$key');
    if (object is CycleElement) return CycleElement.method('$key');
    if (object is CycleWindow) return object.member('$key');
    if (object is CycleServiceStub)
      return _cycleServiceStubMember(object, '$key');
    return null;
  }

  /// Methods and properties exposed on `cycle` in JSX.
  Object? _cycleMember(UICycle cycle, String key) {
    switch (key) {
      case 'state':
        return (List<Object?> args) =>
            cycle.stateWith(args.elementAtOrNull(0), args.elementAtOrNull(1));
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
          args.elementAtOrNull(1),
        );
      case 'action':
        return (List<Object?> args) =>
            cycle.action(args.elementAtOrNull(0), args.elementAtOrNull(1));
      case 'navigator':
        return cycle.navigator;
      case 'window':
        return cycle.window;
      case 'element':
        return (List<Object?> args) => cycle.element();
      case 'on':
        return (List<Object?> args) {
          cycle.on(
            args.elementAtOrNull(0),
            args.elementAtOrNull(1),
            args.elementAtOrNull(2),
          );
        };
      case 'after' || 'every':
        final start = key == 'after' ? cycle.after : cycle.every;
        return (List<Object?> args) {
          start(
            args.elementAtOrNull(0),
            args.elementAtOrNull(1),
            args.elementAtOrNull(2),
          );
        };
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

  // -------------------------------------------------------------------------
  // `tasks.view({ idle, busy, error, success })`
  // -------------------------------------------------------------------------

  /// The name that [viewCases] gives to the query or the action.
  static const _viewed = r'$view';

  /// What [call], of `view` of [target], shows during the render.
  Object? _view(
    Object target,
    CallExpression call,
    Scope scope,
    RenderContext? rc,
  ) {
    final given = call.arguments.firstOrNull;
    final cases = switch (given) {
      ObjectExpression(:final properties) => properties,
      null => null,
      _ => evalExpr(given, scope, rc),
    };
    if (cases is! Map) {
      throw CycleUseException(
        'view() takes an object with what to show for each status, such as '
        'view({ busy: <p>Loading…</p>, success: (data) => <p>{data.name}</p> })',
        span: call.span,
      );
    }
    final (status, data, failure) = switch (target) {
      // Nobody has asked it yet: the browser does.
      CycleQuery(isBusy: true) when cases.containsKey('idle') => (
        'idle',
        null,
        null,
      ),
      CycleQuery() => (target.status, target.data, target.failure),
      _ => ((target as CycleAction).status, null, null),
    };
    final chosen = cases[status];
    final value = chosen is Expression ? evalExpr(chosen, scope, rc) : chosen;
    return isCallable(value)
        ? callTarget(value, [status == 'error' ? failure : data], scope, rc)
        : value;
  }

  /// The cases of [expression], when that is `tasks.view({ … })` with the
  /// query or action `tasks`: what each shows, and when. `null` for anything
  /// else, and when a case is a function that does more than declare and
  /// return.
  ///
  /// Each has a scope of its own, where the parameter of a function stands for
  /// the data or the error of `tasks`, so that both follow the state.
  List<ViewCase>? viewCases(
    Expression expression,
    Scope scope,
    RenderContext rc,
  ) {
    if (!BindingResolver.isView(expression)) return null;
    final CallExpression(:callee, :arguments) = expression as CallExpression;
    final object = (callee as MemberExpression).object;
    final given = arguments.single as ObjectExpression;
    // Evaluated again here: a name or a part of something, and no hook.
    final isNamed = switch (object) {
      IdentifierExpression() || MemberExpression() => true,
      CallExpression(
        callee: MemberExpression(property: LiteralExpression(value: 'of')),
      ) =>
        true,
      _ => false,
    };
    if (!isNamed) return null;
    final Object? target;
    try {
      target = evalExpr(object, scope, rc);
    } on LahgException {
      return null; // reported where it is rendered
    }
    final isQuery = target is CycleQuery;
    if (!isQuery && target is! CycleAction) return null;

    Expression part(String name) => MemberExpression(
      const IdentifierExpression(_viewed),
      LiteralExpression(name),
      span: object.span,
    );
    final waits = isQuery && given.properties.containsKey('idle');
    final cases = <ViewCase>[];
    for (final MapEntry(key: name, :value) in given.properties.entries) {
      final test = switch (name) {
        // The state of a query is "busy" from the start; the browser adds
        // `asked` once it is.
        'idle' when isQuery => LogicalExpression(
          '&&',
          part('isBusy'),
          UnaryExpression('!', part('asked')),
        ),
        'busy' when waits => LogicalExpression(
          '&&',
          part('isBusy'),
          part('asked'),
        ),
        'idle' => part('isIdle'),
        'busy' => part('isBusy'),
        'error' => part('isError'),
        'success' => part('isSuccess'),
        _ => null,
      };
      if (test == null) continue; // `lahg analyze` warns of it
      final FunctionClosure? function;
      switch (value) {
        case ArrowFunctionExpression(
          :final params,
          :final body,
          :final isExpressionBody,
        ):
          function = FunctionClosure(
            params: params,
            body: body,
            isExpressionBody: isExpressionBody,
            scope: scope,
          );
        case IdentifierExpression():
          final named = scope.lookup(value.name);
          function = named is FunctionClosure ? named : null;
        default:
          function = null;
      }
      final local = Scope(function?.scope ?? scope)..tracked = true;
      _track(local, _viewed, ExpressionOrigin(object, scope));
      local.define(_viewed, target);
      if (function == null) {
        cases.add((test: test, body: value, scope: local));
        continue;
      }
      final argument = part(name == 'error' ? 'error' : 'data');
      final shown = _bodyOf(function, argument, local, rc);
      if (shown == null) return null;
      cases.add((test: test, body: shown, scope: local));
    }
    return cases;
  }

  /// What [function] returns for [argument], after its parameters and
  /// constants have been declared in [local]; `null` when it does more.
  Expression? _bodyOf(
    FunctionClosure function,
    Expression argument,
    Scope local,
    RenderContext rc,
  ) {
    final body = function.body;
    final Expression result;
    final List<Statement> before;
    if (body is Expression) {
      (result, before) = (body, const []);
    } else {
      final statements = body as List<Statement>;
      if (statements.lastOrNull case ReturnStatement(:final expression?)) {
        result = expression;
      } else {
        return null;
      }
      before = statements.sublist(0, statements.length - 1);
      if (!before.every((s) => s is VariableDeclaration)) return null;
    }
    // The case may be one that is not shown yet, without any data.
    final outer = rc.isExample;
    rc.isExample = true;
    try {
      final value = evalExpr(argument, local, rc);
      final origin = ExpressionOrigin(argument, local);
      for (final param in function.params) {
        if (param.rest) return null;
        final isFirst = param.argIndex == 0;
        var raw = isFirst ? value : null;
        if (raw == null && param.defaultValue != null) {
          raw = evalExpr(param.defaultValue!, local, rc);
        }
        final binding = param.binding;
        if (binding != null) raw = _extract(binding, raw, local, rc);
        _track(
          local,
          param.name,
          !isFirst
              ? const FixedOrigin()
              : binding != null
              ? originOfBinding(binding, origin, local)
              : param.defaultValue == null
              ? origin
              : MixedOrigin([origin]),
        );
        local.define(param.name, raw);
      }
      execAll(before, local, null, rc);
      return result;
    } on LahgException {
      return null;
    } finally {
      rc.isExample = outer;
    }
  }

  /// Methods and properties exposed on a `CycleAction`.
  Object? _cycleActionMember(CycleAction action, String key) => switch (key) {
    'status' => action.status,
    'isIdle' => true,
    'isBusy' || 'isSuccess' || 'isError' => false,
    'of' => (List<Object?> args) => action,
    'run' => (List<Object?> args) => throw CycleUseException(
      "run() of cycle.action('${action.name}') is for event handlers, such as "
      'onClick={() => add.run({ title: title })}',
    ),
    _ => null, // data and error: there are none yet
  };

  /// Methods and properties exposed on a `CycleQuery`.
  Object? _cycleQueryMember(CycleQuery query, String key) {
    switch (key) {
      case 'status':
        return query.status;
      case 'data':
        return query.data;
      case 'error':
        return query.failure;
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
      return _passed(value.children, value.scope, pass, out);
    }
    if (value is List) {
      return _sequence(value, (item) => _value(item, scope, pass, out));
    }
    // Numbers stringify like JavaScript: integral doubles print without the
    // trailing `.0` (`5 - 3` renders `2`, not `2.0`).
    out.write(escapeHtml(stringify(value)));
  }

  /// Children without an element of their own around them: those of a
  /// fragment, or passed to a component.
  FutureOr<void> _passed(
    List<JsxNode> children,
    Scope scope,
    _Pass pass,
    StringSink out,
  ) {
    final rc = pass.rc;
    final island = rc?.island;
    if (island == null || rc!.inRawText) {
      return _nodes(children, scope, pass, out);
    }
    return _sequence(
      children,
      (child) => _islandChild(null, child, scope, pass, rc, island, out),
    );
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
    // What is waited for comes from the server, unless it says otherwise.
    final given = node.attributes
        .whereType<JsxNameAttribute>()
        .where((attribute) => attribute.name == 'value')
        .firstOrNull
        ?.value;
    final isFixed =
        given != null && (rc?.resolver(this)?.isFixed(given, scope) ?? false);
    FutureOr<void> render(Object? value) => _value(
      show is FunctionClosure && isFixed
          ? _callClosure(show, [value], rc, origins: const [FixedOrigin()])
          : callTarget(show, [value], scope, rc),
      scope,
      pass,
      out,
    );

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
        return _passed(children, scope, pass, out);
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
    FutureOr<void> Function(Object error) onError,
  ) {
    final FutureOr<void> result;
    try {
      result = body();
    } catch (error) {
      return onError(error);
    }
    if (result is! Future<void>) return null;
    return result.then<void>((_) {}, onError: onError);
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
  String _finishIsland(Island island, String inner, RenderContext rc) {
    if (island.rootConsumed) return inner;
    final reactions = StringBuffer();
    _writeReactions(reactions, island, rc);
    final marker = '${_rootMarker(island)}$reactions';
    if (_documentStart.hasMatch(inner)) return _around(inner, island, marker);
    return '<div$marker>$inner</div>';
  }

  static final RegExp _documentStart = RegExp(r'^\s*<html(?=[\s>])');
  static final RegExp _documentEnd = RegExp(r'(?:\s*</body>)?\s*</html>\s*$');
  static const String _holder = '<lahg-around hidden';

  /// Puts [island] around the [document] of a component in it, which has state
  /// of its own. Nothing can be around `<html>`, so an element at the end of
  /// the page stands for the island, and `<html>` says which one that is.
  static String _around(String document, Island island, String marker) {
    final end = _documentEnd.firstMatch(document)?.start ?? document.length;
    final held = document.indexOf(_holder);
    if (held >= 0) {
      return '${document.substring(0, held)}$_holder$marker>'
          '${document.substring(held, end)}</lahg-around>'
          '${document.substring(end)}';
    }
    final start = _documentStart.firstMatch(document)!.end;
    return '${document.substring(0, start)} data-lahg-around="${island.id}"'
        '${document.substring(start, end)}$_holder$marker></lahg-around>'
        '${document.substring(end)}';
  }

  /// The attributes of the element that stands for [island]: its id and state,
  /// what of it is shared, and the queries the browser has to send.
  static String _rootMarker(Island island) {
    final state = RenderContext.encodeState(island.state);
    final shares = island.shares;
    final keeps = island.keeps;
    final window = island.windowKeys;
    final marker =
        ' data-lahg-island="${island.id}" data-lahg-state="${escapeHtml(state)}"'
        '${shares.isEmpty ? '' : ' data-lahg-share="${escapeHtml(jsonEncode(shares))}"'}'
        '${keeps.isEmpty ? '' : ' data-lahg-keep="${escapeHtml(keeps.join(' '))}"'}'
        '${window.isEmpty ? '' : ' data-lahg-window="${escapeHtml(jsonEncode(window))}"'}'
        '${island.linksMark}';
    if (island.pendingQueries.isEmpty) return marker;
    final queries = jsonEncode([
      for (final query in island.pendingQueries) query.toJson(),
    ]);
    return '$marker data-lahg-query="${escapeHtml(queries)}"';
  }

  /// What [island] uses of the one around it, as attributes.
  static String _linksOf(Island island) {
    final links = {
      for (final MapEntry(:key, :value) in island.links.entries)
        key: value.source,
    };
    final first = island.firstSources;
    return '${links.isEmpty ? '' : ' data-lahg-props="${escapeHtml(jsonEncode(links))}"'}'
        '${first.isEmpty ? '' : ' data-lahg-first="${escapeHtml(jsonEncode(first))}"'}';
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
    final origins = rc?.island == null ? null : <String, Origin>{};
    final props = collectProps(node.attributes, scope, rc, origins);
    final provider = _providerContext(node, scope);
    if (provider != null && rc != null) {
      final value = props.containsKey('value')
          ? props['value']
          : provider.defaultValue;
      rc.pushProvider(
        provider,
        value,
        origins?['value'] ?? const FixedOrigin(),
      );
      return _finally(
        () => _nodes(node.children, scope, pass, out),
        () => rc.popProvider(provider),
      );
    }

    // Without any, a component can tell; and those of a spread remain.
    if (node.children.isNotEmpty) {
      props['children'] = ChildrenValue(
        node.children,
        scope,
        renderNode,
        renderNodeAsync,
      );
      origins?.remove('children');
    }
    final target = resolveComponent(node.name, scope, rc);
    return _component(
      target,
      [props],
      node.name,
      scope,
      pass,
      out,
      origins: origins == null ? null : PropsOrigin(origins),
    );
  }

  /// Calls component [target] and renders what it returned, as an island
  /// when it declared state.
  FutureOr<void> _component(
    Object? target,
    List<Object?> args,
    String name,
    Scope scope,
    _Pass pass,
    StringSink out, {
    PropsOrigin? origins,
  }) {
    final rc = pass.rc;
    if (rc == null) {
      return _value(callTarget(target, args, scope, rc), scope, pass, out);
    }
    if (rc.samples != null) {
      // Goes on with what is next to a component that fails without data.
      try {
        return _instance(target, args, name, scope, pass, out, rc, origins);
      } on CycleUseException catch (error) {
        if (!rc.misuses.any((other) => other.span == error.span)) {
          rc.misuses.add(error);
        }
        return null;
      } on LahgException catch (error) {
        _noteMissing(error, rc);
        return null;
      }
    }
    return _instance(target, args, name, scope, pass, out, rc, origins);
  }

  FutureOr<void> _instance(
    Object? target,
    List<Object?> args,
    String name,
    Scope scope,
    _Pass pass,
    StringSink out,
    RenderContext rc,
    PropsOrigin? origins,
  ) {
    final frame = rc.enterInstance(name);
    final cycle = UICycle(
      frame,
      rc,
      invoke: (fn, args) => callTarget(fn, args, scope, rc),
    )..setFrameScope(scope);
    final uses = target is FunctionClosure
        ? _usesOf(target)
        : _BrowserUses.none;
    // Markup is rendered when it is too late for new state.
    for (final value in uses.window) {
      cycle.window.cell(value);
    }
    final Object? result;
    try {
      // `function Comp(props, cycle) { ... }`: components that do not declare
      // the last argument simply ignore it.
      final all = [...args, cycle];
      result = target is FunctionClosure
          ? _callClosure(target, all, rc, props: origins, component: frame)
          : callTarget(target, all, scope, rc);
    } finally {
      rc.exitInstance();
    }
    if (frame.cells.isEmpty &&
        // Without state, but the browser has to know of its handlers. Those
        // of a component inside of an island belong to that one.
        (rc.island != null || !frame.needsBrowser && !uses.isAny)) {
      final island = rc.island;
      if (island == null) return _value(result, scope, pass, out);
      _checkBody(frame, rc);
      if (frame.reactions.isEmpty) return _value(result, scope, pass, out);
      island.reactions.addAll(frame.reactions);
      return _then(_value(result, scope, pass, out), () {
        for (final reaction in frame.reactions) {
          if (!island.reactions.remove(reaction)) continue;
          rc.warnWithoutEffect(
            'cycle.${reaction.method}() of a component that shows no element '
            'of its own does nothing: return one, or null inside of it',
            reaction.call.span,
          );
        }
      });
    }

    final island = rc.openIsland(frame, decorateRoot: isSingleElement(result));
    island.reactions.addAll(frame.reactions);
    return _finally(() {
      _checkBody(frame, rc);
      // A host element at the root is certain to take the island's marker.
      if (result case BoundJsx(node: JsxElementNode(:final name))
          when !isComponentName(name) &&
              (island.around == null || pass.isSent(out))) {
        island.isSentInParts = island.around != null;
        return _value(result, scope, pass, out);
      }
      final inner = StringBuffer();
      return _then(_value(result, scope, pass, inner), () {
        final html = _finishIsland(island, inner.toString(), rc);
        out.write(
          island.around == null
              ? html
              : html.replaceFirst(island.linksMark, _linksOf(island)),
        );
      });
    }, rc.closeIsland);
  }

  /// What [function], and those it calls by name, use of `cycle` that only the
  /// browser has. Handlers do not run on the server, and markup only after the
  /// component, so this is read from the source.
  static _BrowserUses _usesOf(FunctionClosure function) =>
      _uses[function.body] ??= _BrowserUses.of(function);

  static final Expando<_BrowserUses> _uses = Expando('uses');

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

  /// The attributes as one map. Names that came with a spread are added to
  /// [spread].
  Map<String, Object?> collectProps(
    List<JsxAttribute> attributes,
    Scope scope, [
    RenderContext? rc,
    Map<String, Origin>? origins,
    Set<String>? spread,
  ]) {
    final props = <String, Object?>{};
    for (final attribute in attributes) {
      switch (attribute) {
        case JsxSpreadAttributeNode(:final expression):
          final value = evalExpr(expression, scope, rc);
          if (value is Map) {
            final from = origins == null
                ? null
                : BindingResolver.propsOf(expression, scope)?.props;
            value.forEach((key, entry) {
              props['$key'] = entry;
              spread?.add('$key');
              origins?['$key'] = from == null
                  ? ExpressionOrigin(
                      MemberExpression(expression, LiteralExpression('$key')),
                      scope,
                    )
                  : from['$key'] ?? const FixedOrigin();
            });
          }
        case JsxNameAttribute(:final name, :final value):
          props[name] = value == null ? true : evalExpr(value, scope, rc);
          spread?.remove(name);
          origins?[name] = value == null
              ? const FixedOrigin()
              : ExpressionOrigin(value, scope);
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
    final (:content, :chosen) = _openTag(node, scope, rc, out);
    if (chosen != null && content == null) {
      final options = StringBuffer();
      return _then(_hostChildren(node, scope, pass, options), () {
        out
          ..write(_withSelected('$options', chosen))
          ..write('</${node.name}>');
      });
    }
    FutureOr<void> children;
    if (content != null) {
      out.write(content);
    } else {
      children = _hostChildren(node, scope, pass, out);
    }
    if (_voidElements.contains(node.name)) return children;
    return _then(children, () => out.write('</${node.name}>'));
  }

  FutureOr<void> _hostChildren(
    JsxElementNode node,
    Scope scope,
    _Pass pass,
    StringSink out,
  ) {
    final rc = pass.rc;
    final island = rc?.island;
    FutureOr<void> children;
    if (island == null) {
      children = _nodes(node.children, scope, pass, out);
    } else {
      final outer = rc!.inRawText;
      rc.inRawText = outer || _rawTextElements.contains(node.name);
      children = _finally(
        () => _sequence(
          node.children,
          (child) => _islandChild(node, child, scope, pass, rc, island, out),
        ),
        () => rc.inRawText = outer,
      );
    }
    return children;
  }

  /// [options], the content of a `<select>`, with those of [chosen] selected.
  ///
  /// HTML has no `value` for a select. Without this the first option would
  /// show until the browser runtime takes over, and for good without it.
  static String _withSelected(String options, Set<String> chosen) {
    var inTemplate = 0;
    return options.replaceAllMapped(_optionTags, (match) {
      final tag = match[0]!;
      if (tag.startsWith('<template')) inTemplate++;
      if (tag == '</template>') inTemplate--;
      if (inTemplate > 0 || !tag.startsWith('<option')) return tag;
      final value = _optionValue.firstMatch(tag)?[1] ?? match[1]!.trim();
      return chosen.contains(value)
          ? tag.replaceFirst('<option', '<option selected=""')
          : tag;
    });
  }

  /// Written by this class, so values are quoted and escaped.
  static final RegExp _optionTags = RegExp(
    r'<template\b[^>]*>|</template>|<option\b[^>]*>([^<]*)',
  );
  static final RegExp _optionValue = RegExp(
    r'^<option\b[^>]*? value="([^"]*)"',
  );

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
  ///
  /// Without a [parent], [child] was passed to a component, and rendered
  /// where that one put its `children`.
  FutureOr<void> _islandChild(
    JsxElementNode? parent,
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
    if (child.expression case final expression? when !child.spread) {
      final (given, from) = BindingResolver.unfold(expression, scope);
      if (!identical(given, expression)) {
        child = JsxExpressionContainerNode(given, span: child.span);
        scope = from;
      }
    }
    if (child.expression case final CallExpression expression
        when !child.spread && !_rawTextElements.contains(parent?.name)) {
      final cases = viewCases(expression, scope, rc);
      // One status at a time: a block for each, next to each other.
      if (cases != null && cases.any((c) => _isBlock(c.body, c.scope, rc))) {
        return _sequence(
          cases,
          (c) => _branch(
            LogicalExpression('&&', c.test, c.body, span: c.body.span),
            c.scope,
            pass,
            rc,
            island,
            out,
          ),
        );
      }
    }
    final conditional = _conditionalPlan(parent, child, scope, rc, island);
    if (conditional != null) {
      return _conditionalBlock(
        child,
        conditional,
        scope,
        pass,
        rc,
        island,
        out,
      );
    }
    final each = _eachPlan(parent, child, scope, rc, island);
    if (each != null) {
      return _eachBlock(child, each, scope, pass, rc, island, out);
    }
    final source = _childBindingSource(parent, child, scope, island, rc);
    if (source == null) {
      final expression = child.expression;
      if (expression != null && !child.spread && !rc.inRawText) {
        final decided = _decidedBranch(expression, scope, rc);
        if (decided != null) {
          return _branch(decided, scope, pass, rc, island, out);
        }
        if (_checkFollows(expression, scope, rc)) {
          final outer = rc.isReported;
          rc.isReported = true;
          return _finally(
            () => _node(child, scope, pass, out),
            () => rc.isReported = outer,
          );
        }
      }
      return _node(child, scope, pass, out);
    }
    if (child.expression case final expression?) {
      _checkFollows(expression, scope, rc, isBound: true);
    }
    out.write('<span data-lahg-bind="${escapeHtml(source)}">');
    return _then(_node(child, scope, pass, out), () => out.write('</span>'));
  }

  // -------------------------------------------------------------------------
  // Structural conditional blocks (`cond && <x/>`, `cond ? <a/> : <b/>`)
  // -------------------------------------------------------------------------

  FutureOr<void> _conditionalBlock(
    JsxExpressionContainerNode child,
    _ConditionalPlan plan,
    Scope scope,
    _Pass pass,
    RenderContext rc,
    Island island,
    StringSink out,
  ) {
    final id = island.nextBlockId();
    // Render templates first; if a branch cannot be rendered in the current
    // state the block stays what the server shows rather than failing.
    final templates = StringBuffer();
    Object? problem;
    final rendered = _sequence(plan.branches, (branch) {
      if (problem != null) return null;
      return _recover(() {
        templates.write(
          '<template data-lahg-block="if" data-lahg-block-id="$id" '
          'data-lahg-test="${escapeHtml(plan.test)}" '
          'data-lahg-kind="${plan.kind}" '
          'data-lahg-branch="${branch.index}">',
        );
        return _then(
          _asExample(
            rc,
            () => _branch(branch.value, scope, pass, rc, island, templates),
          ),
          () => templates.write('</template>'),
        );
      }, (error) => problem = error);
    });
    return _then(rendered, () {
      if (problem != null) {
        _warnStays(child.expression!, rc, problem);
        return _node(child, scope, pass, out);
      }
      out.write('<!--lahg:block:$id-->');
      final live = plan.live;
      return _then(
        live == null ? null : _branch(live, scope, pass, rc, island, out),
        () {
          out.write(templates);
          out.write('<!--/lahg:block-->');
        },
      );
    });
  }

  /// What [expression] comes down to when its condition cannot change:
  /// `title ? <b /> : <i />` with a prop no state goes into, or
  /// `onClose && <button />`, which asks whether there is a function.
  Expression? _decidedBranch(
    Expression expression,
    Scope scope,
    RenderContext rc,
  ) {
    final condition = switch (expression) {
      ConditionalExpression(:final condition) => condition,
      LogicalExpression(:final left) => left,
      _ => null,
    };
    if (condition == null) return null;
    final value = evalExpr(condition, scope, rc);
    if (!isCallable(value) && !rc.resolver(this)!.isFixed(condition, scope)) {
      return null;
    }
    return switch (expression) {
      ConditionalExpression(:final consequent, :final alternate) =>
        evalTruthy(value) ? consequent : alternate,
      LogicalExpression(:final operator, :final right) =>
        switch (operator) {
              '&&' => evalTruthy(value),
              '||' => !evalTruthy(value),
              _ => value == null,
            }
            ? right
            : condition,
      _ => null,
    };
  }

  /// Reports [expression] when state goes into it that it does not follow.
  /// [isBound] says that it does.
  bool _checkFollows(
    Expression expression,
    Scope scope,
    RenderContext rc, {
    bool isBound = false,
  }) {
    if (isBound) return false;
    final resolver = rc.resolver(this)!;
    if (_isMarkup(expression, scope, rc)) return false;
    if (_decidedBranch(expression, scope, rc) == null &&
        !resolver.isFixed(expression, scope) &&
        _bindingSource(expression, scope, rc, requireState: false) == null) {
      if (expression case MemberExpression(computed: true, :final property)
          when _evaluatesToMarkup(expression, scope, rc)) {
        rc.warnWithoutEffect(
          'markup that is looked up by {${_sketch(property)}} stays the one that '
          'the server chose: write a condition for each, as in '
          '{${_sketch(property)} === … && <p>…</p>}',
          expression.span,
        );
        return true;
      }
      _warnStays(expression, rc);
      return true;
    }
    return false;
  }

  bool _evaluatesToMarkup(
    Expression expression,
    Scope scope,
    RenderContext rc,
  ) {
    try {
      return switch (evalExpr(expression, scope, rc)) {
        BoundJsx() || JsxNode() => true,
        _ => false,
      };
    } on LahgException {
      return false;
    }
  }

  /// Remembers [error], met while a page was tried, when it does not come from
  /// the data the page was tried without.
  static void _noteMissing(LahgException error, RenderContext rc) {
    if (error is! _NoMethod || !error.isCertain) return;
    if (rc.missing.any((other) => other.span == error.span)) return;
    rc.missing.add(error);
  }

  /// Whether [expression] stands for markup, which follows the state by
  /// itself, or for a function.
  bool _isMarkup(Expression expression, Scope scope, RenderContext rc) {
    // `{row(count)}`, with a function that returns one piece of markup.
    if (expression case CallExpression(
      callee: IdentifierExpression(:final name),
    )) {
      final function = scope.lookup(name);
      if (function is FunctionClosure) {
        return switch (function.body) {
          final Expression body => body,
          final body => _onlyReturn(body as List<Statement>),
        } is JsxExpression;
      }
    }
    if (_isComputed(expression)) return false;
    if (expression is! IdentifierExpression &&
        expression is! MemberExpression) {
      return true;
    }
    final Object? value;
    try {
      value = evalExpr(expression, scope, rc);
    } on LahgException {
      return true; // reported where it is rendered
    }
    return switch (value) {
      null || num() || String() || bool() || List() || Map() => false,
      // `{ busy: <A />, success: <B /> }[tasks.status]`: the browser has only
      // the one that was chosen.
      _ =>
        expression is! MemberExpression ||
            !expression.computed ||
            rc.resolver(this)!.isFixed(expression.property, scope),
    };
  }

  /// Reports what of the body of a component, which ran once and on the
  /// server, will not happen again when the state changes.
  void _checkBody(InstanceFrame frame, RenderContext rc) {
    final resolver = rc.resolver(this)!;
    for (final (condition, scope) in frame.decisions) {
      if (resolver.isFixed(condition, scope)) continue;
      rc.warnWithoutEffect(
        'what a component returns depends on {${_sketch(condition)}}, which '
        'is decided once, on the server: return one element, and put the '
        'condition into it',
        condition.span,
      );
    }
    // The page shows the others with the value they have.
    if (resolver.island case final island
        when island.isExample && island.around != null && rc.samples == null) {
      for (final (cell, first, scope) in frame.firstValues) {
        if (cell.hasStatus || resolver.isFixed(first, scope)) continue;
        final source = resolver.resolve(
          first,
          scope,
          requireState: false,
          isNewState: true,
        );
        final printed = source == null ? null : printExpression(source);
        if (printed == null) {
          rc.warnWithoutEffect(
            'the first value {${_sketch(first)}} of a state is worked out on '
            'the server, since the browser cannot evaluate it: a copy of the '
            'component that is added later, such as another row, starts with '
            'that of the first one',
            first.span,
          );
          continue;
        }
        island.firstSources[cell.key] = printed;
      }
    }
    for (final (input, scope, slot) in frame.queryInputs) {
      if (resolver.isFixed(input, scope)) continue;
      final source = _bindingSource(input, scope, rc, requireState: false);
      if (source == null) {
        rc.warnWithoutEffect(
          'the query with {${_sketch(input)}} is asked with the first value of '
          'the state, and not again when that changes, since the browser '
          'cannot evaluate it',
          input.span,
        );
        continue;
      }
      for (final query in resolver.island.pendingQueries) {
        if (query.slot == slot) query.argsSource = source;
      }
    }
    for (final (name, scope) in frame.shareNames) {
      if (resolver.isFixed(name, scope)) continue;
      rc.warnWithoutEffect(
        'the name {${_sketch(name)}} for share of cycle.state() depends on '
        'state, and stays what it was when the page was rendered: rows that '
        'are added later would all share the same. Use a name that does not '
        'change',
        name.span,
      );
    }
    for (final (address, scope) in frame.openings) {
      if (resolver.isFixed(address, scope)) continue;
      rc.warnWithoutEffect(
        'open of cycle.action() is {${_sketch(address)}} with the first value '
        'of the state, and does not follow it: what the answer of the action '
        "has can be used, as in open: '/tasks/:id'",
        address.span,
      );
    }
    for (final (call, scope) in frame.effectCalls) {
      if (call case CallExpression(arguments: [final effect, ...final more])) {
        final again = switch (more) {
          [ArrayExpression(:final elements), ...] => elements.any(
            (value) => !resolver.isFixed(value, scope),
          ),
          _ => true,
        };
        if (!again || !resolver.hasEffect(effect, scope)) continue;
        rc.warnWithoutEffect(
          '${_sketch(call)} changes the state on the server only, since effects '
          'do not run in the browser: compute the value from the state, or '
          'change it in the event handler',
          call.span,
        );
      }
    }
  }

  /// Whether [expression] is more than markup or the name of a value.
  static bool _isComputed(Expression expression) => switch (expression) {
    CallExpression() ||
    ConditionalExpression() ||
    LogicalExpression() ||
    BinaryExpression() ||
    TemplateExpression() ||
    ObjectWithSpreads() => true,
    MemberExpression(:final object) => _isComputed(object),
    ObjectExpression(:final properties) => properties.values.any(_isComputed),
    _ => false,
  };

  /// Runs [body], which renders markup for the browser to copy: with values
  /// that may not be there yet, so that a method of nothing gives nothing.
  FutureOr<void> _asExample(RenderContext rc, FutureOr<void> Function() body) {
    final outer = rc.isExample;
    rc.isExample = true;
    return _finally(body, () => rc.isExample = outer);
  }

  /// Says that [expression] is shown as the server rendered it, although the
  /// state it reads may change.
  void _warnStays(Expression expression, RenderContext rc, [Object? problem]) {
    rc.warnWithoutEffect(
      '{${_sketch(expression)}} does not follow the state in the browser, which cannot '
      'evaluate it${problem == null ? '' : ' ($problem)'}',
      expression.span,
    );
  }

  /// Enough of [expression] to find it in the source.
  static String _sketch(Expression expression) => switch (expression) {
    CallExpression(:final callee, :final arguments) =>
      '${_sketch(callee)}(${arguments.isEmpty ? '' : '…'})',
    MemberExpression(
      :final object,
      property: LiteralExpression(value: final String name),
      computed: false,
    ) =>
      '${_sketch(object)}.$name',
    LogicalExpression(:final operator, :final left) =>
      '${_sketch(left)} $operator …',
    ConditionalExpression(:final condition) => '${_sketch(condition)} ? … : …',
    _ => switch (printExpression(expression)) {
      final source? when source.length <= 60 => source,
      _ => '…',
    },
  };

  _ConditionalPlan? _conditionalPlan(
    JsxElementNode? parent,
    JsxNode child,
    Scope scope,
    RenderContext rc,
    Island island,
  ) {
    if (child is! JsxExpressionContainerNode) return null;
    if (child.spread || child.expression == null) return null;
    if (_rawTextElements.contains(parent?.name)) return null;
    final expression = child.expression!;

    bool isBlock(Expression branch) => _isBlock(branch, scope, rc);

    switch (expression) {
      case LogicalExpression(operator: '&&', :final left, :final right):
        if (!isBlock(right)) return null;
        final test = _bindingSource(left, scope, rc);
        if (test == null) return null;
        return _ConditionalPlan(
          test: test,
          kind: 'show',
          live: evalTruthy(evalExpr(left, scope, rc)) ? right : null,
          branches: [(index: 1, value: right)],
        );
      case LogicalExpression(:final operator, :final left, :final right):
        // `a || <B />` shows `a`, or <B />.
        if (!isBlock(right)) return null;
        return _ternaryPlan(
          operator == '||'
              ? left
              : BinaryExpression('!=', left, const LiteralExpression(null)),
          left,
          right,
          scope,
          rc,
        );
      case ConditionalExpression(
        :final condition,
        :final consequent,
        :final alternate,
      ):
        if (!isBlock(consequent) && !isBlock(alternate)) return null;
        return _ternaryPlan(condition, consequent, alternate, scope, rc);
      default:
        return null;
    }
  }

  /// Whether [branch] is more than a value the browser can compute.
  bool _isBlock(Expression branch, Scope scope, RenderContext rc) =>
      _containsJsx(branch) ||
      _bindingSource(branch, scope, rc, requireState: false) == null;

  _ConditionalPlan? _ternaryPlan(
    Expression condition,
    Expression consequent,
    Expression alternate,
    Scope scope,
    RenderContext rc,
  ) {
    final test = _bindingSource(condition, scope, rc);
    if (test == null) return null;
    final holds = evalTruthy(evalExpr(condition, scope, rc));
    return _ConditionalPlan(
      test: test,
      kind: 'ternary',
      live: holds ? consequent : alternate,
      branches: [(index: 0, value: consequent), (index: 1, value: alternate)],
    );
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
    Expression branch,
    Scope scope,
    _Pass pass,
    RenderContext rc,
    Island island,
    StringSink out,
  ) => _islandChild(
    null,
    JsxExpressionContainerNode(branch, span: branch.span),
    scope,
    pass,
    rc,
    island,
    out,
  );

  // -------------------------------------------------------------------------
  // Structural each blocks (`items.map((item, i) => <li>...</li>)`)
  // -------------------------------------------------------------------------

  FutureOr<void> _eachBlock(
    JsxExpressionContainerNode child,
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
    FutureOr<void> row(Object? item, int index, {Object? key}) {
      final itemScope = _rowScope(
        scope,
        rc,
        plan.names,
        item: item,
        index: index,
      );
      key ??= _eachKey(plan, itemScope, rc, index);
      final html = StringBuffer();
      return _inRow(
        rc,
        plan.names,
        itemScope,
        () => _then(
          _branch(plan.body, itemScope, pass, rc, island, html),
          () => block.write(_eachRow(plan.body, html.toString(), key)),
        ),
      );
    }

    var index = 0;
    final rows = _sequence(items, (item) => row(item, index++));
    Object? problem;
    return _then(rows, () {
      block.write(
        '<template data-lahg-block="each" data-lahg-block-id="$id" '
        'data-lahg-each="${escapeHtml(plan.source)}" '
        'data-lahg-item="${escapeHtml(plan.names.item)}"'
        '${plan.names.index == null ? '' : ' data-lahg-index="${escapeHtml(plan.names.index!)}"'}'
        '${plan.keyExpr == null ? '' : ' data-lahg-key="${escapeHtml(plan.keyExpr!)}"'}',
      );
      final head = block.toString();
      block
        ..clear()
        ..write('>');
      final idCount = rc.idCount;
      // Rendered with the first item (or a dummy) to capture the bindings.
      final sample = items.isNotEmpty ? items.first : _dummyEachItem();
      final template = _recover(
        () => _asExample(rc, () => row(sample, 0, key: '__tpl__')),
        (error) => problem = error,
      );
      return _then(template, () {
        if (problem != null) {
          _warnStays(child.expression!, rc, problem);
          return _node(child, scope, pass, out);
        }
        final example = block.toString();
        final ids = rc.idsSince(idCount, example);
        out.write(head);
        // Every copy needs ids of its own.
        if (ids.isNotEmpty) out.write(' data-lahg-ids="${ids.join(' ')}"');
        out
          ..write(example)
          ..write('</template><!--/lahg:each:$id-->');
      });
    });
  }

  /// Whether [expression] is a list block, `items.map((item) => …)`.
  static bool _isRepeated(Expression expression) => switch (expression) {
    CallExpression(
      callee: MemberExpression(property: LiteralExpression(value: 'map')),
      arguments: [ArrowFunctionExpression(), ...],
    ) =>
      true,
    _ => false,
  };

  _EachPlan? _eachPlan(
    JsxElementNode? parent,
    JsxNode child,
    Scope scope,
    RenderContext rc,
    Island island,
  ) {
    if (child is! JsxExpressionContainerNode) return null;
    if (child.spread || child.expression == null) return null;
    if (_rawTextElements.contains(parent?.name)) return null;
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

    // A pattern takes the names it binds out of a row without a name.
    final pattern = <Param>[];
    String? itemName;
    String? indexName;
    for (final param in cb.params) {
      if (param.rest || param.argIndex > 1) return null;
      if (param.argIndex == 1) {
        if (param.binding != null || param.defaultValue != null) return null;
        indexName = param.name;
      } else if (param.binding != null) {
        pattern.add(param);
      } else {
        if (param.defaultValue != null) return null;
        itemName = param.name;
      }
    }

    final source = _bindingSource(callee.object, scope, rc);
    if (source == null) return null;

    // In the browser the names of a row hide those around it, which something
    // in the row may still mean.
    String own(String name) {
      var unique = name;
      for (
        var i = 2;
        rc.items.containsKey(unique) ||
            island.stateKeys.contains(unique) ||
            island.links.containsKey(unique);
        i++
      ) {
        unique = '${name}_$i';
      }
      return unique;
    }

    final names = _RowNames(
      item: itemName == null ? '\$row${rc.items.length}' : own(itemName),
      index: indexName == null ? null : own(indexName),
      writtenItem: itemName,
      writtenIndex: indexName,
      pattern: pattern,
    );

    final bodyExpr = switch (cb.body) {
      final Expression body => body,
      [ReturnStatement(:final expression?)] => expression,
      // With variables or conditions of its own.
      _ => null,
    };
    if (bodyExpr == null) return null;

    String? keyExpr;
    var keyExprAst = _keyOf(bodyExpr);
    if (keyExprAst != null) {
      final key = keyExprAst;
      final row = _rowScope(scope, rc, names);
      _inRow(rc, names, row, () {
        keyExpr = _bindingSource(key, row, rc, requireState: false);
      });
      if (keyExpr == null) keyExprAst = null;
    }

    return _EachPlan(
      source: source,
      sourceExpr: callee.object,
      names: names,
      body: bodyExpr,
      keyExpr: keyExpr,
      keyExprAst: keyExprAst,
    );
  }

  /// The `key` of the element that [body] shows for a row.
  static Expression? _keyOf(Expression body) {
    switch (body) {
      case JsxExpression(element: JsxElementNode(:final attributes)):
        for (final attribute in attributes) {
          if (attribute case JsxNameAttribute(name: 'key', :final value)) {
            return value;
          }
        }
        return null;
      case ConditionalExpression(:final consequent, :final alternate):
        final key = _keyOf(consequent);
        final other = _keyOf(alternate);
        if (key == null || other == null) return key ?? other;
        return printExpression(key) == printExpression(other)
            ? key
            : ConditionalExpression(body.condition, key, other);
      case LogicalExpression(:final right):
        return _keyOf(right);
      default:
        return null;
    }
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

  /// What the body of a list sees for one [item].
  Scope _rowScope(
    Scope parent,
    RenderContext rc,
    _RowNames names, {
    Object? item,
    int index = 0,
  }) {
    final scope = Scope(parent);
    void define(String name, String? written, Object? value) {
      scope.define(name, value);
      if (written == null || written == name) return;
      _track(
        scope,
        written,
        ExpressionOrigin(IdentifierExpression(name), scope),
      );
      scope.define(written, value);
    }

    define(names.item, names.writtenItem, item);
    if (names.index case final name?) define(name, names.writtenIndex, index);
    for (final Param(:name, :binding, :defaultValue) in names.pattern) {
      final source = item == null && defaultValue != null
          ? evalExpr(defaultValue, scope, rc)
          : item;
      _track(
        scope,
        name,
        defaultValue != null
            ? const UnknownOrigin()
            : originOfBinding(
                binding!,
                ExpressionOrigin(IdentifierExpression(names.item), scope),
                scope,
              ),
      );
      scope.define(name, _extract(binding!, source, scope, rc));
    }
    return scope;
  }

  /// Runs [body] with [names], declared in [row], as something the browser
  /// knows.
  static FutureOr<void> _inRow(
    RenderContext rc,
    _RowNames names,
    Scope row,
    FutureOr<void> Function() body,
  ) {
    final items = rc.items;
    final keys = rc.extraBindingKeys;
    final entry = (row: row, island: rc.island!);
    return _finally(
      () {
        rc.items = {...items, names.item: entry, ?names.index: entry};
        rc.extraBindingKeys = rc.items.keys.toSet();
        return body();
      },
      () {
        rc.items = items;
        rc.extraBindingKeys = keys;
      },
    );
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

  /// The row [html] of a list, marked with its [key]: on its element, or with
  /// comments around it when it may be something else than one element.
  static String _eachRow(Expression body, String html, Object? key) {
    final name = switch (body) {
      JsxExpression(element: JsxElementNode(:final name)) => name,
      _ => null,
    };
    if (name != null) {
      final tag = _firstTag.firstMatch(html);
      if (tag != null && (tag[1] == name || _isOneElement(html))) {
        return '${tag[0]} data-lahg-k="${escapeHtml('$key')}"'
            '${html.substring(tag.end)}';
      }
    }
    // Encoded, a key cannot end the comment.
    return '<!--lahg:row:${Uri.encodeComponent('$key')}-->$html'
        '<!--/lahg:row-->';
  }

  static final RegExp _firstTag = RegExp(r'^<([A-Za-z][A-Za-z0-9:-]*)');

  /// Whether [html], written by this class, is one element and nothing else.
  static bool _isOneElement(String html) {
    var depth = 0;
    for (final match in _tags.allMatches(html)) {
      final name = match[1];
      if (name == null) continue; // a comment
      if (match[0]!.startsWith('</')) {
        depth--;
      } else if (!_voidElements.contains(name)) {
        depth++;
      }
      if (depth <= 0) return depth == 0 && match.end == html.length;
    }
    return false;
  }

  static final RegExp _tags = RegExp(
    r'<!--[^]*?-->|</?([A-Za-z][A-Za-z0-9:-]*)(?:[^>"]|"[^"]*")*>',
  );

  Object? _dummyEachItem() => <String, Object?>{};

  /// The `data-lahg-bind` source that makes [child] a standalone reactive
  /// span, or `null` when the child must render unwrapped.
  String? _childBindingSource(
    JsxElementNode? parent,
    JsxNode child,
    Scope scope,
    Island island,
    RenderContext rc,
  ) {
    if (child is! JsxExpressionContainerNode) return null;
    if (child.spread || child.expression == null) return null;
    // A lone expression child binds through the host element's own
    // data-lahg-bind; a span inside it would double-bind, and an
    // explicit host bind replaces textContent wholesale anyway.
    if (parent != null) {
      if (parent.children.length == 1) return null;
      if (_rawTextElements.contains(parent.name)) return null;
      for (final attribute in parent.attributes) {
        if (attribute is JsxNameAttribute &&
            attribute.name == 'data-lahg-bind') {
          return null;
        }
      }
    }
    return _bindingSource(child.expression!, scope, rc);
  }

  /// Writes the opening tag of [node]. Returns the markup that replaces the
  /// children: what `dangerouslySetInnerHTML` gives, or the `value` of a
  /// `<textarea>`. For a `<select>` with a `value` it returns that instead,
  /// escaped, several with `multiple`.
  ({String? content, Set<String>? chosen}) _openTag(
    JsxElementNode node,
    Scope scope,
    RenderContext? rc,
    StringSink out,
  ) {
    final openTag = node.openTag;
    var inner = (content: null as String?, chosen: null as Set<String>?);
    if (openTag != null) {
      out.write(openTag);
    } else {
      inner = _writeAttributes(node, scope, rc, out);
    }
    final island = rc?.island;
    if (island != null) _writeIslandExtras(out, node, island, rc!, scope);
    out.write('>');
    return inner;
  }

  /// [JsxElementNode.openTag] of an element with constant attributes.
  String _constantOpenTag(JsxElementNode node) {
    final out = StringBuffer();
    _writeAttributes(node, Scope(), null, out);
    return out.toString();
  }

  /// Writes `<name` and the attributes written in the source; returns what
  /// [_openTag] does.
  ({String? content, Set<String>? chosen}) _writeAttributes(
    JsxElementNode node,
    Scope scope,
    RenderContext? rc,
    StringSink out,
  ) {
    final spread = node.attributes.any((a) => a is JsxSpreadAttributeNode)
        ? <String>{}
        : null;
    final props = collectProps(node.attributes, scope, rc, null, spread);
    out.write('<${node.name}');
    String? rawInnerHtml;
    Set<String>? chosen;

    props.forEach((name, value) {
      if (name == 'children') return;
      if (name == 'key') return;
      if (name == 'ref') {
        if (value is CycleElement) out.write(' data-lahg-ref="${value.id}"');
        return;
      }
      if (name == 'dangerouslySetInnerHTML') {
        if (value is Map) {
          final html = value['__html'];
          if (html != null) rawInnerHtml = '$html';
        }
        return;
      }
      // Event handlers are client-side only; string attributes are kept.
      if (name.startsWith('on') && isCallable(value)) return;

      if (spread != null && spread.contains(name)) {
        if (!isAttributeName(name)) {
          rc?.warn(
            '<${node.name} {...}> left out an attribute with a name '
            'that HTML does not allow',
          );
          return;
        }
        if (isScriptAttribute(name)) {
          rc?.warn(
            '<${node.name} {...}> left out "$name": a text runs as a '
            'script only where the page itself says so',
          );
          return;
        }
      }
      final attributeName = _attributeRenames[name] ?? name;
      final text = attributeText(attributeName, value);
      if (text == null) return;
      if (name == 'value' && node.name == 'textarea') {
        final content = escapeHtml(stringify(value));
        // The parser drops a line break right after the tag.
        rawInnerHtml ??= content.startsWith('\n') ? '\n$content' : content;
        return;
      }
      if (name == 'value' && node.name == 'select') {
        chosen = {
          for (final item in value is List ? value : [value])
            escapeHtml(stringify(item)),
        };
        return;
      }
      if (value is bool) {
        out.write(' $attributeName="$text"');
        return;
      }
      if (name == 'style' && value is Map) {
        final cssText = runtime.assets.rewriteCss(text);
        if (cssText.isNotEmpty) {
          out.write(' style="${escapeHtml(cssText)}"');
        }
        return;
      }
      var rendered = safeAttribute(attributeName, text);
      if (!identical(rendered, text)) {
        final written = node.attributes.any(
          (a) =>
              a is JsxNameAttribute &&
              a.name == name &&
              a.value is LiteralExpression,
        );
        if (written && !(spread?.contains(name) ?? false)) {
          rendered = text; // what the page itself says is meant
        } else {
          rc?.warn(
            '<${node.name} $name={...}> got a "javascript:" address, '
            'which was made harmless',
          );
        }
      }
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
    return (content: rawInnerHtml, chosen: chosen);
  }

  // -------------------------------------------------------------------------
  // Island markup: marker, derived event bindings, auto bindings
  // -------------------------------------------------------------------------

  /// Writes everything an island needs on one host element: the root marker
  /// (once), `data-lahg-rpc` for `rpc()` calls, `data-lahg-go` for those of
  /// `cycle.navigator`, `data-lahg-on`/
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
    final attributes = rc.resolver(this)!.attributesOf(node, scope);
    final explicit = <String>{
      for (final attribute in attributes)
        if (attribute.name.startsWith('data-lahg-')) attribute.name,
    };

    // The element that carries the root marker owns the island's marker
    // and state; every element inside the island contributes its derived
    // bindings to the payload record.
    final isRoot = island.decorateRoot && !island.rootConsumed;
    if (isRoot) {
      island.rootConsumed = true;
      out.write(_rootMarker(island));
    }
    _writeReactions(out, island, rc);

    if (attributes.any((attribute) => _isEventAttribute(attribute.name))) {
      final derived = _writeIslandHandlers(out, attributes, rc, explicit);
      _recordBindings(island, derived, itemNames: rc.extraBindingKeys);
    }

    _writeIslandBindings(out, node, attributes, scope, rc, explicit);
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
    if (derived.rpcs.values.any(
      (rpc) => isPerItem(rpc['args']) || isPerItem(rpc['key']),
    )) {
      return;
    }

    // Nor is what belongs to an island around it part of its state.
    bool isLinked(String? source) =>
        source != null && island.links.keys.any(source.contains);
    if (derived.events.values.any((keys) => keys.any(isLinked)) ||
        derived.updates.values.any(isLinked) ||
        derived.rpcs.values.any((rpc) => rpc.values.any(isLinked))) {
      return;
    }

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

  /// Derives and writes `data-lahg-rpc` / `data-lahg-go` / `data-lahg-update` /
  /// `data-lahg-on` for one element; returns the derived maps so the
  /// island can record them for the hydration payload.
  ({
    Map<String, List<String>> events,
    Map<String, String> updates,
    Map<String, Map<String, String>> rpcs,
  })
  _writeIslandHandlers(
    StringSink out,
    List<ResolvedAttribute> attributes,
    RenderContext rc,
    Set<String> explicit,
  ) {
    final resolver = rc.resolver(this)!;
    final deriveUpdates =
        !explicit.contains('data-lahg-on') &&
        !explicit.contains('data-lahg-update');
    final deriveRpc = !explicit.contains('data-lahg-rpc');
    final deriveGo = !explicit.contains('data-lahg-go');

    final updates = <String, String>{};
    final events = <String, List<String>>{};
    final rpcs = <String, Map<String, String>>{};
    final navigations = <String, Map<String, String>>{};
    final programs = <String, List<_Step>>{};
    // For what is only tried.
    resolver.reads = [];
    // What was written by hand has the say.
    final mayRun = deriveUpdates && deriveRpc && deriveGo;
    var broken = false;

    for (final attribute in attributes) {
      if (!_isEventAttribute(attribute.name)) continue;
      final event = _eventName(attribute, rc);
      if (event == null) continue;
      final steps = resolver.stepsOf(attribute.value, attribute.scope);
      void warnUnknown() => rc.warnWithoutEffect(
        resolver.isEffect(attribute.value, attribute.scope)
            ? 'event handler ${attribute.name} is a setter, run() of an '
                  'action or a method of cycle.navigator, of an element or of '
                  'the window itself, which the browser runtime cannot '
                  'evaluate: call it in a function, as in {() => add.run()}'
            : 'event handler ${attribute.name} does something the browser '
                  'runtime cannot evaluate: it may change state, call the '
                  'server, open a page and use elements, also under conditions '
                  'and with constants, but not in loops or try, nor with values that '
                  'only the server can work out',
        attribute.value?.span,
        nested: true,
      );
      // Changes only the state, one new value for each part: most handlers.
      final simple = mayRun ? _HandlerAnalysis() : null;
      if (mayRun && _doesMore(steps, rc, event, simple!)) {
        final program = _HandlerProgram(this, rc, attribute.name, event);
        final nodes = resolver.programOf(attribute.value, attribute.scope);
        switch (nodes == null ? null : program.of(nodes, attribute.value)) {
          case []:
            continue;
          // As it would have been written without the rest.
          case [{'call': final Map<String, String> call}]:
            rpcs[event] = call;
            continue;
          case [{'go': final Map<String, String> page}]:
            navigations[event] = page;
            continue;
          case final done?:
            programs[event] = done;
            continue;
          case null when program.isReported:
            continue;
          case null
              when steps != null &&
                  steps.any((step) => _leavesIsland(step, resolver)):
            warnUnknown();
            continue;
          case null: // told below
        }
        simple.updates.clear();
      }
      final isSimple = simple != null && simple.updates.isNotEmpty;

      // `rpc('action', args)` owns its event outright — one event, one
      // mechanism.
      if (deriveRpc && steps != null && !isSimple) {
        final call = _rpcCall(steps, rc, attribute.name);
        if (call != null) {
          rpcs[event] = call;
          final effects = steps.where(
            (step) => resolver.effectWithin(step.expression, step.scope),
          );
          if (effects.length > 1) {
            rc.warnWithoutEffect(
              effects.any((step) => _navigationIn(step, resolver) != null)
                  ? 'event handler ${attribute.name} calls the server and '
                        'opens a page, and only the call happens: the page '
                        'would be gone before the answer is there'
                  : call.containsKey('into')
                  ? 'event handler ${attribute.name} runs an action, and '
                        'nothing else it does happens: the action has its own '
                        'state, and {data: setNote} as an option of '
                        'cycle.action() puts the answer into another one'
                  : 'event handler ${attribute.name} calls the server, and '
                        'nothing else it does happens: rpc(name, args, {data: '
                        'setNote, error: setError, busy: setBusy}) changes '
                        'the state meanwhile and after',
              attribute.value?.span,
              nested: true,
            );
          }
          continue;
        }
      }
      // The page is left, so what else the handler does would not be seen.
      if (deriveGo && steps != null && !isSimple) {
        final step = steps
            .where((step) => _navigationIn(step, resolver) != null)
            .firstOrNull;
        if (step != null) {
          final call = _navigationCall(step, rc, attribute.name);
          if (call != null) navigations[event] = call;
          if (steps
                  .where(
                    (step) =>
                        resolver.effectWithin(step.expression, step.scope),
                  )
                  .length >
              1) {
            rc.warnWithoutEffect(
              'event handler ${attribute.name} opens a page with '
              'cycle.navigator, and nothing else it does happens',
              attribute.value?.span,
              nested: true,
            );
          }
          continue;
        }
      }
      if (!deriveUpdates) continue;

      if (steps == null) {
        if (resolver.hasEffect(attribute.value, attribute.scope)) {
          broken = true;
          warnUnknown();
        }
        continue;
      }
      final analysis = isSimple ? simple : _HandlerAnalysis();
      if (!isSimple) {
        for (final step in steps) {
          _analyzeUpdate(step.expression, step.scope, rc, analysis);
        }
      }
      if (analysis.broken) {
        broken = true;
        rc.warnWithoutEffect(
          steps.any(
                (step) => resolver.navigatesWithin(step.expression, step.scope),
              )
              ? 'event handler ${attribute.name} opens a page in a way the '
                    'browser runtime cannot evaluate: call cycle.navigator '
                    'without a condition around it; the address may have one'
              : 'event handler ${attribute.name} updates island state in a '
                    'way the browser runtime cannot evaluate',
          attribute.value?.span,
          nested: true,
        );
        continue;
      }
      if (analysis.updates.isEmpty) continue;

      analysis.updates.forEach((key, source) {
        final previous = updates[key];
        // Two events may do different things to one part of the state: the
        // later one is then named together with its event.
        final name = previous == null || previous == source
            ? key
            : '$event $key';
        updates[name] = source;
        final keysForEvent = events[event] ??= <String>[];
        if (!keysForEvent.contains(key)) keysForEvent.add(key);
      });
    }

    if (rpcs.isNotEmpty) {
      out.write(' data-lahg-rpc="${escapeHtml(jsonEncode(rpcs))}"');
    }
    if (navigations.isNotEmpty) {
      out.write(' data-lahg-go="${escapeHtml(jsonEncode(navigations))}"');
    }
    if (programs.isNotEmpty) {
      out.write(' data-lahg-run="${escapeHtml(jsonEncode(programs))}"');
    }
    resolver.reads = null;
    final heard = {
      for (final names in [
        rpcs.keys,
        navigations.keys,
        programs.keys,
        if (!broken) events.keys,
      ])
        for (final name in names)
          if (!commonEvents.contains(name)) name,
    };
    if (heard.isNotEmpty) {
      out.write(' data-lahg-events="${heard.join(' ')}"');
    }
    // A broken update analysis means the browser cannot evaluate the
    // handler: the warning was already recorded, and the payload must not
    // invent a binding the runtime could not honour.
    if (broken || updates.isEmpty) {
      return (
        events: const <String, List<String>>{},
        updates: const <String, String>{},
        rpcs: rpcs,
      );
    }
    out.write(' data-lahg-update="${escapeHtml(_encode(updates))}"');
    out.write(' data-lahg-on="${escapeHtml(_encode(events))}"');
    return (events: events, updates: updates, rpcs: rpcs);
  }

  /// [entries], of texts or lists of texts, as JSON. Every element with a
  /// handler has some, and `jsonEncode` is slow to start.
  static String _encode(Map<String, Object> entries) {
    final out = StringBuffer();
    void text(String value) {
      for (var i = 0; i < value.length; i++) {
        final unit = value.codeUnitAt(i);
        if (unit < 0x20 || unit > 0x7e || unit == 0x22 || unit == 0x5c) {
          out.write(jsonEncode(value));
          return;
        }
      }
      out
        ..write('"')
        ..write(value)
        ..write('"');
    }

    var separator = '{';
    entries.forEach((key, value) {
      out.write(separator);
      separator = ',';
      text(key);
      out.write(':');
      if (value is String) return text(value);
      out.write('[');
      for (final (index, item) in (value as List<String>).indexed) {
        if (index > 0) out.write(',');
        text(item);
      }
      out.write(']');
    });
    if (entries.isEmpty) out.write('{');
    out.write('}');
    return out.toString();
  }

  /// Whether [step] calls the server or opens a page.
  bool _leavesIsland(HandlerStep step, BindingResolver resolver) =>
      _callsServer(step, resolver) || _navigationIn(step, resolver) != null;

  bool _callsServer(HandlerStep step, BindingResolver resolver) {
    final (:expression, :scope) = step;
    if (expression is! CallExpression) return false;
    return switch (expression.callee) {
          IdentifierExpression(name: 'rpc') => scope.lookup('rpc') == null,
          _ => false,
        } ||
        _serviceCallOf(expression, scope) != null ||
        resolver.actionRunBy(expression.callee, scope) != null;
  }

  /// Whether a handler that [BindingResolver.stepsOf] gave [steps] for needs
  /// `data-lahg-run`: when it does more than one call or a new value for each
  /// of several parts of the state. When it does not, and stays on the page,
  /// [analysis] has the new values.
  bool _doesMore(
    List<HandlerStep>? steps,
    RenderContext rc,
    String event,
    _HandlerAnalysis analysis,
  ) {
    if (steps == null) return true;
    final resolver = rc.resolver(this)!;
    // What only sets state is neither of the two below: no need to ask.
    final others = [
      for (final step in steps)
        if (step.expression case CallExpression(:final callee)
            when resolver.cellSetBy(callee, step.scope) == null)
          step,
    ];
    if (others.any((step) {
      final (:expression, :scope) = step;
      return expression is CallExpression &&
          (resolver.commands(expression.callee, scope) ||
              // A form is never sent when the island handles it.
              event != 'submit' && resolver.isPrevention(expression, scope));
    })) {
      return true;
    }
    if (others.any((step) => _leavesIsland(step, resolver))) {
      return steps
                  .where(
                    (step) =>
                        resolver.effectWithin(step.expression, step.scope),
                  )
                  .length >
              1 ||
          steps.any(
            (step) => resolver.readsElement(step.expression, step.scope),
          );
    }
    final handsStateOver = resolver.handsStateOver;
    final reads = resolver.reads = [];
    for (final step in steps) {
      _analyzeUpdate(step.expression, step.scope, rc, analysis);
    }
    return reads.isNotEmpty ||
        analysis.broken ||
        handsStateOver && analysis.updates.length > 1;
  }

  void _writeIslandBindings(
    StringSink out,
    JsxElementNode node,
    List<ResolvedAttribute> attributes,
    Scope scope,
    RenderContext rc,
    Set<String> explicit,
  ) {
    // `{count}` as the only child → the text node follows the state.
    if (!explicit.contains('data-lahg-bind') && node.children.length == 1) {
      final child = node.children.first;
      if (child is JsxExpressionContainerNode &&
          child.expression != null &&
          !child.spread) {
        final source = _isRepeated(child.expression!)
            ? null
            : _bindingSource(child.expression!, scope, rc);
        if (source != null) {
          out.write(' data-lahg-bind="${escapeHtml(source)}"');
        }
      }
    }

    String? valueSource;
    String? classSource;
    final attributeSources = <String, String>{};

    for (final attribute in attributes) {
      final name = attribute.name;
      final expression = attribute.value;
      if (expression == null) continue;
      if (_isEventAttribute(name)) continue;
      if (name == 'children' ||
          name == 'key' ||
          name == 'ref' ||
          name == 'dangerouslySetInnerHTML') {
        continue;
      }
      final source = _bindingSource(
        expression,
        attribute.scope,
        rc,
        isStyle: name == 'style',
      );
      _checkFollows(expression, attribute.scope, rc, isBound: source != null);
      if (source == null) continue;
      if (name == 'value') {
        valueSource ??= source;
      } else if (name == 'className' || name == 'class') {
        classSource ??= source;
      } else {
        attributeSources[_attributeRenames[name] ?? name] = source;
      }
    }

    if (valueSource != null && !explicit.contains('data-lahg-value')) {
      out.write(' data-lahg-value="${escapeHtml(valueSource)}"');
    }
    if (classSource != null && !explicit.contains('data-lahg-class')) {
      out.write(' data-lahg-class="${escapeHtml(classSource)}"');
    }
    if (attributeSources.isNotEmpty && !explicit.contains('data-lahg-attrs')) {
      out.write(' data-lahg-attrs="${escapeHtml(_encode(attributeSources))}"');
    }
  }

  /// Prints [expression] for the browser runtime.
  ///
  /// With [requireState] (the default, used for bindings) the expression
  /// must read at least one piece of island state — a static expression has
  /// nothing to re-evaluate. With it off (used for handler update values)
  /// an expression may read only the event (`setQ($event.target.value)`).
  ///
  /// Either way everything it reads must come down to island state, the event
  /// or, inside a component of the island, to what that one was given as
  /// props: the props of the island itself and free functions would be
  /// unresolvable client-side.
  String? _bindingSource(
    Expression expression,
    Scope scope,
    RenderContext rc, {
    bool requireState = true,
    bool isStyle = false,
  }) {
    final resolver = rc.resolver(this)!;
    final resolved = resolver.resolve(
      expression,
      scope,
      requireState: requireState,
      isStyle: isStyle,
    );
    if (requireState) {
      if (resolver.withoutValue case final state?) {
        final name = _sketch(state);
        rc.warnWithoutEffect(
          '{$name} is what cycle.state() returned, not what it holds: write '
          '{$name.value}',
          state.span ?? expression.span,
          nested: true,
        );
      } else if (resolved != null && resolver.hasStatus(resolved)) {
        final name = _sketch(expression);
        rc.warnWithoutEffect(
          '{$name} is a query or an action as a whole: use a part of it, such '
          'as {$name.data}, {$name.status} or {$name.isBusy}',
          expression.span,
          nested: true,
        );
      }
    }
    return resolved == null
        ? null
        : BindingResolver.printed(resolved, expression);
  }

  // -------------------------------------------------------------------------
  // Handler analysis: `() => setCount(count + 1)` →
  // data-lahg-update {"count": "count + 1"} + data-lahg-on {"click": [...]}
  // -------------------------------------------------------------------------

  /// `onKeyDown` → `keydown`, the event the browser runtime listens for;
  /// `null`, with a warning, when no element has such an event.
  String? _eventName(ResolvedAttribute attribute, RenderContext rc) {
    final written = attribute.name.substring(2);
    final event = eventNamed(written);
    if (event != null && domEvents[event] != DomReach.window) return event;
    // It may be the prop of a component, passed on without need.
    if (rc.resolver(this)!.hasEffect(attribute.value, attribute.scope)) {
      rc.warnWithoutEffect(
        event == null
            ? 'event handler ${attribute.name} never runs: no element has an '
                  'event "${written.toLowerCase()}"'
            : 'event handler ${attribute.name} never runs: $event happens to '
                  "the window, as in cycle.on('$event', () => …)",
        attribute.value?.span,
        nested: true,
      );
    }
    return null;
  }

  /// Writes what the components of [island] do on their own, which came up
  /// since the last element of it.
  void _writeReactions(StringSink out, Island island, RenderContext rc) {
    if (island.reactions.isEmpty) return;
    final reactions = island.reactions.toList();
    island.reactions.clear();
    final heard = <Map<String, Object>>[];
    final timers = <Map<String, Object>>[];
    for (final reaction in reactions) {
      final written = _writeReaction(reaction, rc);
      if (written == null) continue;
      (reaction.method == 'on' ? heard : timers).add(written);
    }
    if (heard.isNotEmpty) {
      out.write(' data-lahg-listen="${escapeHtml(jsonEncode(heard))}"');
    }
    if (timers.isNotEmpty) {
      out.write(' data-lahg-timers="${escapeHtml(jsonEncode(timers))}"');
    }
  }

  /// [reaction] for the browser; `null`, maybe with a warning, when it has
  /// nothing to do there.
  Map<String, Object>? _writeReaction(
    CycleReaction reaction,
    RenderContext rc,
  ) {
    final resolver = rc.resolver(this)!;
    final CycleReaction(:method, :event, :call, :scope) = reaction;
    final name = 'cycle.$method()';
    final [first, handler, ...more] = call.arguments;
    void warn(String message) =>
        rc.warnWithoutEffect(message, call.span, nested: true);

    final when = switch (more) {
      [] => null,
      [ObjectExpression(:final properties)] => properties['when'],
      _ => throw CycleUseException(
        '$name takes its options written in the call, as in '
        '{ when: isOpen.value }',
        span: call.span,
      ),
    };
    final time = method == 'on' ? null : first;
    final sources = <Expression, String>{};
    for (final value in [?time, ?when]) {
      final source = _bindingSource(value, scope, rc, requireState: false);
      if (source == null) {
        warn(
          '$name never happens, since the browser cannot evaluate '
          '{${_sketch(value)}}',
        );
        return null;
      }
      sources[value] = source;
    }

    resolver.reads = [];
    final program = _HandlerProgram(this, rc, name, event);
    final nodes = resolver.programOf(handler, scope);
    final steps = nodes == null ? null : program.of(nodes, handler);
    resolver.reads = null;
    if (steps == null) {
      if (!program.isReported) {
        warn(
          'the function given to $name does something the browser runtime '
          'cannot evaluate: it may do what an event handler may, but not in '
          'loops or try, nor with values that only the server can work out',
        );
      }
      return null;
    }
    if (steps.isEmpty) return null;
    final CycleReaction(:keys, :inside, :outside) = reaction;
    return {
      if (time == null) 'on': event else method: sources[time]!,
      if (keys.isNotEmpty) 'keys': keys,
      if (inside.isNotEmpty) 'inside': inside,
      if (outside.isNotEmpty) 'outside': outside,
      'when': ?sources[when],
      'steps': steps,
    };
  }

  /// React-style event attributes: `on` followed by an upper-case letter.
  static bool _isEventAttribute(String name) =>
      name.length > 2 &&
      name.startsWith('on') &&
      name.codeUnitAt(2) >= 65 &&
      name.codeUnitAt(2) <= 90;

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
    List<HandlerStep> steps,
    RenderContext rc,
    String attribute,
  ) {
    CallExpression? call;
    String? serviceName;
    String? methodName;
    var scope = Scope();
    for (final step in steps) {
      final statement = step.expression;
      scope = step.scope;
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
      if (statement is CallExpression) {
        final action = rc.resolver(this)!.actionRunBy(statement.callee, scope);
        if (action != null) {
          return _actionCall(action, statement, scope, rc, attribute);
        }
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
      final found = _rpcTargets(call.arguments.last, scope, rc);
      if (found == null) {
        rc.warnWithoutEffect(
          'event handler $attribute: the last argument of a server call names '
          'state setters — {data: setNote, error: setError, busy: setBusy}',
          call.span,
          nested: true,
        );
        return null;
      }
      targets = found;
    }
    final argumentCount = call.arguments.length - (targets.isEmpty ? 0 : 1);
    if (isService) {
      if (argumentCount != 1) {
        rc.warnWithoutEffect(
          'event handler $attribute: service method takes one args '
          'object — service(\'todos\').toggle({id: 1})',
          call.span,
          nested: true,
        );
        return null;
      }
      final args = _bindingSource(
        call.arguments.first,
        scope,
        rc,
        requireState: false,
      );
      if (args == null) {
        rc.warnWithoutEffect(
          'event handler $attribute: service method args may only read '
          'island state and list items',
          call.span,
          nested: true,
        );
        return null;
      }
      _checkFunction('$serviceName.$methodName', call.span, rc);
      return {'action': '$serviceName.$methodName', 'args': args, ...targets};
    }

    if (argumentCount != 2) {
      rc.warnWithoutEffect(
        'event handler $attribute: rpc() takes an action name and an args '
        'object — rpc(\'todos.toggle\', {id: 1})',
        call.span,
        nested: true,
      );
      return null;
    }
    final name = call.arguments.first;
    if (name is! LiteralExpression || name.value is! String) {
      rc.warnWithoutEffect(
        'event handler $attribute: rpc() action must be a string literal',
        call.span,
        nested: true,
      );
      return null;
    }
    final args = _bindingSource(
      call.arguments[1],
      scope,
      rc,
      requireState: false,
    );
    if (args == null) {
      rc.warnWithoutEffect(
        'event handler $attribute: rpc() args may only read island state '
        'and list items',
        call.span,
        nested: true,
      );
      return null;
    }
    _checkFunction(name.value as String, name.span ?? call.span, rc);
    return {'action': name.value as String, 'args': args, ...targets};
  }

  /// The method of `cycle.navigator` that [step] calls, or `null`.
  String? _navigationIn(HandlerStep step, BindingResolver resolver) =>
      switch (step.expression) {
        CallExpression(:final callee) => resolver.navigationBy(
          callee,
          step.scope,
        ),
        _ => null,
      };

  /// `cycle.navigator.to('/tasks/:id', { id: task.id })` → `{"method": "to",
  /// "address": "\"/tasks/:id\"", "values": "{id: task.id}"}`: what is written
  /// into `data-lahg-go`. As with [_rpcCall], address and values stay source,
  /// evaluated when the event happens.
  ///
  /// `null`, with a warning, for what the browser cannot evaluate.
  Map<String, String>? _navigationCall(
    HandlerStep step,
    RenderContext rc,
    String attribute,
  ) {
    final (:expression, :scope) = step;
    final CallExpression(:arguments, :span) = expression as CallExpression;
    final method = _navigationIn(step, rc.resolver(this)!)!;
    final name = 'cycle.navigator.$method()';
    if (method == 'back') {
      if (arguments.isEmpty) return const {'method': 'back'};
      throw CycleUseException(
        '$name takes nothing: it is the back button',
        span: span,
      );
    }
    if (method == 'setQuery') {
      final given = arguments.length == 1 ? arguments.single : null;
      final isWrong = switch (given) {
        null ||
        SpreadExpression() ||
        LiteralExpression() ||
        ArrayExpression() => true,
        ObjectExpression(:final properties) => properties.values.any(
          (value) => value is ObjectExpression || value is ArrayExpression,
        ),
        _ => false, // known in the browser
      };
      if (isWrong) {
        throw CycleUseException(
          '$name takes an object of texts, numbers and booleans, such as '
          "{ filter: 'done' }; null takes one out of the address",
          span: given?.span ?? span,
        );
      }
      final values = _bindingSource(given!, scope, rc, requireState: false);
      if (values != null) return {'method': method, 'values': values};
      return _unreadable(name, span, rc, attribute);
    }
    if (arguments.isEmpty ||
        arguments.length > 2 ||
        arguments.any((argument) => argument is SpreadExpression)) {
      throw CycleUseException(
        '$name takes an address and the values for it, such as '
        "$method('/tasks/:id', { id: task.id })",
        span: span,
      );
    }
    final [address, ...rest] = arguments;
    final values = rest.firstOrNull;
    if (address case LiteralExpression(value: final written)) {
      _checkAddress(name, written, address.span ?? span, rc);
      _checkAddressValues(
        name,
        written as String,
        values,
        values?.span ?? span,
      );
    }

    final target = _bindingSource(address, scope, rc, requireState: false);
    final filled = values == null
        ? null
        : _bindingSource(values, scope, rc, requireState: false);
    if (target == null || values != null && filled == null) {
      return _unreadable(name, span, rc, attribute);
    }
    return {'method': method, 'address': target, 'values': ?filled};
  }

  /// Refuses an address that is [written] in a page and leads to another
  /// site, and warns about one where nothing answers.
  void _checkAddress(
    String name,
    Object? written,
    SourceSpan? span,
    RenderContext rc,
  ) {
    if (written is! String || !isRootedAddress(written)) {
      throw CycleUseException(
        '$name takes an address of this site, such as "/tasks": use '
        '<a href="…"> for other sites',
        span: span,
      );
    }
    final problem = rc.checkedAddresses.putIfAbsent(
      written,
      () => runtime.checkAddress?.call(written),
    );
    if (problem != null) _warnAt(problem, span, rc);
  }

  static Null _unreadable(
    String name,
    SourceSpan? span,
    RenderContext rc,
    String attribute,
  ) {
    rc.warnWithoutEffect(
      'event handler $attribute: $name may only read island state and list '
      'items',
      span,
      nested: true,
    );
  }

  /// Whether [values], as they are written, are those that [address] has
  /// places for.
  static void _checkAddressValues(
    String name,
    String address,
    Expression? values,
    SourceSpan? span,
  ) {
    final places = addressParameters(address);
    final given = switch (values) {
      null => const <String>{},
      ObjectExpression(:final properties) => properties.keys.toSet(),
      _ => null, // known in the browser
    };
    if (given == null) return;
    if (places.difference(given).firstOrNull case final missing?) {
      throw CycleUseException(
        '$name needs a value for ":$missing" of "$address": '
        '{ $missing: task.$missing }',
        span: span,
      );
    }
    if (given.difference(places).firstOrNull case final extra?) {
      throw CycleUseException(
        '$name: "$address" has no place ":$extra"',
        span: span,
      );
    }
  }

  /// Checks the names of server functions in a call of `cycle.query`,
  /// `cycle.action` or `cycle.service('…').call`.
  void _checkCycleCall(
    Object? target,
    Object? key,
    CallExpression call,
    List<Object?> args,
    RenderContext rc,
  ) {
    if (args.firstOrNull case final String name) {
      final span = call.arguments.first.span ?? call.span;
      if (target is CycleServiceStub && key == 'call') {
        _checkFunction('${target.name}.$name', span, rc);
      }
      if (target is! UICycle || key != 'query' && key != 'action') return;
      _checkFunction(name, span, rc);
      if (key == 'query') return;
    }
    if (target is! UICycle || key != 'action') return;
    if (args.elementAtOrNull(1) case {'reload': final reload?}) {
      final written = switch (call.arguments.elementAtOrNull(1)) {
        ObjectExpression(:final properties) => properties['reload'],
        _ => null,
      };
      final names = reload is List ? reload : [reload];
      for (final (i, name) in names.indexed) {
        if (name is! String) continue;
        final place = written is ArrayExpression
            ? written.elements.elementAtOrNull(i)
            : written;
        _checkFunction(name, place?.span ?? written?.span ?? call.span, rc);
      }
    }
  }

  /// Remembers that [call] declares the state [share] with the value [first],
  /// and warns when another component said something else.
  void _checkShared(
    String share,
    CallExpression call,
    Object? first,
    bool isKept,
    RenderContext rc,
  ) {
    final known = rc.shared[share];
    if (known == null || rc.isTemplate) return;
    final written = call.arguments.firstOrNull;
    final isWritten = written == null || _isWritten(written);
    final isFirst = known.places.isEmpty;
    known.places.add(call.span);
    if (isFirst) {
      known
        ..isWritten = isWritten
        ..isKept = isKept;
      return;
    }
    if (isKept != known.isKept) {
      final place = _placeOf(known.places.first);
      _warnShared(
        'cycle.state() with share "$share" has keep: true in one place and not '
        'in another${place == null ? '' : ' ($place)'}. Write the same in both',
        call.span,
        rc,
      );
    }
    // Without the data of the page, only what stands there can be compared.
    if (rc.samples != null && !(isWritten && known.isWritten)) return;
    if (_isSame(first, known.value)) return;
    final place = _placeOf(known.places.first);
    _warnShared(
      'cycle.state() with share "$share" has another first value than the one '
      'rendered before it${place == null ? '' : ' ($place)'}, and that one '
      'counts. Write the same in both',
      call.span,
      rc,
    );
  }

  /// Whether [expression] is a value that stands in the source.
  static bool _isWritten(Expression expression) => switch (expression) {
    LiteralExpression() => true,
    ArrayExpression() || ObjectExpression() || UnaryExpression() => childrenOf(
      expression,
    ).every((child) => child is Expression && _isWritten(child)),
    _ => false,
  };

  static bool _isSame(Object? a, Object? b) {
    if (identical(a, b) || a == b) return true;
    if (a is List && b is List) {
      return a.length == b.length &&
          a.indexed.every((item) => _isSame(item.$2, b[item.$1]));
    }
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.entries.every(
            (entry) =>
                b.containsKey(entry.key) && _isSame(entry.value, b[entry.key]),
          );
    }
    return false;
  }

  /// Warns about a name of shared state that one place alone uses, when it is
  /// nearly that of another: it is probably misspelled.
  void checkSharedNames(RenderContext rc) {
    String letters(String name) => name.replaceAll(RegExp('[0-9]'), '');
    final reported = <String>{};
    for (final MapEntry(key: name, value: state) in rc.shared.entries) {
      // What is kept may have its other place on another page.
      if (state.places.length != 1 || state.isKept) continue;
      final close = closestName(name, [
        for (final other in rc.shared.keys)
          // `tab-1` and `tab-2` are meant.
          if (other != name && letters(other) != letters(name)) other,
      ]);
      if (close == null || reported.contains(close)) continue;
      reported.add(name);
      _warnShared(
        'no other component shares the state "$name", did you mean "$close"?',
        state.places.single,
        rc,
      );
    }
  }

  void _warnShared(String problem, SourceSpan? span, RenderContext rc) {
    _warnAt(problem, span, rc);
    rc.withoutEffect.add((problem, span));
  }

  /// Warns when the server knows no function [name], written at [span].
  void _checkFunction(String name, SourceSpan? span, RenderContext rc) {
    final problem = runtime.checkServerFunction?.call(name);
    if (problem != null) _warnAt(problem, span, rc);
  }

  /// Warns about [problem], and says where in the source it is.
  void _warnAt(String problem, SourceSpan? span, RenderContext rc) {
    final place = _placeOf(span);
    rc.warn(place == null ? problem : '$problem ($place)');
  }

  /// [span] as somebody looks for it: `views/tasks.lah:3:28`.
  String? _placeOf(SourceSpan? span) {
    if (span == null) return null;
    final file = span.file;
    return '${file == null ? '' : '${runtime._displayPath(file)}:'}'
        '${span.start.line}:${span.start.column}';
  }

  /// `add.run({title: title})` → what [_rpcCall] gives for `rpc()`, and
  /// `into`, the state that says how it goes; of `finish.of(task.id)` also the
  /// `key`, as a source like `args`.
  Map<String, String>? _actionCall(
    ResolvedAction action,
    CallExpression call,
    Scope scope,
    RenderContext rc,
    String attribute,
  ) {
    final binding = action.cell.action!;
    final arguments = call.arguments;
    final args = arguments.isEmpty
        ? '{}'
        : arguments.length > 1 || arguments.first is SpreadExpression
        ? null
        : _bindingSource(arguments.first, scope, rc, requireState: false);
    final key = switch (action.key) {
      null => null,
      final key => _bindingSource(key, action.scope, rc, requireState: false),
    };
    if (args == null || action.key != null && key == null) {
      rc.warnWithoutEffect(
        "event handler $attribute: run() of cycle.action('${binding.name}') "
        'takes one object, and may only read island state and list items',
        call.span,
        nested: true,
      );
      return null;
    }
    final resolver = rc.resolver(this)!;
    final into = resolver.keyOf(action.cell);
    if (into == null) {
      rc.warnWithoutEffect(
        "event handler $attribute: cycle.action('${binding.name}') belongs to "
        'a component that is not around this one',
        call.span,
        nested: true,
      );
      return null;
    }
    final reset = [
      for (final name in binding.reset)
        switch (binding.cellNamed?.call(name)) {
          final cell? when !cell.hasStatus && resolver.keyOf(cell) != null =>
            resolver.keyOf(cell),
          _ => throw CycleUseException(
            "cycle.action('${binding.name}', …): reset names \"$name\", which is "
            'no state of this component',
          ),
        },
    ];
    final expect = binding.expected[resolver.island] ??= _expected(
      binding,
      call,
      rc,
    );
    return {
      'action': binding.name,
      'args': args,
      'into': into,
      'key': ?key,
      'data': ?switch (binding.data) {
        null => null,
        final cell => resolver.keyOf(cell),
      },
      if (reset.isNotEmpty) 'reset': reset.join(' '),
      if (binding.reload.isNotEmpty) 'reload': binding.reload.join(' '),
      'open': ?binding.open,
      ...expect,
    };
  }

  /// What [binding] expects of state and queries, as `expect:` and their keys in
  /// this island.
  Map<String, String> _expected(
    ActionBinding binding,
    CallExpression call,
    RenderContext rc,
  ) {
    final resolver = rc.resolver(this)!;
    final sources = <String, String>{};
    binding.expect.forEach((name, change) {
      final cell = binding.cellNamed?.call(name);
      final key = cell == null || cell.action != null
          ? null
          : resolver.keyOf(cell);
      if (key == null) {
        throw CycleUseException(
          "cycle.action('${binding.name}', …): expect names \"$name\", which "
          'is no state and no query of this component',
        );
      }
      final value = resolver.expected(change);
      final source = value == null ? null : printExpression(value);
      if (source == null) {
        rc.warnWithoutEffect(
          "what cycle.action('${binding.name}') expects of \"$name\" is not "
          'shown before the answer, since the browser cannot evaluate it',
          call.span,
        );
        return;
      }
      sources['expect:$key${cell!.hasStatus ? '.data' : ''}'] = source;
    });
    return sources;
  }

  /// `{data: setNote, error: setError}` → `{data: note, error: error}`: the
  /// state keys the outcome of a server call is written to, or `null` when
  /// [expression] is anything else.
  Map<String, String>? _rpcTargets(
    Expression expression,
    Scope scope,
    RenderContext rc,
  ) {
    if (expression is! ObjectExpression || expression.properties.isEmpty) {
      return null;
    }
    final targets = <String, String>{};
    for (final MapEntry(key: name, :value) in expression.properties.entries) {
      if (!const {'data', 'error', 'busy'}.contains(name)) return null;
      final resolver = rc.resolver(this)!;
      final cell = resolver.cellSetBy(value, scope);
      final key = cell == null ? null : resolver.keyOf(cell);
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
    Scope scope,
    RenderContext rc,
    _HandlerAnalysis analysis,
  ) {
    final resolver = rc.resolver(this)!;

    void update(String key, Expression value) {
      final next = value is SpreadExpression
          ? null
          : resolver.resolve(
              value,
              scope,
              requireState: false,
              isNewState: true,
            );
      final source = next == null ? null : BindingResolver.printed(next, value);
      if (source == null) {
        analysis.broken = true;
      } else {
        _recordUpdate(analysis, key, source);
      }
    }

    final cell = expression is CallExpression
        ? resolver.cellSetBy(expression.callee, scope)
        : null;
    switch (expression) {
      // `setCount(value)`, or `count.set(value)` for UICycle state. Other
      // calls are left to the server-side handler (or dropped silently).
      case CallExpression(:final arguments) when cell != null:
        final value = arguments.firstOrNull;
        if (value is SpreadExpression) {
          analysis.broken = true;
          return;
        }
        final key = resolver.keyOf(cell);
        if (key == null) {
          analysis.broken = true;
          return;
        }
        final function = cell.reducer ?? _functionIn(value, scope, rc);
        if (function == null) {
          update(key, value ?? const LiteralExpression(null));
          return;
        }
        final next = resolver.next(
          cell,
          function,
          cell.reducer == null ? null : value,
          scope,
        );
        final source = next == null ? null : printExpression(next);
        if (source == null) {
          analysis.broken = true;
        } else {
          _recordUpdate(analysis, key, source, again: true);
        }
      case AssignmentExpression(:final target, :final operator, :final value):
        final key = resolver.stateKey(target, scope);
        if (key == null) return;
        update(key, valueAssigned(operator, target, value));
      case UpdateExpression(:final target, :final operator):
        final key = resolver.stateKey(target, scope);
        if (key == null) return;
        final sign = operator == '++' ? '+' : '-';
        _recordUpdate(analysis, key, '$key $sign 1', again: true);
      case CallExpression(callee: IdentifierExpression(name: 'rpc'))
          when scope.lookup('rpc') == null:
        return; // malformed, which was reported
      case final CallExpression call
          when _serviceCallOf(call, scope) != null ||
              resolver.actionRunBy(call.callee, scope) != null:
        return;
      default:
        // `start(() => setCount(1))`, `ok || setCount(1)`: never silently.
        if (resolver.effectWithin(expression, scope)) analysis.broken = true;
    }
  }

  /// The function [node] is or names, for `setCount((count) => count + 1)`.
  FunctionClosure? _functionIn(
    Expression? node,
    Scope scope,
    RenderContext rc,
  ) {
    if (node is! ArrowFunctionExpression && node is! IdentifierExpression) {
      return null;
    }
    final value = evalExpr(node!, scope, rc);
    return value is FunctionClosure ? value : null;
  }

  /// Each part of the state gets one new value per event. [again] says that
  /// doing the same twice is not the same as doing it once.
  void _recordUpdate(
    _HandlerAnalysis analysis,
    String key,
    String source, {
    bool again = false,
  }) {
    final previous = analysis.updates[key];
    if (previous != null && (again || previous != source)) {
      analysis.broken = true;
      return;
    }
    analysis.updates[key] = source;
  }

  // -------------------------------------------------------------------------
  // Shared helpers
  // -------------------------------------------------------------------------

  bool isCallable(Object? value) =>
      value is FunctionClosure || value is LahgFunction || value is Function;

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

  /// Whether what is written to [out] leaves before everything is rendered.
  bool isSent(StringSink out) => flush != null && identical(out, this.out);

  /// Called when [out] will not grow until [value] is there. Parts that are
  /// collected elsewhere are not finished, so nothing leaves until they are.
  Future<void>? beforeWait(Future<Object?> value, StringSink out) {
    if (!isSent(out)) return null;
    // It may fail before it is awaited, which is not unhandled for that.
    value.ignore();
    return flush!();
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

  /// The branch to show, `null` for none.
  final Expression? live;
  final List<({int index, Expression value})> branches;
}

class _EachPlan {
  const _EachPlan({
    required this.source,
    required this.sourceExpr,
    required this.names,
    required this.body,
    required this.keyExpr,
    required this.keyExprAst,
  });

  final String source;
  final Expression sourceExpr;
  final _RowNames names;
  final Expression body;
  final String? keyExpr;
  final Expression? keyExprAst;
}

/// What the rows of a list call their item and its index.
class _RowNames {
  const _RowNames({
    required this.item,
    required this.index,
    required this.writtenItem,
    required this.writtenIndex,
    required this.pattern,
  });

  /// In the browser.
  final String item;
  final String? index;

  /// In the source; `null` for an item only a [pattern] is taken out of.
  final String? writtenItem;
  final String? writtenIndex;

  /// The names taken out of an item, for `({ id, name }) => …`.
  final List<Param> pattern;
}

/// What a component uses of `cycle` that only the browser has.
class _BrowserUses {
  const _BrowserUses({required this.isAny, required this.window});

  factory _BrowserUses.of(FunctionClosure function) {
    final search = _BrowserUseSearch()..visit(function);
    return _BrowserUses(
      isAny: search.isAny,
      window: search.isWhole ? windowValues.keys.toSet() : search.window,
    );
  }

  static const none = _BrowserUses(isAny: false, window: {});

  final bool isAny;

  /// The values of `cycle.window` that may be read.
  final Set<String> window;
}

class _BrowserUseSearch {
  bool isAny = false;
  final Set<String> window = {};

  /// Whether the window is used in another way than for a value of it.
  bool isWhole = false;

  final Set<Object> _seen = Set.identity();

  void visit(FunctionClosure function, [bool isComponent = true]) {
    if (!_seen.add(function.body)) return;
    // What `cycle` is called, and the window.
    final cycles = {
      'cycle',
      for (final param in function.params)
        if (!param.destructured && (!isComponent || param.argIndex == 1))
          param.name,
    };
    final windows = {
      for (final param in function.params)
        if (param.binding?.key == 'window' && param.argIndex == 1) param.name,
    };

    bool isWindow(Object? node) => switch (node) {
      MemberExpression(
        object: IdentifierExpression(:final name),
        property: LiteralExpression(value: 'window'),
        computed: false,
      ) =>
        cycles.contains(name),
      IdentifierExpression(:final name) => windows.contains(name),
      _ => false,
    };

    void look(Object node) {
      switch (node) {
        case VariableDeclaration(:final name?, :final initializer)
            when isWindow(initializer):
          windows.add(name);
          isAny = true;
          return;
        case VariableDeclaration(:final pattern?, :final initializer)
            when isWindow(initializer):
          isAny = true;
          for (final binding in pattern) {
            _use(binding.rest == null ? binding.key : null);
          }
          return;
        case VariableDeclaration(
              :final pattern?,
              initializer: IdentifierExpression(:final name),
            )
            when cycles.contains(name):
          for (final binding in pattern) {
            if (binding.key == 'window') windows.add(binding.name);
            if (binding.key == 'navigator') isAny = true;
          }
          return;
        case MemberExpression(
              :final object,
              property: LiteralExpression(value: final String key),
              computed: false,
            )
            when isWindow(object):
          isAny = true;
          return _use(key);
        case MemberExpression(property: LiteralExpression(value: 'navigator')):
          isAny = true;
        case MemberExpression(
              object: IdentifierExpression(:final name),
              property: LiteralExpression(
                value: 'element' || 'on' || 'after' || 'every',
              ),
            )
            when cycles.contains(name):
          isAny = true;
        // `e.target.select()`
        case MemberExpression(
              object: MemberExpression(
                property: LiteralExpression(value: 'target' || 'currentTarget'),
              ),
              property: LiteralExpression(value: final String method),
            )
            when elementMethods.containsKey(method):
          isAny = true;
        case IdentifierExpression(:final name):
          if (windows.contains(name)) isWhole = isAny = true;
          if (function.scope.contains(name)) {
            final value = function.scope.lookup(name);
            if (value is FunctionClosure) visit(value, false);
          }
        case MemberExpression() when isWindow(node):
          isWhole = isAny = true;
        default:
      }
      childrenOf(node).forEach(look);
    }

    switch (function.body) {
      case final List<Object?> body:
        for (final statement in body) {
          look(statement!);
        }
      case final body:
        look(body);
    }
  }

  void _use(String? name) {
    if (name == null) {
      isWhole = true;
    } else if (windowValues.containsKey(name)) {
      window.add(name);
    }
  }
}

/// One step of `data-lahg-run`, as the browser runtime reads it.
typedef _Step = Map<String, Object>;

/// Writes the steps of one handler for the browser.
class _HandlerProgram {
  _HandlerProgram(this._evaluator, this._rc, this._attribute, this._event);

  final Evaluator _evaluator;
  final RenderContext _rc;

  /// The attribute with the handler, for messages.
  final String _attribute;

  /// The event it handles; empty for a timer.
  final String _event;

  late final BindingResolver _resolver = _rc.resolver(_evaluator)!;

  /// Whether what the browser cannot evaluate was warned about.
  bool isReported = false;

  bool _opensPages = true;

  /// The steps for [nodes], which [handler] does; `null` when the browser
  /// cannot evaluate something in it.
  List<_Step>? of(List<HandlerNode> nodes, Expression? handler) {
    var steps = _all(nodes);
    if (steps != null && _callsAndOpens(steps)) {
      _rc.warnWithoutEffect(
        'event handler $_attribute calls the server and opens a page, and '
        'only the call happens: the page would be gone before the answer is '
        'there. The option open of cycle.action() opens one after a success',
        handler?.span,
        nested: true,
      );
      _opensPages = false;
      steps = _all(nodes);
    }
    if (steps != null) _dropUnused(steps);
    return steps;
  }

  List<_Step>? _all(List<HandlerNode> nodes) {
    final steps = <_Step>[];

    /// What [write] gives, after the steps that read what is in it.
    T reading<T>(T Function() write) {
      final reads = _resolver.reads = [];
      final written = write();
      steps.addAll(reads);
      return written;
    }

    for (final node in nodes) {
      switch (node) {
        case DoNode(:final step)
            when _resolver.isPrevention(step.expression, step.scope):
          if (passiveEvents.contains(_event)) {
            _rc.warnWithoutEffect(
              '$_attribute calls preventDefault(), but the browser does not '
              'wait for the handlers of $_event: use touch-action or '
              'overscroll-behavior in the style of the element',
              step.expression.span,
              nested: true,
            );
          } else if (_event.isNotEmpty && _event != 'submit') {
            steps.add({'prevent': true});
          }
        case DoNode(step: (expression: final CallExpression call, :final scope))
            when _resolver.commands(call.callee, scope):
          final command = reading(() => _command(call, scope));
          if (command == null) return null;
          steps.add(command);
        case DoNode(:final step):
          if (_evaluator._callsServer(step, _resolver)) {
            final call = reading(
              () => _evaluator._rpcCall([step], _rc, _attribute),
            );
            if (call == null) return _reported();
            steps.add({'call': call});
          } else if (_evaluator._navigationIn(step, _resolver) != null) {
            final page = reading(
              () => _evaluator._navigationCall(step, _rc, _attribute),
            );
            if (page == null) return _reported();
            if (_opensPages) steps.add({'go': page});
          } else {
            final analysis = _HandlerAnalysis();
            reading(
              () => _evaluator._analyzeUpdate(
                step.expression,
                step.scope,
                _rc,
                analysis,
              ),
            );
            if (analysis.broken) return null;
            analysis.updates.forEach(
              (key, source) => steps.add({'set': key, 'to': source}),
            );
          }
        case HoldNode(:final name, :final value, :final scope):
          final kept = reading(
            () => _resolver.resolve(
              value,
              scope,
              requireState: false,
              isNewState: true,
            ),
          );
          final source = kept == null ? null : printExpression(kept);
          if (source == null) return null;
          steps.add({'let': name, 'to': source});
        case ChoiceNode(:final test, :final scope):
          final then = _all(node.then);
          final otherwise = _all(node.otherwise);
          if (then == null || otherwise == null) return null;
          if (then.isEmpty && otherwise.isEmpty) continue;
          final chosen = reading(
            () => _resolver.resolve(test, scope, requireState: false),
          );
          if (chosen case LiteralExpression(:final value)) {
            steps.addAll(isTruthy(value) ? then : otherwise);
            continue;
          }
          final source = chosen == null ? null : printExpression(chosen);
          if (source == null) return null;
          steps.add({
            'if': source,
            'then': then,
            if (otherwise.isNotEmpty) 'else': otherwise,
          });
        case CalledNode(:final nodes):
          final called = _all(nodes);
          if (called == null) return null;
          steps.add({'do': called});
        case StopNode():
          steps.add({'stop': true});
      }
    }
    return steps;
  }

  Null _reported() {
    isReported = true;
  }

  /// The step for [call], which does something with an element or the window;
  /// `null` when the browser cannot evaluate what it is given.
  _Step? _command(CallExpression call, Scope scope) {
    final CallExpression(:callee, :arguments) = call;
    final onElement = _resolver.elementMethodBy(callee, scope);
    final name = onElement?.method ?? _resolver.windowMethodBy(callee, scope)!;
    final method = (onElement == null ? windowMethods : elementMethods)[name]!;
    if (_problemWith(name, method, arguments, scope) case final problem?) {
      throw CycleUseException(
        '${onElement == null ? 'cycle.window.$name()' : '$name() of an element'} '
        '$problem',
        span: call.span,
      );
    }
    final source = arguments.isEmpty
        ? null
        : _resolver.argumentsOf(arguments, scope);
    if (arguments.isNotEmpty && source == null) return null;
    if (onElement == null) return {'window': name, 'with': ?source};
    final element = _resolver.sourceOf(onElement.element);
    return element == null ? null : {'dom': name, ...element, 'with': ?source};
  }

  /// What is wrong with the [arguments] given to [method], or `null`.
  String? _problemWith(
    String name,
    DomMethod method,
    List<Expression> arguments,
    Scope scope,
  ) {
    if (arguments.any((argument) => argument is SpreadExpression)) {
      return 'takes its arguments one by one';
    }
    if (method.problemWith(arguments.length) case final problem?) {
      return problem;
    }
    if (arguments.firstOrNull case ObjectExpression(:final properties)) {
      return method.problemWithOptions(properties.keys);
    }
    if (name != 'placeBy') return null;
    if (_resolver.elementBy(arguments.first, scope) == null) {
      return 'takes the element to be next to, such as (${method.example})';
    }
    return switch (arguments.elementAtOrNull(1)) {
      LiteralExpression(:final value) when !placementSides.contains(value) =>
        'has no side "$value": it takes ${placementSides.join(', ')}',
      _ => null,
    };
  }

  static List<_Step> _part(_Step step, String name) =>
      step[name] as List<_Step>? ?? const [];

  /// Whether [steps] may both call the server and open a page, one after the
  /// other.
  static bool _callsAndOpens(List<_Step> steps) {
    const calls = 1, opens = 2;
    var both = false;

    /// What may have been done at the end of [steps], and where they stop.
    ({Set<int> end, Set<int> stops}) walk(List<_Step> steps, Set<int> before) {
      var now = before;
      final stops = <int>{};
      for (final step in steps) {
        if (step.containsKey('call')) now = {for (final it in now) it | calls};
        if (step.containsKey('go')) now = {for (final it in now) it | opens};
        if (step.containsKey('if')) {
          final then = walk(_part(step, 'then'), now);
          final otherwise = walk(_part(step, 'else'), now);
          now = {...then.end, ...otherwise.end};
          stops.addAll({...then.stops, ...otherwise.stops});
        }
        if (step.containsKey('do')) {
          final called = walk(_part(step, 'do'), now);
          now = {...called.end, ...called.stops};
        }
        both = both || now.contains(calls | opens);
        if (step.containsKey('stop')) {
          return (end: const {}, stops: {...stops, ...now});
        }
      }
      return (end: now, stops: stops);
    }

    walk(steps, {0});
    return both;
  }

  /// Takes out what is kept and never read.
  static void _dropUnused(List<_Step> steps) {
    bool drop(List<_Step> part, String all) {
      final before = part.length;
      part.removeWhere((step) {
        final name = step['let'];
        return name is String &&
            !RegExp('(?<!"let":")\\$name(?!\\d)').hasMatch(all);
      });
      var isChanged = part.length != before;
      for (final step in part) {
        for (final name in const ['then', 'else', 'do']) {
          if (step[name] case final List<_Step> inner) {
            isChanged = drop(inner, all) || isChanged;
          }
        }
      }
      return isChanged;
    }

    while (drop(steps, jsonEncode(steps))) {}
  }
}

/// The derivable updates of one event handler.
class _HandlerAnalysis {
  /// Island state key → expression the browser runtime evaluates.
  final Map<String, String> updates = <String, String>{};

  /// Set when a setter was used in a way that cannot be serialised.
  bool broken = false;
}
