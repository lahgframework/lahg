/// Locating, staleness checking and compiling the lahg client runtime.
///
/// The runtime itself lives in `bin/runtime.dart` and is written in Dart; the
/// only JavaScript involved is what `dart compile js` produces. That output
/// is a **build artifact** (`build/lahg.js`, git-ignored): sources are the
/// truth, and this class is what keeps the two in step.
library;

import 'dart:convert';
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

/// One script of a production build of the runtime.
class RuntimeScript {
  const RuntimeScript(this.file, {required this.url, this.sourceMap});

  final File file;

  /// File name browsers ask for, next to the server's `/_lahg/runtime.js`.
  final String url;

  /// Its source map, asked for as [url] with `.map` appended.
  final File? sourceMap;
}

/// What [ClientRuntime.buildForProduction] wrote.
class ProductionRuntime {
  const ProductionRuntime({required this.main, this.islands});

  /// The script pages load.
  final RuntimeScript main;

  /// The script [main] fetches for pages with islands; `null` when [main]
  /// contains everything.
  final RuntimeScript? islands;

  List<RuntimeScript> get scripts => [main, ?islands];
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

  /// Whether the artifact is missing or not made of the current sources.
  ///
  /// A source that is newer makes it stale, and so does one with another
  /// content or in another folder: what was unpacked from an SDK has the same
  /// old date in every version.
  bool get isStale {
    try {
      return _isStale;
    } on FileSystemException {
      return true; // another process is replacing what was read
    }
  }

  bool get _isStale {
    if (!isBuilt) return true;
    final built = artifact.lastModifiedSync();
    for (final source in _sources) {
      if (source.lastModifiedSync().isAfter(built)) return true;
    }
    final compiled = File('${artifact.path}.deps');
    if (!compiled.existsSync()) return true;
    final lines = compiled.readAsLinesSync();
    for (final file in _listed(lines)) {
      final stat = file.statSync();
      if (stat.type == FileSystemEntityType.notFound ||
          stat.modified.isAfter(built)) {
        return true;
      }
    }
    final record = lines.where((line) => line.startsWith(_recordMark));
    if (record.isEmpty) return true; // by a version that wrote none
    final [_, _, fingerprint, ...names] = record.last.split(' ');
    return fingerprint != _fingerprint(artifact, lines, names);
  }

  /// Begins the line of `.deps` that says what the artifact was made of: a
  /// fingerprint, and the names of the packages with code in it.
  static const String _recordMark = '# lahg ';

  /// That line for [compiled], which the compiler made of the files in [deps].
  String _recordOf(File compiled, List<String> deps) {
    final files = [
      for (final file in _listed(deps)) '${file.absolute.uri}'.toLowerCase(),
    ];
    final names = [
      for (final MapEntry(key: name, value: root) in _packageRoots().entries)
        if (files.any((file) => file.startsWith(root.toLowerCase()))) name,
    ]..sort();
    return [
      _recordMark.trim(),
      _fingerprint(compiled, deps, names),
      ...names,
    ].join(' ');
  }

  /// Fingerprint of [compiled], the sources of this package, the files in
  /// [deps] and the folders the packages [names] are in.
  String _fingerprint(File compiled, List<String> deps, List<String> names) {
    // FNV-1a: this tells versions apart and protects nothing.
    var hash = 0xcbf29ce484222325;
    void add(List<int> bytes) {
      for (final byte in bytes) {
        hash = (hash ^ byte) * 0x100000001b3;
      }
      hash = (hash ^ 0x100) * 0x100000001b3; // where it ends
    }

    add(compiled.readAsBytesSync());
    for (final file in _sources.followedBy(_listed(deps))) {
      add(file.readAsBytesSync());
    }
    final roots = _packageRoots();
    for (final name in names) {
      add(utf8.encode('$name ${roots[name]}'));
    }
    return hash.toRadixString(16);
  }

  /// The Dart files among the lines of a `.deps` file.
  static Iterable<File> _listed(List<String> deps) sync* {
    for (final line in deps) {
      final uri = Uri.tryParse(line);
      if (uri != null && uri.isScheme('file') && line.endsWith('.dart')) {
        yield File.fromUri(uri);
      }
    }
  }

  /// Folders of the packages in [packages], by name.
  Map<String, String> _packageRoots() {
    final file = packages?.absolute;
    if (file == null || !file.existsSync()) return const {};
    final config = jsonDecode(file.readAsStringSync()) as Map;
    return {
      for (final package in (config['packages'] as List).cast<Map>())
        '${package['name']}': () {
          final root = '${file.uri.resolve('${package['rootUri']}')}';
          return root.endsWith('/') ? root : '$root/';
        }(),
    };
  }

