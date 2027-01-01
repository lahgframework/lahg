/// `lahg build` on a new project: from nothing, unchanged, and after edits.
library;

import 'dart:convert';
import 'dart:io';

import 'fixtures.dart';
import 'measure.dart';

/// `null` without a Dart SDK. [cli] is `packages/lahg_cli/bin/lahg.dart`.
Future<List<Metric>?> buildSuite(String cli) async {
  final dart = Platform.isWindows ? 'dart.bat' : 'dart';
  Future<ProcessResult> run(List<String> arguments, String directory) =>
      Process.run(
        dart,
        arguments,
        workingDirectory: directory,
        runInShell: Platform.isWindows,
      );
  try {
    if ((await run(['--version'], '.')).exitCode != 0) return null;
  } on ProcessException {
    return null;
  }
  return inTemporaryFolder((folder) async {
    Future<void> lahg(List<String> arguments, String directory) async {
      final result = await run(['run', cli, ...arguments], directory);
      if (result.exitCode == 0) return;
      throw StateError(
        'lahg ${arguments.join(' ')} failed:\n'
        '${result.stdout}${result.stderr}',
      );
    }

    await lahg(['create', 'site', '--template', 'ssr'], folder.path);
    final project = '${folder.path}/site';
    Future<Map<String, Object?>> build([List<String> more = const []]) async {
      await lahg(['build', '--report', 'report.json', ...more], project);
      return jsonDecode(File('$project/report.json').readAsStringSync())
          as Map<String, Object?>;
    }

    void edit(String path, String comment) {
      final file = File('$project/$path');
      // A file that was made here would be measured instead.
      if (!file.existsSync()) throw StateError('a new project has no $path');
      file.writeAsStringSync(
        '$comment ${DateTime.now().microsecondsSinceEpoch}\n',
        mode: FileMode.append,
      );
    }

    // The first build of all also fills the file system's caches.
    await build(['--no-cache']);
    var last = const <String, Object?>{};
    Future<Metric> measure(
      String name,
      int samples, {
      void Function()? before,
      List<String> arguments = const [],
    }) async {
      final taken = <double>[];
      for (var i = 0; i < samples; i++) {
        before?.call();
        last = await build(arguments);
        taken.add((last['milliseconds']! as num).toDouble());
      }
      return summarize('build.$name', taken, 'ms');
    }

    final fromNothing = await measure(
      'from-nothing',
      3,
      arguments: ['--no-cache'],
    );
    await build(); // fills the cache
    final times = [
      fromNothing,
      await measure('unchanged', 5),
      await measure(
        'edited-page',
        5,
        before: () => edit('views/home.lah', '//'),
      ),
      await measure(
        'edited-server',
        3,
        before: () => edit('lib/posts.dart', '//'),
      ),
    ];
    final runtime =
        (last['javascript']! as Map)['runtime'] as Map<String, Object?>;
    final css = last['css']! as Map<String, Object?>;
    return [
      ...times,
      for (final (name, bytes) in [
        ('runtime', runtime['bytes']),
        ('runtime-gzip', runtime['gzip']),
        ('css', css['bytesAfter']),
        ('total', last['bytes']),
      ])
        Metric('build.size.$name', (bytes! as num) / 1024, 'KiB'),
    ];
  });
}
