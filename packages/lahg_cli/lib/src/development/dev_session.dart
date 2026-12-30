/// `lahg dev`: keeps the application running while its source changes.
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../production/browser_assets.dart';
import '../diagnostics/problem.dart';
import '../exit_codes.dart';
import '../logging/logger.dart';
import '../project/app_plugins.dart';
import '../project/module_check.dart';
import '../project/project.dart';
import 'app_process.dart';
import 'fallback_server.dart';
import 'source_watcher.dart';

/// One run of `lahg dev`.
///
/// Two things happen when files change, independently:
///
/// * Modules, styles and static files are read by the running server anyway.
///   They are checked here, and browsers are told.
/// * Dart code needs a new process. It is started next to the running one,
///   which goes on serving until the new code has compiled: an application
///   that does not compile leaves the last one that did in place. A change
///   during that time makes the attempt pointless, so it is dropped.
class DevSession {
  DevSession(this._project, {required this.logger, this.reload, this.onReady});

  Project _project;
  final Logger logger;

  /// Reads the project again after its pubspec changed.
  final Project Function()? reload;

  /// Called once, when the application first serves.
  final void Function(String url)? onReady;

  final Completer<int> _done = Completer();

  late ModuleCheck _modules;

  /// The plugins that change modules, `null` when there are none — or when
  /// they do not work, which is one of [_pluginProblems].
  AppPlugins? _plugins;
  List<Problem> _pluginProblems = const [];
  SourceWatcher? _watcher;
  Future<(File, File)>? _scripts;

  /// The application that serves, or is about to.
  AppProcess? _app;

  /// The next one, while it compiles.
  AppProcess? _candidate;
  FallbackServer? _fallback;

  /// Numbers the attempts to start the application; only the last counts.
  int _attempt = 0;

  /// Replacing the server happens one at a time.
  Future<void> _replacing = Future.value();

  /// Attempts that were dropped and are not gone yet.
  final Set<Future<void>> _discarding = {};

  List<Problem> _configProblems = const [];
  List<Problem> _appProblems = const [];
  List<Problem> _moduleProblems = const [];

  /// Failures of the running application outside of a request. They are
  /// about the past, so the next change clears them.
  List<Problem> _runtimeProblems = const [];
  List<Problem> _reported = const [];

  /// Modules that changed since browsers last got a working version.
  final Changes _unseen = {};

  int? _port;
  String? _url;
  bool _ready = false;
  bool _stopping = false;

  /// Address of the server, once there is one.
  String? get url => _url;

  /// What is wrong with the application at the moment.
  List<Problem> get problems => [
    ..._configProblems,
    ..._pluginProblems,
    ..._appProblems,
    ..._runtimeProblems,
    ..._moduleProblems.where((problem) => problem.isError),
  ];

  /// Runs until [stop] is called or going on is impossible. Completes with
  /// the exit code.
  Future<int> run() async {
    try {
      _project.checkRunnable(onRemark: logger.warn);
      _project.requirePackage('lahg_cli');
      logger.info('starting ${_project.name}');
      _modules = ModuleCheck(_project);
      await _startPlugins();
      _moduleProblems = await _checkModules();
      final scripts = _scripts = _buildScripts();
      scripts.ignore(); // awaited where it is needed
      await _watch();
      await _start();
    } catch (error) {
      _end(error);
    }
    final code = await _done.future;
    await stop();
    return code;
  }

  Future<void> _startPlugins() async {
    final old = _plugins;
    _plugins = null;
    _pluginProblems = const [];
    // Their results are not what the new ones would say.
    if (old != null) _modules = ModuleCheck(_project);
    await old?.close();
    if (_stopping) return;
    try {
      _plugins = await AppPlugins.start(_project, logger);
    } on CliException catch (error) {
      _pluginProblems = [
        Problem(
          kind: ProblemKind.configuration,
          message: error.message,
          file: _project.config.plugins,
          suggestion: error.hint,
        ),
      ];
    }
  }

  /// Without plugins this does not wait for anything. What modules look like
  /// to the compiler is not known while the plugins do not work.
  FutureOr<List<Problem>> _checkModules() {
    if (_pluginProblems.isNotEmpty) return const [];
    return _plugins == null ? _modules.run() : _checkWithPlugins();
  }

