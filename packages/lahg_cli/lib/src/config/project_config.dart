/// The `lahg:` section of an application's `pubspec.yaml`.
library;

import 'package:lahg_core/lahg_core.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Where an application keeps its files, and how it is run and built.
///
/// ```yaml
/// lahg:
///   entry: bin/server.dart   # program that starts the LahgServer
///   root: .                  # folder of views, components and public files
///   views: views             # pages, relative to root
///   public: public           # static files, relative to root
///   host: 127.0.0.1
///   port: 8080
///   output: build            # where `lahg build` writes
///   strict: false            # treat warnings as errors
///   watch: [../shared]       # further folders `lahg dev` watches
///   plugins: lib/plugins.dart  # Dart file with PluginRegistry createPlugins()
///
///   # What `lahg build` does. All but sourceMaps are on by default.
///   minify: true             # shorten styles and the browser runtime
///   treeShaking: true        # leave out modules no page uses
///   codeSplitting: true      # load code for islands only with islands
///   assetHashing: true       # give files addresses browsers may keep
///   compilationCache: true   # reuse compiled programs between builds
///   sourceMaps: false        # publish maps of the browser runtime
/// ```
///
/// Every key is optional. For `host`, `port`, and `strict`, a command line
/// flag wins over the environment (`LAHG_HOST`, `LAHG_PORT`,
/// `LAHG_COMPILER_STRICT`), which wins over this file, which wins over what
/// the application itself passes to `LahgServer`.
class ProjectConfig {
  const ProjectConfig({
    this.entry = 'bin/server.dart',
    this.root = '.',
    this.views = 'views',
    this.public = 'public',
    this.host,
    this.port,
    this.output = 'build',
    this.strict = false,
    this.watch = const [],
    this.minify = true,
    this.treeShaking = true,
    this.codeSplitting = true,
    this.assetHashing = true,
    this.compilationCache = true,
    this.sourceMaps = false,
    this.plugins,
    this.declared = const {},
  });

  /// Paths are in POSIX form, relative to the project folder — [views] and
  /// [public] to [root].
  final String entry;
  final String root;
  final String views;
  final String public;
  final String output;
  final List<String> watch;

  /// `null` leaves it to the application.
  final String? host;
  final int? port;

  /// Whether warnings fail `lahg build`.
  final bool strict;

  /// Whether `lahg build` minifies stylesheets and the browser runtime.
  final bool minify;

  /// Whether modules and declarations no page uses are left out.
  final bool treeShaking;

  /// Whether the browser runtime may be split into scripts loaded on demand.
  final bool codeSplitting;

  /// Whether static files get addresses that change with their content.
  final bool assetHashing;

  /// Whether compiled programs are kept for the next build.
  final bool compilationCache;

  /// Whether source maps of the browser runtime are part of the build. They
  /// show its Dart source, never the application's.
  final bool sourceMaps;

  /// The Dart file whose `createPlugins()` returns the plugins of the
  /// application, in POSIX form relative to the project; `null` when compiling
  /// and building goes without plugins.
  final String? plugins;

  /// The keys written in the file, as opposed to defaulted.
  final Set<String> declared;

  static const Set<String> keys = {
    'entry',
    'root',
    'views',
    'public',
    'host',
    'port',
    'output',
    'strict',
    'watch',
    'minify',
    'treeShaking',
    'codeSplitting',
    'assetHashing',
    'compilationCache',
    'sourceMaps',
    'plugins',
  };