  /// Compiles the runtime unless it is already fresh, and reports what
  /// happened.
  ///
  /// Safe to call on every server start: a fresh artifact costs reading its
  /// sources once, which takes about a tenth of a second.
  Future<BuildResult> ensureBuilt() => build();

  /// Compiles `bin/runtime.dart` to `build/lahg.js`.
  ///
  /// Skips the work when [isStale] is false, unless [force] is set. Throws
  /// [LahgClientException] when the Dart SDK cannot compile the source.
  Future<BuildResult> build({bool force = false}) async {
    if (!force && !isStale) return BuildResult.fresh(this);

    final output = artifact;
    final watch = Stopwatch()..start();
    await _compileForBrowser(
      File('${packageRoot.path}/bin/runtime.dart'),
      output: output,
      packages: packages,
      workingDirectory: packageRoot,
      optimization: 4,
      dart: dart,
      recordOf: _recordOf,
    );
    watch.stop();

    return BuildResult(
      built: true,
      bytes: output.lengthSync(),
      gzipBytes: gzip.encode(output.readAsBytesSync()).length,
      elapsed: watch.elapsed,
    );
  }

  /// Compiles the runtime into [directory] the way it is deployed.
  ///
  /// With [split], the code for islands is a script of its own that pages
  /// without islands never fetch. [minify] shortens names and removes white
  /// space; [sourceMaps] keeps maps next to the scripts, naming sources by
  /// package instead of by the folders of this machine.
  ///
  /// [digest] makes a file's content part of its URL.
  Future<ProductionRuntime> buildForProduction(
    Directory directory, {
    bool split = true,
    bool minify = true,
    bool sourceMaps = false,
    String Function(List<int> bytes)? digest,
  }) async {
    final compiled = File('${directory.path}/$scriptName');
    await compileForBrowser(
      File(
        '${packageRoot.path}/bin/'
        '${split ? 'runtime_split.dart' : 'runtime.dart'}',
      ),
      output: compiled,
      packages: packages,
      workingDirectory: packageRoot,
      optimization: 4,
      dart: dart,
      options: [
        if (!minify) '--no-minify',
        if (!sourceMaps) '--no-source-maps',
      ],
    );
    File('${compiled.path}.deps').deleteSync();

    RuntimeScript finish(File file, String text, String name, String save) {
      final map = File('${file.path}.map');
      final hash = digest?.call(utf8.encode(text));
      final url = hash == null ? '$name.js' : '$name.$hash.js';
      final target = File('${directory.path}/$save');
      if (target.path != file.path) file.deleteSync();
      target.writeAsStringSync(
        sourceMaps ? '$text//# sourceMappingURL=$url.map\n' : text,
      );
      if (!sourceMaps) return RuntimeScript(target, url: url);
      final targetMap = File('${target.path}.map')
        ..writeAsStringSync(_portableMap(map.readAsStringSync(), url));
      if (targetMap.path != map.path) map.deleteSync();
      return RuntimeScript(target, url: url, sourceMap: targetMap);
    }

    var text = _withoutMapComment(compiled.readAsStringSync());
    final parts = [
      for (final file in directory.listSync().whereType<File>())
        if (_part.hasMatch(file.path)) file,
    ];
    if (parts.length != (split ? 1 : 0)) {
      throw LahgClientException(
        'the runtime was compiled into ${parts.length} parts, expected '
        '${split ? 1 : 0}',
      );
    }
    RuntimeScript? islands;
    if (parts.firstOrNull case final part?) {
      islands = finish(
        part,
        _withoutMapComment(part.readAsStringSync()),
        'islands',
        islandsName,
      );
      // The compiler names the part in one string literal of the main script.
      final literal = jsonEncode(part.uri.pathSegments.last);
      if (literal.allMatches(text).length != 1) {
        throw LahgClientException(
          'the runtime does not refer to its part $literal once',
        );
      }
      text = text.replaceFirst(literal, jsonEncode(islands.url));
    }
    return ProductionRuntime(
      main: finish(compiled, text, 'runtime', scriptName),
      islands: islands,
    );
  }

  /// File name of the script for islands in a production build.
  static const String islandsName = 'islands.js';

