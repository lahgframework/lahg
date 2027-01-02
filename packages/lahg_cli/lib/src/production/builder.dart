/// `lahg build`: an application as a folder that runs without the Dart SDK.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart'
    show BuildSummary, DiagnosticSeverity, LahgRuntime, PackageConfig;
import 'package:lahg_language_server/analysis.dart' show LahgProject;
import 'package:lahg_render/lahg_render.dart';
import 'package:lahg_server/host.dart';
import 'package:lahg_server/lahg_server.dart' show BuildAssets, Lahg;
import 'package:path/path.dart' as p;

import '../development/app_process.dart' show writeIfChanged;
import '../diagnostics/dart_errors.dart';
import '../diagnostics/problem.dart';
import '../exit_codes.dart';
import '../logging/logger.dart';
import '../process/dart.dart';
import '../project/app_plugins.dart';
import '../project/module_check.dart';
import '../project/project.dart';
import 'app_modules.dart';
import 'browser_assets.dart';
import 'build_cache.dart';
import 'build_report.dart';
import 'static_assets.dart';

/// Builds [project] into its output folder:
///
/// ```text
/// build/
///   lahg.json        what is here; `lahg start` reads it
///   assets.json      static files and their addresses
///   lahg.js          browser runtime, when there are pages
///   islands.js       its code for islands, when that is loaded separately
///   styles/          larger stylesheets that pages import, as files
///   bin/server[.exe] the application, compiled
///   lib/             native libraries it needs, if any
///   app/             pages, components, styles and static files
/// ```
///
/// Pages are rendered on the server when they are asked for, so their source
/// is part of the output — never of what is sent to browsers. Files keep their
/// names; the addresses that contain a digest exist in `assets.json`, which
/// the server puts into pages.
///
/// The output is verified and then put in place as a whole: a build that
/// fails leaves the previous one alone.
class Builder {
  Builder(this.project, this.logger)
    : cache = BuildCache(
        Directory(p.join(project.workspace, 'cache')),
        enabled: project.config.compilationCache,
      );

  final Project project;
  final Logger logger;
  final BuildCache cache;

  late final SourceKeys _keys = SourceKeys(project);

  /// Folder of imported `.lah` packages inside `app/`. The leading dot keeps
  /// the server from serving it.
  static const String _packages = '.lahg/packages';

  Future<BuildReport> run() async {
    final watch = Stopwatch()..start();
    project.checkRunnable(onRemark: logger.warn);
    _checkOutput();
    final plugins = await AppPlugins.start(project, logger, build: true);
    try {
      final steps = <String, Duration>{
        if (plugins != null) 'plugins': watch.elapsed,
      };
      return await _run(plugins, watch, steps);
    } finally {
      await plugins?.close();
    }
  }

