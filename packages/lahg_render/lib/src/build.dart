/// Locating, staleness checking and compiling the lahg client runtime.
///
/// The runtime itself lives in `bin/runtime.dart` and is written in Dart; the
/// only JavaScript involved is what `dart compile js` produces. That output
/// is a **build artifact** (`build/lahg.js`, git-ignored): sources are the
/// truth, and this class is what keeps the two in step.
library;

import 'dart:io';

/// Thrown when the lahg client package cannot be found or compiled.
class LahgClientException implements Exception {
  LahgClientException(this.message);

  final String message;

  @override
  String toString() => 'LahgClientException: $message';
}

/// Outcome of a build attempt.
class BuildResult {
  const BuildResult({
    required this.built,
    required this.bytes,
    required this.gzipBytes,
    required this.elapsed,
  });

  /// Whether the artifact was (re)compiled. `false` means it was already
  /// fresh — the common case on a server restart.
  final bool built;

  /// Size of `build/lahg.js` in bytes.
  final int bytes;

  /// Size of the same file gzipped, as the network would deliver it.
  final int gzipBytes;

  /// How long compilation took (zero when nothing was rebuilt).
  final Duration elapsed;

  /// The artifact was already up to date.
  BuildResult.fresh(ClientRuntime runtime)
    : built = false,
      bytes = runtime.sizeBytes,
      gzipBytes = runtime.gzipBytes,
      elapsed = Duration.zero;

  @override
  String toString() =>
      'BuildResult(built: $built, bytes: $bytes, gzip: $gzipBytes)';
}

/// The compiled lahg client runtime on disk.
///
/// ```dart
/// final runtime = ClientRuntime();
/// if (runtime.isStale) await runtime.build();   // once, at server start
/// ```
///
/// Package root discovery walks up from the current directory looking for
/// this package — either directly (running inside `packages/lahg_render`) or
/// through a monorepo `packages/lahg_render` layout (running from the repo
/// root), so an application can simply write `ClientRuntime()`.
class ClientRuntime {
  ClientRuntime({
    Directory? packageRoot,
    File? output,
    this.packages,
    this.dart,
  }) : packageRoot = packageRoot ?? findPackageRoot(),
       _output = output {
    if (!File('${this.packageRoot.path}/bin/runtime.dart').existsSync()) {
      throw LahgClientException(
        'not a lahg_render package: ${this.packageRoot.path}',
      );
    }
  }

  /// Directory holding `bin/runtime.dart` and `pubspec.yaml`.
  final Directory packageRoot;

  final File? _output;

  /// The `package_config.json` to compile with, or `null` for the one that
  /// governs [packageRoot]. An application passes its own when this package
  /// is one of its dependencies and was never resolved by itself.
  final File? packages;

  /// The `dart` program to compile with, or `null` for the one running this
  /// program.
  final String? dart;

  /// File name of the compiled artifact.
  static const String scriptName = 'lahg.js';

  /// Where the compiled runtime lives, relative to the package root.
  static const String buildPath = 'build/$scriptName';

  /// Compiled artifact — the file `lahg_server` serves as `/_lahg/runtime.js`.
  ///
  /// The `output` given to the constructor, else [buildPath] in this package.
  File get artifact =>
      _output ??
      File(
        '${packageRoot.path}${Platform.pathSeparator}'
        '${buildPath.replaceAll('/', Platform.pathSeparator)}',
      );

  /// Whether the artifact exists.
  bool get isBuilt => artifact.existsSync();

  /// Size of the artifact in bytes, `0` when it does not exist.
  int get sizeBytes => isBuilt ? artifact.lengthSync() : 0;

  /// Size of the artifact gzipped — what a browser actually downloads.
  int get gzipBytes =>
      isBuilt ? gzip.encode(artifact.readAsBytesSync()).length : 0;

  /// Whether the artifact is missing or older than any of its sources.
  ///
  /// Mtime-based, exactly like the module cache in `lahg_compiler`: edit a
  /// source and the next check notices, with no timestamps to maintain.
  bool get isStale {
    if (!isBuilt) return true;
    final built = artifact.lastModifiedSync();
    for (final source in _sources) {
      if (source.lastModifiedSync().isAfter(built)) return true;
    }
    return false;
  }

  /// Compiles the runtime unless it is already fresh, and reports what
  /// happened.
  ///
  /// Safe to call on every server start: a fresh artifact costs one mtime
  /// comparison per source file.
  Future<BuildResult> ensureBuilt() => build();

