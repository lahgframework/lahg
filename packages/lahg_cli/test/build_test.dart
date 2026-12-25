/// `lahg build` and `lahg start`.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

List<String> _files(Directory folder) => [
  for (final file in folder.listSync(recursive: true).whereType<File>())
    p.url.joinAll(p.split(p.relative(file.path, from: folder.path))),
]..sort();

final String _server = Platform.isWindows ? 'bin/server.exe' : 'bin/server';

void main() {
  test('pages, a package of components, and a second build', () async {
    final project = await createProject('ssr');
    final base = project.parent;
    writeFiles(base, {
      'ui/pubspec.yaml': 'name: ui\nenvironment:\n  sdk: ^3.14.0\n',
      'ui/lib/badge.lah':
          'function Badge({ text }) {\n  return <b>{text}</b>;\n}\n\n'
          'export default Badge;\n',
      'ui/lib/unused.lah': 'export default 1;\n',
    });
    void change(String path, String from, String to) {
      final file = File('${project.path}/$path');
      expect(file.readAsStringSync(), contains(from));
      file.writeAsStringSync(file.readAsStringSync().replaceFirst(from, to));
    }

    change(
      'pubspec.yaml',
      'dependencies:\n',
      'dependencies:\n  ui:\n    path: ../ui\n',
    );
    change(
      'views/index.lah',
      'import',
      "import Badge from 'package:ui/badge.lah';\nimport",
    );
    change(
      'views/index.lah',
      '<h1>Posts</h1>',
      '<h1><Badge text="New" /></h1>',
    );
    writeFiles(project, {
      '.env': 'SECRET=1',
      'public/.hidden': 'SECRET=1',
      'public/notes.txt': 'public',
    });
    final pub = await Process.run(Platform.resolvedExecutable, [
      'pub', 'get', //
    ], workingDirectory: project.path);
    expect(pub.exitCode, 0, reason: '${pub.stderr}');

    final output = Directory('${project.path}/build');
    final (code, text) = await lahg(project, ['build']);
    expect(code, ExitCode.success, reason: text);
    final files = _files(output);
    expect(
      files.where((file) => !file.startsWith('lib/')),
      [
        'app/.dart_tool/package_config.json',
        'app/.lahg/packages/ui/lib/badge.lah',
        'app/components/layout.lah',
        'app/public/favicon.svg',
        'app/public/notes.txt',
        'app/styles/site.css',
        'app/views/404.lah',
        'app/views/index.lah',
        'app/views/post.lah',
        _server,
        'lahg.js',
        'lahg.json',
      ]..sort(),
    );
    expect(jsonDecode(File('${output.path}/lahg.json').readAsStringSync()), {
      'format': 1,
      'name': 'app',
      'executable': _server,
      'root': 'app',
      'clientRuntime': 'lahg.js',
      'port': 8080,
    });

    // It does not need the project: the folder can be taken elsewhere.
    final moved = Directory('${base.path}/elsewhere/app');
    writeFiles(moved, {
      'pubspec.yaml':
          'name: app\ndependencies:\n  lahg_server: any\n'
          'lahg:\n  output: out\n',
    });
    output.renameSync('${moved.path}/out');
    final start = Command(moved, ['start', '--port', '0']);
    addTearDown(start.interrupt);
    final url = addressIn(await start.says('http://'));
    final page = await get(url);
    expect(page.status, 200, reason: page.body);
    expect(page.body, contains('<b>New</b>'));
    expect(page.body, isNot(contains('_lahg/dev')));
    expect((await get('$url/posts/hello')).status, 200);
    expect((await get('$url/posts/none')).status, 404);
    expect((await get('$url/notes.txt')).body, 'public');
    for (final path in [
      '/.lahg/packages/ui/lib/badge.lah', '/components/layout.lah', //
      '/.dart_tool/package_config.json', '/lahg.json', '/.hidden',
      '/..%2flahg.json', '/_lahg/dev/client.js', '/_lahg/dev/socket',
    ]) {
      expect((await get('$url$path')).status, isNot(200), reason: path);
    }
    expect(await start.interrupt(), ExitCode.success);
    await expectLater(get(url), throwsA(isA<SocketException>()));

    // The same source gives the same output, and a failure leaves it alone.
    expect((await lahg(project, ['build', '-o', 'dist'])).$1, 0);
    final dist = Directory('${project.path}/dist');
    expect(_files(dist), files);
    final before = File('${dist.path}/lahg.json').lastModifiedSync();
    change('views/index.lah', '</ul>', '');
    var (failed, why) = await lahg(project, ['build', '-o', 'dist']);
    expect(failed, ExitCode.compilation);
    expect(why, contains('views/index.lah:'));
    expect(File('${dist.path}/lahg.json').lastModifiedSync(), before);

    // A folder that is not a build is never replaced.
    writeFiles(project, {'mine/file.txt': 'mine'});
    (failed, why) = await lahg(project, ['build', '-o', 'mine']);
    expect(failed, ExitCode.failure);
    expect(why, contains('was not made by "lahg build"'));

    // An incomplete one is not run.
    File('${dist.path}/lahg.js').deleteSync();
    (failed, why) = await lahg(project, ['start', '-o', 'dist']);
    expect(failed, ExitCode.failure);
    expect(why, contains('dist/lahg.js is missing'));
  });

  test('an API, and Dart code that does not compile', () async {
    final project = await createProject('api');
    final (code, text) = await lahg(project, ['build']);
    expect(code, ExitCode.success, reason: text);
    final output = Directory('${project.path}/build');
    expect(
      _files(output).where((file) => !file.startsWith('lib/')),
      [_server, 'lahg.json']..sort(),
    );

    // Host and port: a flag, else the environment, else the build.
    final start = Command(
      project,
      ['start', '--port', '0'],
      environment: const {'LAHG_PORT': '1', 'LAHG_HOST': 'localhost'},
    );
    addTearDown(start.interrupt);
    final url = addressIn(await start.says('http://'));
    expect((await get('$url/health')).body, '{"status":"ok"}');
    expect(await start.interrupt(), 0);

    final app = File('${project.path}/lib/app.dart');
    app.writeAsStringSync('${app.readAsStringSync()}\nfinal x = nothing;\n');
    final (failed, why) = await lahg(project, ['build']);
    expect(failed, ExitCode.compilation, reason: why);
    expect(why, contains('lib/app.dart:'));
    expect(why, contains('final x = nothing;'));
    expect(_files(output), contains('lahg.json'));
  });
}
