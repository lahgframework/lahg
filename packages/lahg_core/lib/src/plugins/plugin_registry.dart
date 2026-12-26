/// The plugins of an application, and their lives.
library;

import 'dart:async';

import '../errors.dart';
import 'plugin.dart';
import 'plugin_config.dart';

/// A plugin could not be registered, initialized, used or disposed.
///
/// The message names the plugin. What a plugin itself failed with is the
/// [cause].
class PluginException extends FrameworkException {
  const PluginException(
    super.message, {
    required super.code,
    this.pluginId,
    super.cause,
    super.stackTrace,
  });

  /// `null` when it is about several plugins.
  final String? pluginId;

  /// An id or version that is not well-formed, or another plugin contract.
  static const String invalid = 'LAHG_PLUGIN1001';

  /// Two plugins with one id.
  static const String duplicate = 'LAHG_PLUGIN1002';

  /// Settings that do not fit the plugin's schema.
  static const String configuration = 'LAHG_PLUGIN1003';

  /// A required plugin is missing, or its version does not fit.
  static const String dependency = 'LAHG_PLUGIN1004';

  /// Plugins that require each other.
  static const String cycle = 'LAHG_PLUGIN1005';

  /// `initialize` failed.
  static const String initialization = 'LAHG_PLUGIN1006';

  /// `dispose` failed.
  static const String disposal = 'LAHG_PLUGIN1007';

  /// Something that is not possible at this stage.
  static const String lifecycle = 'LAHG_PLUGIN1008';

  /// A hook failed, or returned something that cannot be used.
  static const String hook = 'LAHG_PLUGIN1009';
}