  Future<BuildReport> _run(
    AppPlugins? plugins,
    Stopwatch watch,
    Map<String, Duration> steps,
  ) async {
    Future<T> step<T>(String name, FutureOr<T> Function() work) async {
      final clock = Stopwatch()..start();
      final result = await work();
      steps[name] = clock.elapsed;
      return result;
    }

    if (plugins != null) _report(plugins.problems, 'plugins');
    logger.info('checking ${project.name}');
    final check = ModuleCheck(project);
    await step(
      'check',
      () async => _report(await check.runWith(plugins), 'pages'),
    );
    final pages = project.modules.where(project.isPage).length;
    final modules = await step(
      'optimize',
      () => AppModules.of(
        project,
        check.analyzer,
        names: plugins?.names ?? const {},
      ),
    );

    logger.info('compiling');
    // A folder of its own, so two builds do not get into each other's way.
    final work = _workFolder();
    final stage = Directory(p.join(work.path, 'stage'))..createSync();
    final bundle = Directory(p.join(work.path, 'bundle'));
    final BuildAssets assets;
    final StaticAssets static;
    final bool serverCached;
    var runtimeCached = false;
    try {
      final runtime = project.modules.isEmpty
          ? Future<({ProductionRuntime runtime, bool cached})?>.value()
          : step(
              'browser runtime',
              () => buildProductionRuntime(
                project,
                Directory(p.join(work.path, 'runtime')),
                cache: cache,
                keys: _keys,
                split: project.config.codeSplitting && modules.splitsRuntime,
                digest: project.config.assetHashing
                    ? StaticAssets.digest
                    : null,
              ),
            );
      runtime.ignore(); // awaited below; the other failure may come first
      serverCached = await step('server', () => _compile(bundle));
      final scripts = await runtime;
      runtimeCached = scripts?.cached ?? false;

      _copyTree(p.join(bundle.path, 'bundle'), stage.path);
      final app = Directory(p.join(stage.path, 'app'))..createSync();
      static = StaticAssets(
        stage,
        minify: project.config.minify,
        hash: project.config.assetHashing,
      );
      assets = await step('assets', () async {
        _writeSources(modules, app.path, static);
        _copyStatic(app.path, static);
        if (plugins != null) await _processFiles(plugins, app.path, static);
        for (final script in scripts?.runtime.scripts ?? <RuntimeScript>[]) {
          final name = p.basename(script.file.path);
          final path =
              '/_lahg/${name == ClientRuntime.scriptName ? 'runtime.js' : name}';
          _copy(script.file.path, p.join(stage.path, name));
          static.addFinished(path, url: '/_lahg/${script.url}', file: name);
          if (script.sourceMap case final map?) {
            _copy(map.path, p.join(stage.path, '$name.map'));
            static.addFinished(
              '$path.map',
              url: '/_lahg/${script.url}.map',
              file: '$name.map',
            );
          }
        }
        return static.finish();
      });
      const encoder = JsonEncoder.withIndent('  ');
      if (assets.files.isNotEmpty) {
        File(p.join(stage.path, BuildAssets.fileName))
            .writeAsStringSync('${encoder.convert(assets)}\n');
      }
      final script = scripts == null ? null : ClientRuntime.scriptName;
      final executable = Platform.isWindows ? 'server.exe' : 'server';
      File(p.join(stage.path, BundleManifest.fileName)).writeAsStringSync(
        '${encoder.convert(BundleManifest(name: project.name, executable: 'bin/$executable', root: 'app', clientRuntime: script, assets: assets.files.isEmpty ? null : BuildAssets.fileName, host: project.config.declared.contains('host') ? project.config.host : null, port: project.config.declared.contains('port') ? project.config.port : null, pluginsApplied: plugins?.compiles ?? false).toJson())}\n',
      );
      _report([
        for (final warning in [...modules.warnings, ...static.warnings])
          Problem(kind: ProblemKind.warning, message: warning),
      ], 'static files');
      await step('verify', () => _verify(stage));
      await _putInPlace(stage, Directory(p.join(work.path, 'previous')));
    } finally {
      _remove(work);
    }

    final files = Directory(project.output)
        .listSync(recursive: true)
        .whereType<File>()
        .toList();
    final bytes = files.fold(0, (sum, file) => sum + file.lengthSync());
    if (plugins != null) {
      final summary = BuildSummary(
        output: project.output,
        pages: pages,
        files: files.length,
        bytes: bytes,
        elapsed: watch.elapsed,
        addresses: {
          for (final MapEntry(:key, :value) in assets.files.entries)
            key: value.url,
        },
      );
      try {
        _report(await plugins.finished(summary), 'plugins');
      } on CliException catch (error) {
        throw CliException(
          'the build is in place, but a plugin failed afterwards: '
          '${error.message}',
          error.exitCode,
        );
      }
    }
    return BuildReport(
      pages: pages,
      files: files.length,
      bytes: bytes,
      elapsed: watch.elapsed,
      steps: steps,
      reused: [
        if (serverCached) 'server',
        if (runtimeCached) 'browser runtime',
      ],
      assets: assets,
      cssBefore: static.cssBefore,
      cssAfter: static.cssAfter,
      removedModules: [
        for (final file in modules.removedFiles) project.display(file),
      ],
    );
  }

  /// A new folder for this build. Those of builds that were killed go.
  Directory _workFolder() {
    final workspace = Directory(project.workspace)..createSync(recursive: true);
    for (final folder in workspace.listSync().whereType<Directory>()) {
      if (p.basename(folder.path).startsWith('build-') &&
          DateTime.now().difference(folder.statSync().changed).inHours >= 24) {
        _remove(folder);
      }
    }
    return workspace.createTempSync('build-');
  }