  Future<List<Problem>> _checkWithPlugins() async {
    try {
      return await _modules.runWith(_plugins);
    } on CliException catch (error) {
      _pluginProblems = [
        Problem(
          kind: ProblemKind.compile,
          message: error.message,
          file: _project.config.plugins,
        ),
      ];
      return const [];
    }
  }

  Future<(File, File)> _buildScripts() =>
      (buildClientRuntime(_project), buildDevClient(_project)).wait.onError<
        ParallelWaitError<(File?, File?), (AsyncError?, AsyncError?)>
      >((error, _) => throw (error.errors.$1 ?? error.errors.$2)!.error);

  void _end(Object error) {
    if (_done.isCompleted) return;
    if (error is CliException) {
      logger.error(
        [
          error.message,
          if (error.hint != null) 'Hint: ${error.hint}',
        ].join('\n'),
      );
      _done.complete(error.exitCode);
    } else {
      _done.completeError(error);
    }
  }

  /// Stops the application and everything around it. Safe to call twice.
  Future<void> stop() => _stopped ??= _stop();
  Future<void>? _stopped;

  Future<void> _stop() async {
    _stopping = true;
    _attempt++;
    logger.debug('stopping');
    await _watcher?.close();
    if (_candidate case final candidate?) _discard(candidate);
    await _replacing;
    await _app?.stop();
    await _fallback?.close();
    await _changing;
    await _plugins?.close();
    await Future.wait(_discarding.toList());
    if (_ready) logger.info('stopped');
    if (!_done.isCompleted) _done.complete(ExitCode.success);
  }

  void _discard(AppProcess app) {
    final gone = app.discard();
    _discarding.add(gone);
    gone.whenComplete(() => _discarding.remove(gone));
  }

  // -------------------------------------------------------------------------
  // Changes
  // -------------------------------------------------------------------------

  Future<void> _watch() async {
    final extra = [
      for (final folder in _project.config.watch) _project.path(folder),
    ];
    for (final folder in extra) {
      if (!Directory(folder).existsSync()) {
        throw CliException(
          'the watched folder ${_project.display(folder)} does not exist',
          ExitCode.configuration,
          hint: 'correct "watch" in the lahg section of pubspec.yaml',
        );
      }
    }
    final watcher = _watcher = SourceWatcher(
      [_project.directory, ...extra],
      accepts: _accepts,
      files: (folder) => _project.filesIn(folder),
      logger: logger,
    );
    // One batch after the other; starting the application is not waited for.
    watcher.changes.listen((changes) {
      _changing = _changing.then((_) => _onChanges(changes)).catchError(_end);
    });
    await watcher.start();
    logger.debug('watching ${[_project.directory, ...extra].join(', ')}');
  }

  bool _accepts(String path) {
    if (_project.isIgnored(path)) return false;
    final name = p.basename(path);
    if (p.isWithin(_project.public, path)) return !_isTemporary(name);
    if (p.dirname(path) == _project.directory &&
        const {'pubspec.yaml', 'pubspec.lock'}.contains(name)) {
      return true;
    }
    // Tests are not part of the application.
    if (p.isWithin(_project.path('test'), path)) return false;
    return const {
          '.dart', '.lah', '.css', //
          // Not of an application, which is told so until they are gone.
          '.jsx', '.html',
        }.contains(p.extension(path).toLowerCase()) &&
        !_isTemporary(name);
  }

  /// Files editors create next to the one being saved.
  static bool _isTemporary(String name) =>
      name.startsWith('.') ||
      name.startsWith('~') ||
      name.endsWith('~') ||
      RegExp(r'\.(tmp|temp|swp|swx|bak|crdownload)$').hasMatch(name) ||
      name == '4913'; // how vim tests whether it may write

  Future<void> _changing = Future.value();

