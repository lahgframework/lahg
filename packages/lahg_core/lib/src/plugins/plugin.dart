/// What a plugin is, whatever it extends.
library;

import 'dart:async';

import 'plugin_config.dart';

/// Version of the plugin contract this framework implements.
///
/// It changes only when plugins written for the previous one would no longer
/// work.
const int pluginApiVersion = 1;

/// Who a plugin is.
///
/// ```dart
/// const PluginInfo(
///   id: 'acme.audit',
///   version: '2.1.0',
///   description: 'Writes an audit trail of all changes.',
///   requires: {'lahg.database': '0.1.0'},
/// )
/// ```
final class PluginInfo {
  const PluginInfo({
    required this.id,
    required this.version,
    required this.description,
    this.requires = const {},
    this.apiVersion = pluginApiVersion,
  });

  /// Unique among the plugins of an application: lower-case words joined by
  /// `.`, `-` or `_`, best starting with a name of yours (`acme.audit`).
  final String id;

  /// `major.minor.patch`.
  final String version;

  /// One sentence on what it does.
  final String description;

  /// Plugins that have to be there, by id, with the lowest version that will
  /// do. A later version with the same major number (before 1.0.0: the same
  /// minor number) is accepted as well.
  final Map<String, String> requires;

  /// The [pluginApiVersion] it was written for.
  final int apiVersion;

  @override
  String toString() => '$id $version';
}

/// A part of the framework that plugins can extend.
enum ExtensionPoint {
  /// Reading, checking and writing `.lah` modules.
  compiler,

  /// Answering requests.
  server,

  /// `lahg build`.
  build,
}

/// The stages of a plugin.
enum PluginState {
  /// Known, and its configuration is valid.
  registered,

  /// [LahgPlugin.initialize] is running.
  initializing,

  /// At work.
  active,

  /// Being released.
  disposing,

  /// Released. It can be initialized again.
  disposed,

  /// Failed to initialize; what it had acquired was released.
  failed,
}

/// Base class of all plugins.
///
/// Which parts of the framework a plugin extends is said by what it mixes in:
/// `CompilerPlugin`, `ServerPlugin`, `BuildPlugin`, or several of them.
///
/// ```dart
/// class Greeting extends LahgPlugin with ServerPlugin {
///   @override
///   PluginInfo get info => const PluginInfo(
///     id: 'acme.greeting', version: '1.0.0', description: 'Says hello.');
///
///   @override
///   PluginConfigSchema get configSchema => const PluginConfigSchema({
///     'text': PluginSetting.string(defaultValue: 'Hello'),
///   });
///
///   @override
///   void install(ServerExtensions server) => server.route(
///     '/hello',
///     handler: (request, params) => TextResult(config.string('text')));
/// }
/// ```
abstract class LahgPlugin {
  PluginInfo get info;

  /// The settings it understands.
  PluginConfigSchema get configSchema => const PluginConfigSchema({});

  /// The parts of the framework it extends.
  Set<ExtensionPoint> get extensionPoints => const {};

  /// Acquires what the plugin needs. Runs once before it is used, after the
  /// plugins it [PluginInfo.requires].
  FutureOr<void> initialize(PluginContext context) {}

  /// Releases what [initialize] acquired. Also runs when that failed half
  /// way, so it must not assume that everything is there.
  FutureOr<void> dispose() {}

  PluginContext? _context;

  /// What it was registered with; readable from [initialize] to [dispose].
  PluginConfig get config => (_context ?? _notActive()).config;

  Never _notActive() =>
      throw StateError('plugin "${info.id}" is not initialized');
}

/// Hands [plugin] its context. For the registry only.
void attachPlugin(LahgPlugin plugin, PluginContext? context) =>
    plugin._context = context;

/// What a plugin gets to work with.
abstract interface class PluginContext {
  /// Its validated settings.
  PluginConfig get config;

  /// Whether the application runs in production.
  bool get isProduction;

  /// Runs [release] when the plugin is disposed, before
  /// [LahgPlugin.dispose] and the last one first — also when initializing
  /// fails later on.
  void onDispose(FutureOr<void> Function() release);

  /// The active plugin of type [T], which must be one this plugin
  /// [PluginInfo.requires].
  T plugin<T extends LahgPlugin>();

  /// Tells whoever runs the application.
  void log(String message);
}