  /// Reads the finished build in [stage] the way `lahg start` does, and
  /// compiles its modules once more: optimizing them must not have broken
  /// any.
  void _verify(Directory stage) {
    final manifest = BundleManifest.read(stage);
    final problems = [
      for (final path in [
        manifest.executable,
        manifest.root,
        ?manifest.clientRuntime,
      ])
        if (FileSystemEntity.typeSync(p.join(stage.path, path)) ==
            FileSystemEntityType.notFound)
          '$path is missing',
      if (manifest.assets case final assets?)
        ...StaticAssets.verify(
          BuildAssets.read(File(p.join(stage.path, assets))),
          stage,
        ),
    ];
    final root = p.join(stage.path, manifest.root);
    final modules = LahgProject(Directory(root));
    for (final file in Directory(root).listSync(recursive: true)) {
      if (file is! File || !Project.isModule(file.path)) continue;
      if (p.isWithin(p.join(root, project.config.public), file.path)) continue;
      for (final diagnostic in modules.check(file.path)) {
        if (diagnostic.severity != DiagnosticSeverity.error) continue;
        problems.add(
          '${p.relative(file.path, from: root)}: ${diagnostic.message}',
        );
      }
    }
    if (problems.isEmpty) return;
    throw CliException(
      'the build is not usable:\n${problems.join('\n')}',
      ExitCode.failure,
      hint: 'please report this; "treeShaking: false" may help meanwhile',
    );
  }

  void _report(List<Problem> problems, String what) {
    for (final problem in problems) {
      problem.log(logger);
    }
    final errors = problems.where((problem) => problem.isError).length;
    if (errors > 0) {
      throw CliException(
        errors == 1
            ? '1 problem in the $what'
            : '$errors problems in the $what',
        ExitCode.compilation,
      );
    }
    if (project.config.strict && problems.isNotEmpty) {
      throw CliException(
        '${problems.length} warnings in the $what, which "strict" forbids',
        ExitCode.compilation,
      );
    }
  }

  /// Only a folder made by an earlier build may be replaced.
  void _checkOutput() {
    final output = Directory(project.output);
    if (!output.existsSync() ||
        File(p.join(output.path, BundleManifest.fileName)).existsSync() ||
        output.listSync().isEmpty) {
      return;
    }
    throw CliException(
      'the output folder ${project.display(output.path)} exists and was not '
      'made by "lahg build", so it is not replaced',
      ExitCode.failure,
      hint: 'delete it, or choose another one with --out-dir',
    );
  }

