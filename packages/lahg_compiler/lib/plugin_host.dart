/// Runs the plugins of an application for the `lahg` tool.
///
/// The tool is compiled without them, so it starts the application's plugins
/// in a process of their own and asks it for each step. Applications do not
/// use this library themselves.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart';

import 'lahg_compiler.dart';

/// Answers the requests on standard input, one JSON object per line, until
/// one says `stop` or the input ends. [arguments] holds the marker that tells
/// answers from what plugins print.
Future<void> runPluginHost(
  PluginRegistry Function() createPlugins,
  List<String> arguments,
) async {
  final marker = arguments.single;
  final host = PluginHost(createPlugins);
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final request = jsonDecode(line) as Map<String, Object?>;
    final answer = await host.answer(request);
    stdout.writeln('$marker${jsonEncode(answer)}');
    if (request['do'] == 'stop') break;
  }
  await host.dispose();
  await stdout.flush();
  // A timer some plugin forgot must not keep the tool waiting.
  exit(0);
}

/// See [runPluginHost]. Requests come one at a time.
class PluginHost {
  PluginHost(this._create);

  final PluginRegistry Function() _create;
  PluginRegistry? _registry;
  late PluginPipeline _pipeline;
  late _Build _build;

  /// Never throws: a failure is part of the answer.
  Future<Map<String, Object?>> answer(Map<String, Object?> request) async {
    try {
      final result = switch (request['do']) {
        'start' => await _start(request),
        'modules' => _modules((request['files']! as Map).cast()),
        'files' => await _files(request),
        'finished' => await _finished(request),
        'stop' => await _stop(),
        final other => throw StateError('unknown request "$other"'),
      };
      return {'ok': true, ...result};
    } catch (error, stackTrace) {
      return {
        'ok': false,
        'message': error is FrameworkException ? error.message : '$error',
        if (error is PluginException) 'code': error.code,
        if (error is! FrameworkException) 'stackTrace': '$stackTrace',
      };
    }
  }

  Future<void> dispose() async {
    try {
      await _stop();
    } catch (error) {
      stderr.writeln(error);
    }
  }

  Future<Map<String, Object?>> _start(Map<String, Object?> request) async {
    final registry = _registry = PluginRegistry.forBuild(_create);
    registry.log ??= stdout.writeln;
    await registry.initialize();
    // Whether results repeat matters most where they are kept.
    _pipeline = PluginPipeline(registry, checkRepeats: true);
    _build = _Build(
      request['name']! as String,
      request['directory']! as String,
    );
    if (request['build'] == true) {
      await _each('beforeBuild', (plugin) => plugin.beforeBuild(_build));
    }
    return {
      'plugins': [
        for (final plugin in registry.active<LahgPlugin>()) plugin.info.id,
      ],
      'compiler': registry.active<CompilerPlugin>().isNotEmpty,
      'problems': _build.take(),
    };
  }

  Future<Map<String, Object?>> _stop() async {
    final registry = _registry;
    _registry = null;
    await registry?.dispose();
    return const {};
  }