  Future<void> _onChanges(Changes changes) async {
    if (_stopping) return;
    final names = changes.entries
        .map((e) => '${e.value.name} ${_project.display(e.key)}')
        .toList();
    logger.info(
      names.length > 5
          ? '${names.take(5).join(', ')} and ${names.length - 5} more'
          : names.join(', '),
    );

    final own = p.normalize(_project.directory);
    if (changes.keys.any(
      (path) =>
          p.dirname(path) == own && p.basename(path).startsWith('pubspec.'),
    )) {
      _onPubspec();
      if (_configProblems.isNotEmpty) return;
    }

    // An application that is not running may have failed over anything.
    final restart =
        _restartNeeded ||
        _app == null && _candidate == null ||
        changes.keys.any((path) => p.extension(path) == '.dart');
    _restartNeeded = false;

    for (final MapEntry(key: path, value: kind) in changes.entries) {
      if (p.extension(path) != '.dart') _unseen[path] = kind;
    }
    final watch = Stopwatch()..start();
    _runtimeProblems = const [];
    final startPlugins =
        restart && (_project.config.plugins != null || _plugins != null);
    if (startPlugins) {
      // The new application compiles meanwhile.
      _start().catchError(_end);
      await _startPlugins();
    }
    final before = _moduleProblems;
    final checked = _checkModules();
    _moduleProblems = checked is List<Problem> ? checked : await checked;
    if (_stopping) return;
    for (final problem in _moduleProblems) {
      if (!problem.isError && !before.contains(problem)) problem.log(logger);
    }
    _publish();
    if (problems.isEmpty) _refresh(watch);
    if (restart && !startPlugins) _start().catchError(_end);
  }

  bool _restartNeeded = false;

  void _onPubspec() {
    try {
      final fresh = reload?.call();
      if (fresh == null) return;
      fresh.checkRunnable();
      _project = fresh;
      _modules = ModuleCheck(fresh);
      _configProblems = const [];
      _restartNeeded = true;
    } on CliException catch (error) {
      _configProblems = [
        Problem(
          kind: ProblemKind.configuration,
          message: error.message,
          file: 'pubspec.yaml',
          suggestion: error.hint,
        ),
      ];
      _publish();
    }
  }

  /// Tells browsers to take what changed since they last could.
  void _refresh(Stopwatch watch) {
    if (_unseen.isEmpty) return;
    final changed = Map.of(_unseen);
    _unseen.clear();
    final app = _app;
    if (app == null) return;

    bool isStyle(String path) => p.extension(path).toLowerCase() == '.css';
    // Another set of files can change what any URL shows; and static files
    // are known to pages by URL only.
    final everywhere = changed.entries.any(
      (e) =>
          p.isWithin(_project.public, e.key) || e.value != ChangeKind.modified,
    );
    final pages = everywhere ? null : _modules.modulesUsing(changed.keys);
    if (pages != null && pages.isEmpty) return;
    final shown = pages
        ?.where((page) => _project.isPage(p.join(_project.root, page)))
        .toList();
    final what = shown == null || shown.isEmpty
        ? 'all pages'
        : shown.length == 1
        ? shown.single
        : '${shown.length} pages';
    if (changed.keys.every(isStyle) &&
        !changed.values.contains(ChangeKind.deleted)) {
      app.restyle(pages);
      logger.info(
        'updated the styles of $what (${watch.elapsedMilliseconds} ms)',
      );
    } else {
      app.reload(pages);
      logger.info('reloaded $what (${watch.elapsedMilliseconds} ms)');
    }
  }

  /// Reports the current problems if they are not the ones reported last.
  void _publish() {
    final current = problems;
    final same =
        current.length == _reported.length &&
        current.indexed.every((entry) => entry.$2 == _reported[entry.$1]);
    if (same) return;
    for (final problem in current) {
      if (!_reported.contains(problem)) problem.log(logger);
    }
    if (current.isEmpty) logger.info('all problems are fixed');
    _reported = current;
    _app?.report(current);
    if (current.isNotEmpty) _fallback?.report(current);
  }

  // -------------------------------------------------------------------------
  // The application
  // -------------------------------------------------------------------------