/// The plugins of one application.
///
/// ```dart
/// final plugins = PluginRegistry(environment: Platform.environment)
///   ..register(SecurityHeaders())
///   ..register(Audit(), config: {'file': 'audit.log'});
///
/// final lahg = Lahg(root: 'app', plugins: plugins);
/// ```
///
/// The server, or `lahg build`, initializes and disposes them; elsewhere call
/// [initialize] and [dispose]. Plugins start one after the other: in the order
/// they were registered, except that whatever a plugin requires comes before
/// it. They are disposed the other way round.
class PluginRegistry {
  PluginRegistry({
    Map<String, String> environment = const {},
    bool? isProduction,
    this.log,
  }) : _environment = Map.unmodifiable(environment),
       isProduction =
           isProduction ??
           const {'production', 'prod'}.contains(environment['LAHG_ENV']),
       _forBuild = Zone.current[#lahgPluginsForBuild] == true;

  /// The registry [create] makes, for building the application rather than
  /// running it.
  ///
  /// It starts only the plugins that extend the compiler or the build, and
  /// what those require. The others are not needed, and may not even be
  /// possible: a build machine has no database, and no secrets. So settings
  /// that are not valid are reported when their plugin would start.
  static PluginRegistry forBuild(PluginRegistry Function() create) =>
      runZoned(create, zoneValues: const {#lahgPluginsForBuild: true});

  final bool _forBuild;

  final Map<String, String> _environment;

  /// Whether the application runs in production; by default, whether the
  /// environment says `LAHG_ENV=production`.
  final bool isProduction;

  /// Receives what plugins report. A `Lahg` sets it to its own log when it
  /// is `null`.
  void Function(String message)? log;

  final Map<String, _Entry> _entries = {};
  List<_Entry> _started = const [];
  bool _isActive = false;
  Future<void>? _initializing;
  Future<void>? _disposing;

  /// Adds [plugin] with the settings [config].
  ///
  /// Throws a [PluginException] when its id is taken, its settings are not
  /// valid, it was made for another version of the framework, or the plugins
  /// of this registry were started already.
  void register(LahgPlugin plugin, {Map<String, Object?> config = const {}}) {
    final info = plugin.info;
    Never refuse(String what, String code) => throw PluginException(
      'plugin "${info.id}" $what',
      code: code,
      pluginId: info.id,
    );

    if (!_id.hasMatch(info.id)) {
      refuse(
        'needs an id of lower-case words joined by ".", "-" or "_"',
        PluginException.invalid,
      );
    }
    if (_versionOf(info.version) == null) {
      refuse(
        'has the version "${info.version}", which is not major.minor.patch',
        PluginException.invalid,
      );
    }
    for (final MapEntry(:key, :value) in info.requires.entries) {
      if (_versionOf(value) == null) {
        refuse(
          'requires "$key" in the version "$value", which is not '
          'major.minor.patch',
          PluginException.invalid,
        );
      }
    }
    if (info.apiVersion != pluginApiVersion) {
      refuse(
        'was written for version ${info.apiVersion} of the plugin contract; '
        'this framework has version $pluginApiVersion',
        PluginException.invalid,
      );
    }
    if (_initializing != null) {
      refuse(
        'comes too late: register plugins before the application starts',
        PluginException.lifecycle,
      );
    }
    if (_entries[info.id] case final known?) {
      refuse(
        '(${info.version}) is registered already, in version '
        '${known.plugin.info.version}',
        PluginException.duplicate,
      );
    }
    final problems = <String>[];
    final settings = plugin.configSchema.resolve(
      config,
      environment: _environment,
      problems: problems,
    );
    final invalid = problems.isEmpty
        ? null
        : PluginException(
            'plugin "${info.id}" is not configured correctly: '
            '${problems.join('; ')}',
            code: PluginException.configuration,
            pluginId: info.id,
          );
    if (invalid != null && !_forBuild) throw invalid;
    _entries[info.id] = _Entry(plugin, settings, invalid);
  }

  static final _id = RegExp(r'^[a-z][a-z0-9]*([._-][a-z0-9]+)*$');

  /// The plugins in the order they were registered.
  Iterable<LahgPlugin> get plugins =>
      _entries.values.map((entry) => entry.plugin);

  /// The stage of the plugin [id]; `null` when there is no such plugin.
  PluginState? stateOf(String id) => _entries[id]?.state;

  /// Whether some plugin mixes in [T].
  bool has<T>() => _entries.values.any((entry) => entry.plugin is T);

  /// The active plugins that mix in [T], in the order they were started.
  ///
  /// Throws a [PluginException] when there are some that were not started
  /// yet: what they would have done must not be skipped silently.
  Iterable<T> active<T>() {
    if (!has<T>()) return const [];
    if (!_isActive) {
      final waiting = _entries.values.firstWhere(
        (entry) => entry.state != PluginState.active,
      );
      final id = waiting.plugin.info.id;
      throw PluginException(
        'plugin "$id" is ${waiting.state.name}, not active: await '
        'initialize() first — a LahgServer does so when it starts',
        code: PluginException.lifecycle,
        pluginId: id,
      );
    }
    return _started.map((entry) => entry.plugin).whereType<T>();
  }

  /// Starts all plugins, once.
  ///
  /// Throws a [PluginException] when a required one is missing or does not
  /// fit, or when one fails. In that case those already started, and what the
  /// failed one had acquired, are released again.
  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    try {
      final order = _ordered();
      _started = [];
      for (final entry in order) {
        await _start(entry);
        _started.add(entry);
      }
      _isActive = true;
    } catch (_) {
      // Those left as failed keep that state, for whoever asks why.
      await _release();
      _initializing = null;
      rethrow;
    }
  }

  Future<void> _start(_Entry entry) async {
    final plugin = entry.plugin;
    if (entry.invalid case final invalid?) throw invalid;
    entry.state = PluginState.initializing;
    final context = _Context(this, entry);
    entry.context = context;
    attachPlugin(plugin, context);
    try {
      await plugin.initialize(context);
      entry.state = PluginState.active;
    } catch (error, stackTrace) {
      final failures = await _stop(entry);
      entry.state = PluginState.failed;
      for (final (failure, _) in failures) {
        log?.call(
          'releasing plugin "${plugin.info.id}" failed as well: $failure',
        );
      }
      throw PluginException(
        'plugin "${plugin.info.id}" failed to initialize: ${_text(error)}',
        code: PluginException.initialization,
        pluginId: plugin.info.id,
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Releases all plugins, last one first. Safe to call more than once.
  ///
  /// One that fails does not keep the others from being released; afterwards
  /// a [PluginException] tells about all failures.
  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    try {
      // One that is still starting must not be left behind.
      await _initializing;
    } on Object {
      // Released and reported by initialize().
    }
    try {
      final failures = await _release();
      if (failures.isEmpty) return;
      final (id, error, stackTrace) = failures.first;
      throw PluginException(
        failures
            .map((f) => 'plugin "${f.$1}" failed to dispose: ${_text(f.$2)}')
            .join('; '),
        code: PluginException.disposal,
        pluginId: failures.length == 1 ? id : null,
        cause: error,
        stackTrace: stackTrace,
      );
    } finally {
      _initializing = null;
      _disposing = null;
    }
  }

  Future<List<(String, Object, StackTrace)>> _release() async {
    _isActive = false;
    final failures = <(String, Object, StackTrace)>[];
    for (final entry in _started.reversed) {
      entry.state = PluginState.disposing;
      for (final (error, stackTrace) in await _stop(entry)) {
        failures.add((entry.plugin.info.id, error, stackTrace));
      }
      entry.state = PluginState.disposed;
    }
    _started = const [];
    return failures;
  }

  /// Runs everything that releases [entry]; returns what failed.
  Future<List<(Object, StackTrace)>> _stop(_Entry entry) async {
    final failures = <(Object, StackTrace)>[];
    for (final release in [
      ...?entry.context?.releases.reversed,
      entry.plugin.dispose,
    ]) {
      try {
        await release();
      } catch (error, stackTrace) {
        failures.add((error, stackTrace));
      }
    }
    entry.context = null;
    attachPlugin(entry.plugin, null);
    return failures;
  }

  /// All plugins, each after those it requires.
  List<_Entry> _ordered() {
    final order = <_Entry>[];
    final open = <String>[];

    void visit(_Entry entry) {
      final info = entry.plugin.info;
      if (order.contains(entry)) return;
      if (open.contains(info.id)) {
        final cycle = [...open.skip(open.indexOf(info.id)), info.id];
        throw PluginException(
          'plugins require each other: ${cycle.join(' → ')}',
          code: PluginException.cycle,
        );
      }
      open.add(info.id);
      for (final MapEntry(key: id, value: wanted) in info.requires.entries) {
        final required = _entries[id];
        final found = required?.plugin.info.version;
        if (required == null || !_fits(found!, wanted)) {
          throw PluginException(
            'plugin "${info.id}" requires "$id" $wanted, which is '
            '${found == null ? 'not registered' : 'registered as $found'}',
            code: PluginException.dependency,
            pluginId: info.id,
          );
        }
        visit(required);
      }
      open.removeLast();
      order.add(entry);
    }

    for (final entry in _entries.values) {
      final points = entry.plugin.extensionPoints;
      if (_forBuild &&
          !points.contains(ExtensionPoint.compiler) &&
          !points.contains(ExtensionPoint.build)) {
        continue;
      }
      visit(entry);
    }
    return order;
  }

  static List<int>? _versionOf(String version) {
    final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:[-+][0-9A-Za-z.+-]+)?$')
        .firstMatch(version);
    return match == null
        ? null
        : [for (var i = 1; i <= 3; i++) int.parse(match[i]!)];
  }

  /// Whether [version] can stand in for [wanted].
  static bool _fits(String version, String wanted) {
    final [major, minor, patch] = _versionOf(version)!;
    final [wantedMajor, wantedMinor, wantedPatch] = _versionOf(wanted)!;
    if (major != wantedMajor) return false;
    if (minor != wantedMinor) return major > 0 && minor > wantedMinor;
    return patch >= wantedPatch;
  }

  static String _text(Object error) =>
      error is FrameworkException ? error.message : '$error';
}

class _Entry {
  _Entry(this.plugin, this.config, this.invalid);

  final LahgPlugin plugin;
  final PluginConfig config;

  /// What is wrong with [config].
  final PluginException? invalid;
  PluginState state = PluginState.registered;
  _Context? context;
}

class _Context implements PluginContext {
  _Context(this._registry, this._entry);

  final PluginRegistry _registry;
  final _Entry _entry;
  final List<FutureOr<void> Function()> releases = [];

  @override
  PluginConfig get config => _entry.config;

  @override
  bool get isProduction => _registry.isProduction;

  @override
  void onDispose(FutureOr<void> Function() release) => releases.add(release);

  @override
  T plugin<T extends LahgPlugin>() {
    final info = _entry.plugin.info;
    for (final id in info.requires.keys) {
      if (_registry._entries[id]?.plugin case final T found) return found;
    }
    throw PluginException(
      'plugin "${info.id}" asked for $T, which is not among the plugins it '
      'requires',
      code: PluginException.dependency,
      pluginId: info.id,
    );
  }

  @override
  void log(String message) =>
      _registry.log?.call('[${_entry.plugin.info.id}] $message');
}
