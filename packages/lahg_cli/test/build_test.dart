/// `lahg build` and `lahg start`.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:lahg_cli/src/production/build_cache.dart' show digestOf;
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
      'ui/lib/look.css': [
        for (var i = 0; i < 300; i++) '.look-$i { color: red; }\n',
      ].join(),
      'ui/lib/badge.lah':
          "import './look.css';\n\n"
          'function Badge({ text }) {\n  return <b>{text}</b>;\n}\n\n'
          'export default Badge;\n',
      'ui/lib/unused.lah': 'export default 1;\n',
      // Reached by an import that is not used.
      'ui/lib/extra.lah': 'export const extra = 1;\n',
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
      'views/home.lah',
      'import',
      "import Badge from 'package:ui/badge.lah';\n"
          "import { extra } from 'package:ui/extra.lah';\nimport",
    );
    change('views/home.lah', '<h1>Posts</h1>', '<h1><Badge text="New" /></h1>');
    writeFiles(project, {
      '.env': 'SECRET=1',
      'public/.hidden': 'SECRET=1',
      'public/notes.txt': 'public',
      'public/style/extra.css':
          'p {\n  background: url("../favicon.svg");\n}\n',
      'components/unused.lah': 'export default 1;\n',
    });
    final pub = await Process.run(Platform.resolvedExecutable, [
      'pub', 'get', //
    ], workingDirectory: project.path);
    expect(pub.exitCode, 0, reason: '${pub.stderr}');

    final output = Directory('${project.path}/build');
    final (code, text) = await lahg(project, [
      'build', '--report', 'out/report.json', //
    ]);
    expect(code, ExitCode.success, reason: text);
    expect(text, contains('components/unused.lah'));
    final files = _files(output);
    expect(
      files.where((file) => !file.startsWith('lib/')),
      [
        'app/.dart_tool/package_config.json',
        'app/.lahg/packages/ui/lib/badge.lah',
        'app/.lahg/packages/ui/lib/look.css',
        'app/components/layout.lah',
        'app/public/favicon.svg',
        'app/public/notes.txt',
        'app/public/style/extra.css',
        'app/styles/site.css',
        'app/views/404.lah',
        'app/views/home.lah',
        'app/views/post.lah',
        _server,
        'assets.json',
        'lahg.js',
        'lahg.json',
        ...files.where((file) => file.startsWith('styles/')),
      ]..sort(),
    );
    expect(jsonDecode(File('${output.path}/lahg.json').readAsStringSync()), {
      'format': 1,
      'name': 'app',
      'executable': _server,
      'root': 'app',
      'clientRuntime': 'lahg.js',
      'assets': 'assets.json',
      'port': 8080,
    });
    final assets =
        (jsonDecode(File('${output.path}/assets.json').readAsStringSync())
                as Map)['files']
            as Map<String, Object?>;
    const look = '/_lahg/styles/.lahg/packages/ui/lib/look.css';
    expect(assets.keys, [
      '/_lahg/runtime.js',
      look,
      '/favicon.svg',
      '/notes.txt',
      '/style/extra.css', //
    ]);
    String address(String path) => (assets[path]! as Map)['url']! as String;
    final report = jsonDecode(
      File('${project.path}/out/report.json').readAsStringSync(),
    ) as Map<String, Object?>;
    expect(report['pages'], 3);
    expect(report['reused'], isEmpty);
    expect(report['removedModules'], contains('components/unused.lah'));
    final runtime = (report['javascript']! as Map)['runtime'] as Map;
    expect(runtime['files'], 1);
    expect(runtime['bytes'], File('${output.path}/lahg.js').lengthSync());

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
    // A page that a link leads to has its styles in a file.
    expect(page.body, contains('.look-7{color:red}'));
    final next = await get(
      url,
      headers: {'sec-fetch-site': 'same-origin', 'sec-fetch-mode': 'navigate'},
    );
    expect(next.body, isNot(contains('.look-7')));
    expect(
      next.body,
      contains('<link rel="stylesheet" href="${address(look)}">'),
    );
    expect((await get('$url${address(look)}')).body, contains('.look-7{'));
    expect((await get('$url/posts/hello')).status, 200);
    expect((await get('$url/posts/none')).status, 404);
    expect((await get('$url/notes.txt')).body, 'public');
    expect(page.body, contains('href="${address('/favicon.svg')}"'));
    for (final path in assets.keys) {
      final reply = await get('$url${address(path)}');
      expect(reply.status, 200, reason: path);
      expect((await get('$url$path')).body, reply.body, reason: path);
    }
    expect(
      (await get('$url${address('/style/extra.css')}')).body,
      'p{background:url("..${address('/favicon.svg')}")}',
    );
    for (final path in [
      '/.lahg/packages/ui/lib/badge.lah', '/components/layout.lah', //
      '/.dart_tool/package_config.json', '/lahg.json', '/.hidden',
      '/..%2flahg.json', '/_lahg/dev/client.js', '/_lahg/dev/socket',
    ]) {
      expect((await get('$url$path')).status, isNot(200), reason: path);
    }
    expect(await start.interrupt(), ExitCode.success);
    await expectLater(get(url), throwsNoServer);

    // The same source gives the same output, and a failure leaves it alone.
    final (again, report2) = await lahg(project, ['build', '-o', 'dist']);
    expect(again, 0);
    expect(report2, contains('not compiled again: server, browser runtime'));
    final dist = Directory('${project.path}/dist');
    expect(_files(dist), files);
    for (final path in files) {
      expect(
        digestOf(File('${dist.path}/$path')),
        digestOf(File('${moved.path}/out/$path')),
        reason: path,
      );
    }
    expect(
      Directory('${project.path}/.dart_tool/lahg')
          .listSync()
          .where((entry) => p.basename(entry.path).startsWith('build-')),
      isEmpty,
    );
    final before = File('${dist.path}/lahg.json').lastModifiedSync();
    change('views/home.lah', '</ul>', '');
    var (failed, why) = await lahg(project, ['build', '-o', 'dist']);
    expect(failed, ExitCode.compilation);
    expect(why, contains('views/home.lah:'));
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

  test('a split runtime, source maps and a missing file', () async {
    final project = await createProject('ssr');
    writeFiles(project, {
      'views/form.lah':
          'function Form() {\n'
          '  return <form data-lahg-post="/x"><img src="/gone.png" /></form>;\n'
          '}\n\nexport default Form;\n',
      'views/counter.lah':
          'function Counter() {\n'
          '  const [n, setN] = useState(0);\n'
          '  return <button onClick={() => setN(n + 1)}>{n}</button>;\n'
          '}\n\nexport default Counter;\n',
    });
    var (code, text) = await lahg(project, ['build', '--source-maps']);
    expect(code, ExitCode.success, reason: text);
    expect(text, contains('views/form.lah:2: /gone.png is not there'));
    final output = Directory('${project.path}/build');
    expect(
      _files(output),
      containsAll([
        'lahg.js', 'lahg.js.map', 'islands.js', 'islands.js.map', //
      ]),
    );
    expect(
      File('${output.path}/lahg.js.map').readAsStringSync(),
      isNot(contains(p.basename(project.parent.path))),
    );

    final start = Command(project, ['start', '--port', '0']);
    addTearDown(start.interrupt);
    final url = addressIn(await start.says('http://'));
    String? script(String html, String name) =>
        RegExp('"(/_lahg/$name[^"]*)"').firstMatch(html)?[1];
    final form = (await get('$url/form')).body;
    expect(script(form, 'runtime'), isNotNull);
    expect(script(form, 'islands'), isNull);
    final counter = (await get('$url/counter')).body;
    final runtime = await get('$url${script(counter, 'runtime')}');
    final islands = script(counter, 'islands')!;
    expect(runtime.body, contains('"${islands.split('/').last}"'));
    expect(runtime.body, contains('//# sourceMappingURL='));
    expect((await get('$url$islands')).status, 200);
    expect((await get('$url$islands.map')).status, 200);
    expect(await start.interrupt(), ExitCode.success);

    // What is only a warning otherwise fails a strict build.
    (code, text) = await lahg(project, ['build', '--strict']);
    expect(code, ExitCode.compilation, reason: text);
    expect(_files(output), contains('lahg.js.map'));

    // So does what the browser cannot do, with the place in the source.
    writeFiles(project, {
      'views/form.lah':
          'function Form() {\n'
          '  const [n, setN] = useState(0);\n'
          '  useEffect(() => { setN(n + 1); }, [n]);\n'
          '  return <p>{n}</p>;\n'
          '}\n\nexport default Form;\n',
    });
    const place = 'views/form.lah:3:3';
    (code, text) = await lahg(project, ['analyze']);
    expect(code, ExitCode.success, reason: text);
    expect(text, allOf(contains(place), contains('LAHG2001')));
    for (final command in ['analyze', 'build']) {
      (code, text) = await lahg(project, [command, '--strict']);
      expect(code, ExitCode.compilation, reason: text);
      expect(text, contains(place));
    }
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