  /// Compiles the application and, when that works, puts it in the place of
  /// the running one.
  Future<void> _start() async {
    final attempt = ++_attempt;
    final before = _candidate;
    _candidate = null;
    if (before != null) {
      logger.debug('dropping the attempt that was under way');
      _discard(before);
    }
    final watch = Stopwatch()..start();
    logger.info(_ready ? 'recompiling' : 'compiling');
    final app = await AppProcess.start(
      _project,
      runtime: p.join(_project.workspace, 'lahg.js'),
      client: p.join(_project.workspace, 'dev_client.js'),
      // Asked for any free port, the first one is kept: browsers are on it.
      port: _project.config.port == 0 ? _port ?? 0 : _project.config.port,
      logger: logger,
    );
    if (attempt != _attempt) return _discard(app);
    _candidate = app;

    final failure = await app.compiled;
    if (attempt != _attempt) return;
    if (failure != null) {
      _candidate = null;
      _appProblems = failure.problems;
      _publish();
      if (_app != null) {
        logger.info('the last working version keeps running');
      }
      await _serveProblems();
      return;
    }
    logger.debug('compiled in ${watch.elapsedMilliseconds} ms');
    await _scripts;
    if (attempt != _attempt) return;
    _candidate = null;
    final step = _replacing.then((_) => _replace(app, watch));
    _replacing = step.then((_) {}, onError: (_) {});
    await step;
  }

  Future<void> _replace(AppProcess app, Stopwatch watch) async {
    if (_stopping) return _discard(app);
    final old = _app;
    _app = null;
    await old?.stop();
    await _fallback?.close();
    _fallback = null;
    if (_stopping) return _discard(app);

    _app = app;
    app.onProblem = (problem) {
      if (!identical(_app, app)) return;
      _runtimeProblems = [problem];
      _publish();
    };
    unawaited(
      app.exited
          .then((code) {
            if (!app.isStopping && identical(_app, app)) return _onExit(code);
          })
          .catchError(_end),
    );
    app.go();
    final (server, failure) = await app.started;
    if (_stopping) return;
    if (failure != null) {
      if (identical(_app, app)) _app = null;
      if (failure.portInUse) {
        throw CliException(
          failure.problems.first.message,
          ExitCode.environment,
          hint:
              'something else uses this port; stop it, or choose another '
              'with --port',
        );
      }
      _appProblems = failure.problems;
      _publish();
      await _serveProblems();
      return;
    }
    _port = server!.port;
    _url = server.url;
    _appProblems = const [];
    _unseen.clear();
    _publish();
    app.report(problems); // it is new and knows of none
    logger.info(
      '${_ready ? 'restarted' : 'serving ${_project.name} at ${server.url}'} '
      '(${watch.elapsedMilliseconds} ms)',
    );
    if (!_ready) {
      _ready = true;
      _checkFolders(server);
      for (final problem in _moduleProblems) {
        if (!problem.isError) problem.log(logger);
      }
      onReady?.call(server.url);
    }
  }

  /// The pages checked here should be the ones the application serves.
  void _checkFolders(AppServer server) {
    void compare(String key, String configured, String? actual) {
      if (actual == null || p.posix.normalize(actual) == configured) return;
      logger.warn(
        'the application serves its $key from "$actual", but the lahg '
        'section of pubspec.yaml says "$configured"; make them agree',
      );
    }

    compare('views', _project.config.views, server.views);
    compare('public', _project.config.public, server.public);
  }

  Future<void> _onExit(int code) async {
    _app = null;
    _appProblems = [
      Problem(
        kind: ProblemKind.runtime,
        message: 'the application ended with exit code $code',
        suggestion: 'it starts again when its code changes',
      ),
    ];
    _publish();
    await _serveProblems();
  }

  /// Takes the place of the application while it cannot run, so that browsers
  /// have something to show and to come back from.
  Future<void> _serveProblems() async {
    if (_stopping || _app != null || _fallback != null) return;
    final port = _port ?? _project.config.port ?? 8080;
    await _scripts;
    if (_stopping || _app != null || _fallback != null) return;
    try {
      final fallback = await FallbackServer.start(
        folder: _project.workspace,
        client: p.join(_project.workspace, 'dev_client.js'),
        host: _project.config.host,
        port: port,
        problems: problems,
      );
      if (_stopping || _app != null) return await fallback.close();
      _fallback = fallback;
      _port = fallback.port;
      _url = fallback.url;
      logger.info('showing the problem at ${fallback.url} until it is fixed');
    } on SocketException catch (error) {
      throw CliException(
        'cannot serve on port $port: ${error.osError?.message ?? error.message}',
        ExitCode.environment,
        hint: 'choose another port with --port',
      );
    }
  }
}