  /// Compiles the application into [bundle]; returns whether the cache had
  /// it.
  Future<bool> _compile(Directory bundle) async {
    final wrapper = File(p.join(project.workspace, 'server.dart'));
    final entry = p
        .relative(project.entry, from: project.workspace)
        .replaceAll(r'\', '/');
    writeIfChanged(
      wrapper,
      '// Generated by "lahg build".\n'
      "import 'package:lahg_server/host.dart';\n\n"
      "import '$entry' as app;\n\n"
      'Future<void> main(List<String> arguments) =>\n'
      '    runBundle(app.main, arguments);\n',
    );
    if (_keys.hasLocalHooks) {
      // What such a hook reads is not known, so the result cannot be reused.
      logger.debug('a package has a build hook: compiling without the cache');
      await _runCompiler(wrapper, bundle);
      return false;
    }
    return cache.obtain(
      'server',
      {
        'sdk': _keys.sdk,
        'packages': _keys.of(),
        'wrapper': wrapper.readAsStringSync(),
      },
      bundle,
      (target) => _runCompiler(wrapper, target),
    );
  }

  Future<void> _runCompiler(File wrapper, Directory target) async {
    final result = await runDart([
      'build',
      'cli',
      '--target=${wrapper.path}',
      '--output=${target.path}',
    ], directory: project.directory);
    logger.debug(result.output);
    if (result.exitCode == 0) return;
    final problems = dartProblems(
      result.output,
      directory: project.directory,
      display: project.display,
      packageDirectory: project.packageDirectory,
    );
    if (problems.isEmpty) {
      throw CliException(
        'the application does not compile:\n${result.output.trim()}',
        ExitCode.compilation,
      );
    }
    _report(problems, 'Dart code');
  }

  /// Writes every module and imported stylesheet that is needed.
  void _writeSources(AppModules modules, String app, StaticAssets static) {
    void write(String file, String to) {
      final target = File(p.join(app, to))..parent.createSync(recursive: true);
      target.writeAsStringSync(modules.sources[file]!);
      if (to.toLowerCase().endsWith('.css')) {
        final path = to.replaceAll(r'\', '/');
        static.addImported(path, 'app/$path');
      }
    }

    final root = LahgRuntime.normalizePath(project.root);
    final packages = <String, String>{};
    final config = project.packageConfig.existsSync()
        ? PackageConfig.read(project.packageConfig)
        : null;
    for (final file in modules.sources.keys) {
      if (file.startsWith('$root/')) {
        write(file, file.substring(root.length + 1));
        continue;
      }
      final package = config?.libDirs.entries
          .map((e) => (e.key, LahgRuntime.normalizePath(e.value)))
          .where((e) => file.startsWith('${e.$2}/'))
          .firstOrNull;
      if (package == null) {
        throw CliException(
          '$file is imported but lies outside of the application root '
          '${project.display(project.root)}',
          ExitCode.compilation,
          hint: 'move it into the application, or import it from a package',
        );
      }
      final (name, folder) = package;
      packages[name] = '$_packages/$name';
      write(file, '$_packages/$name/lib/${file.substring(folder.length + 1)}');
    }
    if (packages.isEmpty) return;
    // Where the compiler looks a `package:` import up.
    File(p.join(app, '.dart_tool', 'package_config.json'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert({
          'configVersion': 2,
          'packages': [
            for (final name in packages.keys.toList()..sort()) {'name': name, 'rootUri': '../${packages[name]}', 'packageUri': 'lib/'},
          ],
        })}\n',
      );
  }

  /// Copies the files the server would hand out, judged by the server's own
  /// rules: what it refuses to serve does not leave the project.
  void _copyStatic(String app, StaticAssets static) {
    final public = Directory(project.public).existsSync();
    final lahg = Lahg(
      root: project.root,
      views: Directory(project.views).existsSync()
          ? project.config.views
          : null,
      publicDir: public ? project.config.public : null,
    );
    final folder = public ? project.public : project.root;
    for (final file in project.filesIn(folder)) {
      final url = '/${p.relative(file, from: folder).replaceAll(r'\', '/')}';
      if (lahg.resolveAsset(url) == null) {
        if (public) logger.debug('not served, so not copied: $url');
        continue;
      }
      final to = p.relative(file, from: project.root).replaceAll(r'\', '/');
      final target = p.join(app, to);
      // A stylesheet that modules import as well is there already.
      if (!File(target).existsSync()) _copy(file, target);
      static.addPublic(url, 'app/$to');
    }
  }

  /// Lets [plugins] change what [_copyStatic] copied.
  Future<void> _processFiles(
    AppPlugins plugins,
    String app,
    StaticAssets static,
  ) async {
    final before = static.publicFiles;
    final public = Directory(project.public).existsSync();
    final (files, problems) = await plugins.processFiles(
      before,
      folder: public ? p.join(app, project.config.public) : app,
    );
    _report(problems, 'static files');
    final lahg = Lahg(
      root: app,
      views: Directory(project.views).existsSync()
          ? project.config.views
          : null,
      publicDir: public ? project.config.public : null,
    );
    for (final url in files.keys) {
      if (before.containsKey(url) || lahg.resolveAsset(url) != null) continue;
      throw CliException(
        'a plugin added the static file $url, which the server would not '
        'serve',
        ExitCode.compilation,
        hint:
            'names of source files, and those that start with "." or "_", '
            'are private',
      );
    }
    static.publicFiles = files;
  }

  static void _copy(String from, String to) {
    Directory(p.dirname(to)).createSync(recursive: true);
    File(from).copySync(to);
  }

  static void _copyTree(String from, String to) {
    for (final entry in Directory(from).listSync(recursive: true)) {
      if (entry is! File) continue;
      _copy(entry.path, p.join(to, p.relative(entry.path, from: from)));
    }
  }

  Future<void> _putInPlace(Directory stage, Directory previous) async {
    final output = Directory(project.output);
    try {
      if (output.existsSync()) await moveFolder(output, previous.path);
    } on FileSystemException catch (error) {
      throw CliException(
        'the previous build cannot be replaced: '
        '${error.osError?.message ?? error.message}',
        ExitCode.failure,
        hint: 'it may still be running; stop it first',
      );
    }
    try {
      output.parent.createSync(recursive: true);
      await moveFolder(stage, output.path);
    } on FileSystemException {
      if (previous.existsSync()) await moveFolder(previous, output.path);
      rethrow;
    }
  }

  static void _remove(Directory directory) {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  }
}

/// Renames [folder] to [path].
///
/// Windows refuses while a program has a file in it open. A virus scanner does
/// for a moment after something was written, so this tries for two seconds.
Future<void> moveFolder(Directory folder, String path) async {
  for (var attempt = 1; ; attempt++) {
    try {
      folder.renameSync(path);
      return;
    } on FileSystemException {
      if (attempt == 40 || !folder.existsSync()) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}