  /// Compiles `bin/runtime.dart` to `build/lahg.js`.
  ///
  /// Skips the work when [isStale] is false, unless [force] is set. Throws
  /// [LahgClientException] when the Dart SDK cannot compile the source.
  Future<BuildResult> build({bool force = false}) async {
    if (!force && !isStale) return BuildResult.fresh(this);

    final output = artifact;
    final watch = Stopwatch()..start();
    await compileForBrowser(
      File('${packageRoot.path}/bin/runtime.dart'),
      output: output,
      packages: packages,
      workingDirectory: packageRoot,
      optimization: 4,
      dart: dart,
    );
    watch.stop();

    return BuildResult(
      built: true,
      bytes: output.lengthSync(),
      gzipBytes: gzip.encode(output.readAsBytesSync()).length,
      elapsed: watch.elapsed,
    );
  }

  /// Compiles the Dart program [entry] to JavaScript in [output] with [dart],
  /// by default the SDK running this program.
  ///
  /// Throws a [LahgClientException] when it does not compile, and when it
  /// reaches a server-only package (see [serverSources]).
  static Future<void> compileForBrowser(
    File entry, {
    required File output,
    File? packages,
    Directory? workingDirectory,
    int optimization = 1,
    String? dart,
  }) async {
    final program = File(dart ?? Platform.resolvedExecutable);
    if (dart == null && !program.uri.pathSegments.last.startsWith('dart')) {
      throw LahgClientException(
        'only the Dart SDK can compile the client runtime, and this program '
        'is itself compiled: build with "lahg build", which ships it',
      );
    }
    output.parent.createSync(recursive: true);
    // Absolute paths: the compiler runs in another directory.
    final process = await Process.run(program.path, <String>[
      'compile',
      'js',
      '-O$optimization',
      if (packages != null) '--packages=${packages.absolute.path}',
      '-o',
      output.absolute.path,
      entry.absolute.path,
    ], workingDirectory: workingDirectory?.path);
    if (process.exitCode != 0 || !output.existsSync()) {
      throw LahgClientException(
        'dart compile js failed (exit ${process.exitCode})\n'
        '${process.stdout}${process.stderr}',
      );
    }
    final leaked = serverSources(
      File('${output.path}.deps').readAsStringSync(),
    );
    if (leaked.isNotEmpty) {
      output.deleteSync();
      throw LahgClientException(
        'the client runtime must not contain server code, but it imports\n'
        '${leaked.join('\n')}',
      );
    }
  }

  /// The entries of [deps] — the list `dart compile js` writes of every file
  /// it compiled — that belong to a server-only package.
  ///
  /// The boundary between server and browser rests on this: application code
  /// is never compiled for the browser, and the one script that is may not
  /// reach these packages.
  static List<String> serverSources(String deps) => [
    for (final line in deps.split('\n'))
      if (_serverOnly.hasMatch(line)) line.trim(),
  ];

  static final RegExp _serverOnly = RegExp(
    r'[/\\](lahg_(server|database\w*|compiler)|sqlite3|postgres)'
    r'(-[^/\\]+)?[/\\]lib[/\\]',
  );

  // -------------------------------------------------------------------------
  // Sources
  // -------------------------------------------------------------------------

  /// Every file whose change should invalidate the artifact: the runtime's
  /// own sources plus the dependency declarations that select them.
  Iterable<File> get _sources sync* {
    for (final directory in <String>['bin', 'lib']) {
      final dir = Directory(
        '${packageRoot.path}${Platform.pathSeparator}$directory',
      );
      if (!dir.existsSync()) continue;
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('.dart')) yield entity;
      }
    }
    for (final name in <String>['pubspec.yaml', 'pubspec.lock']) {
      final file = File('${packageRoot.path}${Platform.pathSeparator}$name');
      if (file.existsSync()) yield file;
    }
  }

  // -------------------------------------------------------------------------
  // Package discovery
  // -------------------------------------------------------------------------

  /// Finds this package by walking up from the current directory: either the
  /// directory itself is `lahg_render`, or it contains
  /// `packages/lahg_render` (the repository layout).
  static Directory findPackageRoot() {
    var dir = Directory.current.absolute;
    while (true) {
      if (_isThisPackage(
        File('${dir.path}${Platform.pathSeparator}pubspec.yaml'),
      )) {
        return dir;
      }
      final nested = Directory(
        '${dir.path}${Platform.pathSeparator}packages'
        '${Platform.pathSeparator}lahg_render',
      );
      final nestedPubspec = File(
        '${nested.path}${Platform.pathSeparator}pubspec.yaml',
      );
      if (_isThisPackage(nestedPubspec)) return nested;

      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    throw LahgClientException(
      'cannot find the lahg_render package from ${Directory.current.path}',
    );
  }

  static bool _isThisPackage(File pubspec) =>
      pubspec.existsSync() &&
      pubspec.readAsStringSync().contains('name: lahg_render');
}