  static final RegExp _part = RegExp(r'\.js_\d+\.part\.js$');
  static final RegExp _mapComment = RegExp(
    r'^//# sourceMappingURL=.*\n?',
    multiLine: true,
  );

  static String _withoutMapComment(String script) {
    final text = script.replaceAll(_mapComment, '').trimRight();
    return '$text\n';
  }

  /// The source map [json] for the script [name], without absolute paths.
  static String _portableMap(String json, String name) {
    final map = jsonDecode(json) as Map<String, Object?>;
    return jsonEncode({
      ...map,
      'file': name,
      'sources': [
        for (final source in map['sources']! as List)
          _portableSource('$source'),
      ],
    });
  }

  static String _portableSource(String source) {
    if (source.startsWith('org-dartlang')) return source;
    final parts = Uri.parse(source).pathSegments;
    final folder = parts.lastIndexWhere((p) => p == 'lib' || p == 'bin');
    return folder < 1
        ? parts.last
        : 'package:${parts.skip(folder - 1).join('/')}';
  }

  /// Compiles the Dart program [entry] to JavaScript in [output] with [dart],
  /// by default the SDK running this program.
  ///
  /// [options] are passed on to `dart compile js`.
  ///
  /// [output] appears complete or not at all: servers may be reading it, and
  /// another process may be compiling it at the same time.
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
    List<String> options = const [],
  }) => _compileForBrowser(
    entry,
    output: output,
    packages: packages,
    workingDirectory: workingDirectory,
    optimization: optimization,
    dart: dart,
    options: options,
  );

  /// [recordOf] gives a line to add to the list of compiled files.
  static Future<void> _compileForBrowser(
    File entry, {
    required File output,
    File? packages,
    Directory? workingDirectory,
    int optimization = 1,
    String? dart,
    List<String> options = const [],
    String Function(File compiled, List<String> deps)? recordOf,
  }) async {
    final program = File(dart ?? Platform.resolvedExecutable);
    if (dart == null && !program.uri.pathSegments.last.startsWith('dart')) {
      throw LahgClientException(
        'only the Dart SDK can compile the client runtime, and this program '
        'is itself compiled: build with "lahg build", which ships it',
      );
    }
    output.parent.createSync(recursive: true);
    final scratch = output.parent.createTempSync('.building-');
    final started = DateTime.now();
    try {
      final compiled = File('${scratch.path}/${output.uri.pathSegments.last}');
      await _compile(
        program,
        entry,
        output: compiled,
        packages: packages,
        workingDirectory: workingDirectory,
        optimization: optimization,
        options: options,
      );
      if (recordOf != null) {
        final deps = File('${compiled.path}.deps');
        final record = recordOf(compiled, deps.readAsLinesSync());
        deps.writeAsStringSync('\n$record\n', mode: FileMode.append);
      }
      // A source edited meanwhile is newer than what was made of it.
      compiled.setLastModifiedSync(started);
      final name = compiled.uri.pathSegments.last;
      for (final file in scratch.listSync().whereType<File>()) {
        if (file.uri.pathSegments.last != name) {
          await _moveInto(file, output.parent);
        }
      }
      await _moveInto(compiled, output.parent); // the one that counts: last
    } finally {
      scratch.deleteSync(recursive: true);
    }
  }

  /// Moves [file] into [directory], over what is there.
  ///
  /// Windows refuses while somebody reads the old file, which takes a moment.
  static Future<void> _moveInto(File file, Directory directory) async {
    final target = '${directory.path}/${file.uri.pathSegments.last}';
    for (var attempt = 1; ; attempt++) {
      try {
        file.renameSync(target);
        return;
      } on FileSystemException {
        if (attempt == 40) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  }

  static Future<void> _compile(
    File program,
    File entry, {
    required File output,
    required File? packages,
    required Directory? workingDirectory,
    required int optimization,
    required List<String> options,
  }) async {
    // Absolute paths: the compiler runs in another directory.
    final process = await Process.run(program.path, <String>[
      'compile',
      'js',
      '-O$optimization',
      ...options,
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
    r'[/\\](lahg_(server|database\w*|db|auth|session|compiler|testing)|sqlite3|postgres)'
    r'(-[^/\\]+)?[/\\]lib[/\\]',
  );

  // -------------------------------------------------------------------------
  // Sources
  // -------------------------------------------------------------------------

  /// The files of this package whose change should invalidate the artifact:
  /// its sources plus the dependency declarations. Those of other packages
  /// are in the list the compiler wrote.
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