  Future<void> _each(
    String hook,
    FutureOr<void> Function(BuildPlugin plugin) run,
  ) async {
    for (final plugin in _registry!.active<BuildPlugin>()) {
      try {
        await run(plugin);
      } on PluginException {
        rethrow;
      } catch (error, stackTrace) {
        throw PluginException(
          'plugin "${plugin.info.id}" failed in $hook: $error',
          code: PluginException.hook,
          pluginId: plugin.info.id,
          cause: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  // -- compiler plugins -----------------------------------------------------

  /// Applies the compiler plugins to [files]: name and text by path.
  Map<String, Object?> _modules(Map<String, Object?> files) => {
    'files': {
      for (final MapEntry(key: path, value: file as Map) in files.entries)
        path: _module(path, file['name']! as String, file['text']! as String),
    },
  };

  Map<String, Object?> _module(String path, String name, String text) {
    try {
      if (path.toLowerCase().endsWith('.css')) {
        final result = _pipeline.stylesheet(text, name);
        return {if (result != text) 'text': result};
      }
      final (result, mapping) = _pipeline.source(text, name);
      final changed = {
        if (mapping != null) ...{'text': result, 'mapping': mapping.toJson()},
      };
      final List<Statement> after;
      try {
        after = _pipeline.parse(text, name, file: path);
      } on PluginException {
        rethrow;
      } on Exception {
        // An error of the module itself. The tool finds it as well, along
        // with everything else.
        return changed;
      }
      final before = Parser(result, file: path).parseProgram();
      return {
        ...changed,
        'problems': [
          for (final problem in _pipeline.check(
            ParsedModule(name, after),
            file: path,
          ))
            problem.toJson(),
        ],
        // Used by the finished tree, but not by the text.
        'names': [...referencedNames(after).difference(referencedNames(before))]
          ..sort(),
      };
    } on PluginException catch (error) {
      return {
        'problems': [
          Diagnostic(
            code: error.code,
            message: error.message,
            severity: DiagnosticSeverity.error,
            file: path,
          ).toJson(),
        ],
      };
    }
  }

  // -- build plugins --------------------------------------------------------

  Future<Map<String, Object?>> _files(Map<String, Object?> request) async {
    final files = _StaticFiles(
      Directory(request['folder']! as String),
      (request['files']! as Map).cast(),
    );
    for (final url in files.urls) {
      await _each('processFile($url)', (plugin) async {
        final file = files[url]!;
        final result = await plugin.processFile(file, _build);
        if (result != null) files.write(url, result);
      });
    }
    await _each('finishFiles', (plugin) => plugin.finishFiles(files, _build));
    return {'files': files._files, 'problems': _build.take()};
  }

  Future<Map<String, Object?>> _finished(Map<String, Object?> request) async {
    final summary = BuildSummary.fromJson((request['summary']! as Map).cast());
    await _each('afterBuild', (plugin) => plugin.afterBuild(summary, _build));
    return {'problems': _build.take()};
  }
}

class _Build implements BuildContext {
  _Build(this.name, this.directory);

  @override
  final String name;

  @override
  final String directory;

  final List<Diagnostic> _problems = [];

  @override
  void report(Diagnostic problem) => _problems.add(problem);

  List<Map<String, Object?>> take() {
    final problems = [for (final problem in _problems) problem.toJson()];
    _problems.clear();
    return problems;
  }
}

class _StaticFiles implements StaticFiles {
  _StaticFiles(this._folder, Map<String, String> files) : _files = {...files};

  /// Where new files go.
  final Directory _folder;

  /// Absolute path by address.
  final Map<String, String> _files;

  @override
  List<String> get urls => _files.keys.toList()..sort();

  @override
  StaticFile? operator [](String url) {
    final path = _files[url];
    return path == null ? null : StaticFile(url, File(path).readAsBytesSync());
  }

  @override
  void write(String url, List<int> bytes) {
    final path = _files[url] ??= _pathOf(url);
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  }

  @override
  void writeText(String url, String text) => write(url, utf8.encode(text));

  @override
  void remove(String url) {
    final path = _files.remove(url);
    if (path == null) {
      throw ArgumentError.value(url, 'url', 'there is no such static file');
    }
    File(path).deleteSync();
  }

  String _pathOf(String url) {
    final segments = url.split('/');
    if (!url.startsWith('/') ||
        segments.length < 2 ||
        segments
            .skip(1)
            .any(
              (segment) =>
                  segment.isEmpty ||
                  segment.startsWith('.') ||
                  _notInFiles.hasMatch(segment),
            )) {
      throw ArgumentError.value(
        url,
        'url',
        'must be the address of a file, like /images/logo.svg',
      );
    }
    return '${_folder.path}$url';
  }

  static final _notInFiles = RegExp(r'[\\:*?"<>|#%\x00-\x1f\x7f]');
}