  /// Reads the section [yaml]; `null` when the pubspec has none.
  ///
  /// Throws a [ConfigurationError] naming the key that is wrong.
  factory ProjectConfig.parse(Object? yaml) {
    if (yaml == null) return const ProjectConfig();
    if (yaml is! YamlMap) {
      throw _invalid('must be a map of settings', yaml);
    }
    for (final key in yaml.keys) {
      if (keys.contains(key)) continue;
      throw _invalid(
        'has an unknown setting "$key" (known: ${keys.join(', ')})',
        yaml,
      );
    }

    String path(String key, String fallback) {
      final value = yaml[key];
      if (value == null) return fallback;
      if (value is! String || value.trim().isEmpty) {
        throw _invalid('$key must be a path', yaml);
      }
      return inside(value) ??
          (throw _invalid('$key must stay inside the project: "$value"', yaml));
    }

    final host = yaml['host'];
    if (host != null && (host is! String || host.trim().isEmpty)) {
      throw _invalid('host must be an address or a host name', yaml);
    }
    final port = yaml['port'];
    if (port != null && (port is! int || port < 0 || port > 65535)) {
      throw _invalid('port must be a number from 0 to 65535', yaml);
    }
    bool flag(String key, {required bool fallback}) {
      final value = yaml[key];
      if (value != null && value is! bool) {
        throw _invalid('$key must be true or false', yaml);
      }
      return value as bool? ?? fallback;
    }

    final watch = yaml['watch'];
    if (watch != null &&
        (watch is! YamlList || watch.any((e) => e is! String))) {
      throw _invalid('watch must be a list of folders', yaml);
    }

    const defaults = ProjectConfig();
    final config = ProjectConfig(
      entry: path('entry', defaults.entry),
      root: path('root', defaults.root),
      views: path('views', defaults.views),
      public: path('public', defaults.public),
      output: path('output', defaults.output),
      host: host as String?,
      port: port as int?,
      strict: flag('strict', fallback: defaults.strict),
      minify: flag('minify', fallback: defaults.minify),
      treeShaking: flag('treeShaking', fallback: defaults.treeShaking),
      codeSplitting: flag('codeSplitting', fallback: defaults.codeSplitting),
      assetHashing: flag('assetHashing', fallback: defaults.assetHashing),
      compilationCache: flag(
        'compilationCache',
        fallback: defaults.compilationCache,
      ),
      sourceMaps: flag('sourceMaps', fallback: defaults.sourceMaps),
      plugins: yaml['plugins'] == null ? null : path('plugins', ''),
      watch: [
        for (final folder in watch ?? const []) p.posix.normalize(folder),
      ],
      declared: {...yaml.keys.cast<String>()},
    );
    if (!config.entry.endsWith('.dart')) {
      throw _invalid('entry must be a Dart file', yaml);
    }
    if (!(config.plugins?.endsWith('.dart') ?? true)) {
      throw _invalid('plugins must be a Dart file', yaml);
    }
    checkOutput(config, config.output);
    return config;
  }

  /// Refuses an [output] folder that would swallow the project's own files:
  /// `lahg build` replaces it as a whole.
  static void checkOutput(ProjectConfig config, String output) {
    final root = config.root;
    for (final own in {
      '.',
      if (root != '.') root,
      p.posix.join(root, config.views),
      p.posix.join(root, config.public),
      p.posix.dirname(config.entry),
      if (config.plugins case final plugins?) p.posix.dirname(plugins),
      'lib',
      'test',
    }) {
      final path = p.posix.normalize(own);
      if (output == path || p.posix.isWithin(output, path)) {
        throw ConfigurationError(
          'the output folder "$output" holds files of the project ($path); '
          'choose one of its own, like "build"',
          code: 'LAHG_CLI_CONFIG',
        );
      }
      if (path != '.' && path != root && p.posix.isWithin(path, output)) {
        throw ConfigurationError(
          'the output folder "$output" is inside "$path"; choose one of its '
          'own, like "build"',
          code: 'LAHG_CLI_CONFIG',
        );
      }
    }
  }

  /// [path] in the form paths are kept in, or `null` when it leaves the
  /// project.
  static String? inside(String path) {
    final normal = p.posix.normalize(path.replaceAll(r'\', '/'));
    final leaves =
        p.posix.isAbsolute(normal) ||
        RegExp('^[a-zA-Z]:').hasMatch(normal) ||
        normal == '..' ||
        normal.startsWith('../');
    return leaves ? null : normal;
  }

  static ConfigurationError _invalid(String what, Object? yaml) {
    final line = yaml is YamlNode ? ' (line ${yaml.span.start.line + 1})' : '';
    return ConfigurationError(
      'pubspec.yaml: lahg$line $what',
      code: 'LAHG_CLI_CONFIG',
    );
  }

  ProjectConfig copyWith({
    String? host,
    int? port,
    String? output,
    bool? strict,
    bool? minify,
    bool? sourceMaps,
    bool? compilationCache,
  }) => ProjectConfig(
    entry: entry,
    root: root,
    views: views,
    public: public,
    host: host ?? this.host,
    port: port ?? this.port,
    output: output ?? this.output,
    strict: strict ?? this.strict,
    minify: minify ?? this.minify,
    treeShaking: treeShaking,
    codeSplitting: codeSplitting,
    assetHashing: assetHashing,
    compilationCache: compilationCache ?? this.compilationCache,
    sourceMaps: sourceMaps ?? this.sourceMaps,
    plugins: plugins,
    watch: watch,
    declared: declared,
  );

  /// This configuration with what [environment] sets, read by the same rules
  /// as the framework's own configuration.
  ///
  /// Throws a [ConfigurationError] for a value that is not usable.
  ProjectConfig withEnvironment(Map<String, String> environment) {
    bool has(String key) => environment[key]?.isNotEmpty ?? false;
    final server = ServerConfig.fromEnv(environment)..validate();
    return copyWith(
      host: has('LAHG_HOST') ? server.host : null,
      port: has('LAHG_PORT') ? server.port : null,
      strict: has('LAHG_COMPILER_STRICT')
          ? CompilerConfig.fromEnv(environment).warningsAsErrors
          : null,
    );
  }
}
