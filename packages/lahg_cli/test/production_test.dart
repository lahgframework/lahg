/// The parts of `lahg build`, without compiling anything.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/src/production/app_modules.dart';
import 'package:lahg_cli/src/production/browser_assets.dart';
import 'package:lahg_cli/src/production/build_cache.dart';
import 'package:lahg_cli/src/production/builder.dart' show moveFolder;
import 'package:lahg_cli/src/production/static_assets.dart';
import 'package:lahg_cli/src/project/module_check.dart';
import 'package:lahg_cli/src/project/project.dart';
import 'package:lahg_server/lahg_server.dart' show BuildAssets;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late Directory folder;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('lahg_production_');
    addTearDown(() => folder.deleteSync(recursive: true));
  });

  String read(String path) => File('${folder.path}/$path').readAsStringSync();

  test('a folder is moved as soon as nobody has it open', () async {
    writeFiles(folder, {'stage/bin/server.exe': 'program'});
    final stage = Directory('${folder.path}/stage');
    final reader = File('${stage.path}/bin/server.exe').openSync();
    // As a virus scanner does, for a moment.
    final closed = Future<void>.delayed(
      const Duration(milliseconds: 200),
      reader.closeSync,
    );
    if (Platform.isWindows) {
      expect(
        () => stage.renameSync('${folder.path}/build'),
        throwsA(isA<FileSystemException>()),
      );
    }
    await moveFolder(stage, '${folder.path}/build');
    await closed;
    expect(read('build/bin/server.exe'), 'program');
    expect(stage.existsSync(), isFalse);
    // Nothing to wait for.
    await expectLater(
      moveFolder(stage, '${folder.path}/other'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('the development client is that of the installed version', () async {
    void install(String text) {
      writeFiles(folder, {
        'cli/lib/src/development/client/dev_client.dart':
            "void main() => print('$text');\n",
      });
      // The date everything in an SDK has.
      File('${folder.path}/cli/lib/src/development/client/dev_client.dart')
          .setLastModifiedSync(DateTime(2000));
    }

    writeFiles(folder, {
      'app/pubspec.yaml': 'name: app\ndependencies:\n  lahg_server: any\n',
      'web/lib/web.dart': '',
      'app/.dart_tool/package_config.json': jsonEncode({
        'configVersion': 2,
        'packages': [
          for (final (name, root) in [('lahg_cli', 'cli'), ('web', 'web')])
            {'name': name, 'rootUri': '../../$root', 'packageUri': 'lib/'},
        ],
      }),
    });
    final project = Project.load('${folder.path}/app');
    install('client-of-1.0.1');
    final script = await buildDevClient(project);
    expect(script.readAsStringSync(), contains('client-of-1.0.1'));

    final marked = '${script.readAsStringSync()}// kept';
    script.writeAsStringSync(marked);
    await buildDevClient(project);
    expect(script.readAsStringSync(), marked);

    install('client-of-1.0.2');
    await buildDevClient(project);
    expect(script.readAsStringSync(), contains('client-of-1.0.2'));
  });

  group('build cache', () {
    late BuildCache cache;
    var builds = 0;
    setUp(() {
      builds = 0;
      cache = BuildCache(Directory('${folder.path}/cache'), keep: 2);
    });

    Future<bool> obtain(Object key, {BuildCache? from, String text = 'x'}) {
      final target = Directory('${folder.path}/out');
      if (target.existsSync()) target.deleteSync(recursive: true);
      return (from ?? cache).obtain('kind', key, target, (target) async {
        builds++;
        writeFiles(target, {'a.txt': text, 'sub/b.txt': '$key'});
      });
    }

    test('gives back exactly what was built for the same key', () async {
      expect(await obtain({'a': 1}), isFalse);
      File('${folder.path}/out/a.txt').deleteSync();
      expect(await obtain({'a': 1}), isTrue);
      expect((read('out/a.txt'), read('out/sub/b.txt')), ('x', '{a: 1}'));
      expect(await obtain({'a': 2}), isFalse);
      expect(builds, 2);
      cache.clear();
      expect(await obtain({'a': 1}), isFalse);
    });

    test('makes a damaged entry again', () async {
      await obtain(1);
      final entry = cache.directory.listSync().single as Directory;
      for (final damage in [
        () => File('${entry.path}/files/a.txt').writeAsStringSync('y'),
        () => File('${entry.path}/files/sub/b.txt').deleteSync(),
        () => File('${entry.path}/entry.json').writeAsStringSync('{'),
        () => File('${entry.path}/entry.json').writeAsStringSync('{}'),
      ]) {
        damage();
        expect(await obtain(1), isFalse);
        expect(read('out/a.txt'), 'x');
        expect(await obtain(1), isTrue);
      }
    });

    test('stores nothing of a build that fails', () async {
      await expectLater(
        cache.obtain('kind', 1, Directory('${folder.path}/out'), (
          target,
        ) async {
          writeFiles(target, {'half.txt': 'x'});
          throw StateError('no');
        }),
        throwsStateError,
      );
      expect(cache.directory.existsSync(), isFalse);
    });

    test('is safe to share between builds at the same time', () async {
      final done = await Future.wait([
        for (var i = 0; i < 6; i++)
          BuildCache(cache.directory).obtain(
            'kind',
            'same',
            Directory('${folder.path}/out$i'),
            (target) async {
              await Future<void>.delayed(const Duration(milliseconds: 20));
              writeFiles(target, {'a.txt': 'same'});
            },
          ),
      ]);
      expect(done, everyElement(isFalse));
      for (var i = 0; i < 6; i++) {
        expect(read('out$i/a.txt'), 'same');
      }
      expect(cache.directory.listSync(), hasLength(1));
    });

    test('forgets what was not used for longest', () async {
      for (var key = 0; key < 4; key++) {
        await obtain(key);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(cache.directory.listSync(), hasLength(2));
      expect(await obtain(3), isTrue);
      expect(await obtain(0), isFalse);
    });

    test('can be left out', () async {
      final off = BuildCache(cache.directory, enabled: false);
      expect(await obtain(1, from: off), isFalse);
      expect(await obtain(1, from: off), isFalse);
      expect((builds, cache.directory.existsSync()), (2, false));
    });
  });

  test('cache keys change with the Dart code of local packages only', () {
    writeFiles(folder, {
      'cache/web-1.1.1/pubspec.yaml': 'name: web',
      'cache/web-1.1.1/lib/web.dart': '1',
      'ui/pubspec.yaml': 'name: ui\ndependencies:\n  web: any\n',
      'ui/lib/ui.dart': '1',
      'app/pubspec.yaml': 'name: app\ndependencies:\n  lahg_server: any\n',
      'app/lib/app.dart': '1',
      'app/.dart_tool/package_config.json': jsonEncode({
        'configVersion': 2,
        'pubCache': '${Directory('${folder.path}/cache').uri}',
        'packages': [
          {
            'name': 'web',
            'rootUri': '${Directory('${folder.path}/cache/web-1.1.1').uri}',
          },
          {'name': 'ui', 'rootUri': '../../ui'},
          {'name': 'app', 'rootUri': '../'},
        ],
      }),
    });
    SourceKeys keys() => SourceKeys(Project.load('${folder.path}/app'));
    String key([Iterable<String>? names]) => jsonEncode(keys().of(names));

    final (before, ui) = (key(), key(['ui']));
    expect(key(), before);
    expect(keys().closureOf('ui'), {'ui', 'web'});
    for (final path in [
      'cache/web-1.1.1/lib/web.dart',
      'app/views/index.lah',
      'app/build/x.dart',
      'app/.dart_tool/lahg/server.dart',
    ]) {
      writeFiles(folder, {path: '2'});
      expect(key(), before, reason: path);
    }
    writeFiles(folder, {'app/lib/app.dart': '2'});
    expect(key(), isNot(before));
    expect(key(['ui']), ui);
    expect(keys().hasLocalHooks, isFalse);
    writeFiles(folder, {'ui/hook/build.dart': 'x'});
    expect(keys().hasLocalHooks, isTrue);
  });

  group('static files', () {
    /// Finishes [files], all public, and returns what became of them.
    (StaticAssets, BuildAssets) finish(
      Map<String, String> files, {
      bool minify = true,
      bool hash = true,
    }) {
      writeFiles(folder, {
        for (final MapEntry(:key, :value) in files.entries) 'app$key': value,
      });
      final static = StaticAssets(folder, minify: minify, hash: hash);
      for (final url in files.keys) {
        static.addPublic(url, 'app$url');
      }
      return (static, static.finish());
    }

    test('get addresses that follow their content', () {
      final files = {
        '/a.svg': '<svg/>',
        '/css/site.css': 'a { background: url(../a.svg) }',
        '/css/main.css':
            '@import "site.css";\nb { background: url("/a.svg?v=1#x") }',
        '/my file.txt': 'x',
        '/LICENSE': 'x',
      };
      final (_, first) = finish(files);
      final (_, again) = finish(files);
      expect(jsonEncode(again), jsonEncode(first));
      final svg = first.files['/a.svg']!.url;
      final site = first.files['/css/site.css']!.url;
      expect(svg, matches(r'^/a\.[0-9a-f]{10}\.svg$'));
      expect(first.files['/LICENSE']!.url, matches(r'^/LICENSE\.\w{10}$'));
      expect(first.files['/my file.txt']!.url, '/my file.txt');
      expect(read('app/css/site.css'), 'a{background:url("..$svg")}');
      expect(
        read('app/css/main.css'),
        '@import "${site.split('/').last}";b{background:url("$svg?v=1#x")}',
      );
      expect(StaticAssets.verify(first, folder), isEmpty);

      // A change reaches everything that refers to it, and nothing else.
      final (_, changed) = finish({...files, '/a.svg': '<svg />'});
      Iterable<String> urls(BuildAssets assets) =>
          assets.files.values.map((asset) => asset.url);
      expect(urls(changed).toSet().intersection(urls(first).toSet()), {
        '/my file.txt',
        first.files['/LICENSE']!.url,
      });
    });

    test('may refer to each other in circles', () {
      final (static, assets) = finish({
        '/a.css': '@import "b.css"; a { color: red }',
        '/b.css': '@import "a.css"; b { color: red }',
      });
      expect(static.warnings, isEmpty);
      expect(assets.files, hasLength(2));
      expect(StaticAssets.verify(assets, folder), isEmpty);
    });

    test('that are missing are reported', () {
      final (static, _) = finish({
        '/a.css':
            'a { background: url(none.png) } '
            'b { background: url(https://x.example/y.png) } '
            'c { background: url(data:image/png;base64,AA) } '
            'd { filter: url(#blur) } e { background: url(//x.example/z) }',
      });
      expect(static.warnings, [
        '/a.css refers to /none.png, which is not there',
      ]);
    });

    test('never take the address of another file', () {
      final (_, plain) = finish({'/a.txt': 'x'});
      final taken = plain.files['/a.txt']!.url;
      final (_, assets) = finish({'/a.txt': 'x', taken: 'mine'});
      final urls = assets.files.values.map((asset) => asset.url).toSet();
      expect(urls, hasLength(2));
      expect(urls, isNot(contains(taken)));
    });

    test('stay as they are when asked to', () {
      const css = 'a { background: url(a.svg) }';
      final (_, assets) = finish(
        {'/a.svg': 'x', '/a.css': css},
        minify: false,
        hash: false,
      );
      expect(assets.manifest.isEmpty, isTrue);
      expect(read('app/a.css'), css);
    });

    test('imported stylesheets become files when they are large', () {
      final rules = [for (var i = 0; i < 400; i++) '.a$i { color: red }'];
      String large(String rule) => '$rule ${rules.join('\n')}';
      BuildAssets build(Map<String, String> files, {bool hash = true}) {
        writeFiles(folder, {
          'app/logo.svg': '<svg/>',
          for (final MapEntry(:key, :value) in files.entries) 'app/$key': value,
        });
        final static = StaticAssets(folder, minify: true, hash: hash)
          ..addPublic('/logo.svg', 'app/logo.svg');
        for (final path in files.keys) {
          static.addImported(path, 'app/$path');
        }
        return static.finish();
      }

      Iterable<String> styles(BuildAssets assets) => [
        for (final path in assets.files.keys)
          if (path.startsWith(BuildAssets.stylesPath))
            path.substring(BuildAssets.stylesPath.length),
      ];

      final assets = build({
        'styles/site.css': large('b { background: url(/logo.svg) }'),
        '.lahg/packages/ui/lib/all.css': large(
          'i { background: url("data:x") }',
        ),
        'styles/small.css': 'b { color: red }',
        // Mean something else in a file of their own.
        'styles/near.css': large('b { background: url(logo.svg) }'),
        'styles/quoted.css': large("b { background: url( './logo.svg') }"),
        'styles/shape.css': large('b { filter: url(#blur) }'),
        'styles/set.css': large('b { background: image-set("a.png" 1x) }'),
        'styles/first.css': large('@import "/x.css";'),
        'styles/my site.css': large(''),
      });
      expect(styles(assets), [
        'styles/site.css',
        '.lahg/packages/ui/lib/all.css',
      ]);
      final site = assets.files['${BuildAssets.stylesPath}styles/site.css']!;
      expect(site.url, matches(r'^/_lahg/site\.[0-9a-f]{10}\.css$'));
      // The content that the server would put into a page.
      expect(
        read(site.file),
        assets.manifest.rewriteCss(read('app/styles/site.css')).trim(),
      );
      expect(read(site.file), contains(assets.files['/logo.svg']!.url));
      expect(StaticAssets.verify(assets, folder), isEmpty);

      // Browsers would ask for an address without a digest with every page.
      expect(styles(build({'a.css': large('')}, hash: false)), isEmpty);
    });

    test('are verified against the list', () {
      final (_, assets) = finish({'/a.txt': 'a', '/b.txt': 'b'});
      writeFiles(folder, {'app/a.txt': 'c', 'lahg.js': 'x("islands.0123.js")'});
      File('${folder.path}/app/b.txt').deleteSync();
      expect(StaticAssets.verify(assets, folder), [
        'app/a.txt is not the file that was built',
        'app/b.txt is missing',
      ]);
      final static = StaticAssets(folder, minify: true, hash: true)
        ..addFinished(
          '/_lahg/runtime.js',
          url: '/_lahg/runtime.1.js',
          file: 'lahg.js',
        );
      expect(
        StaticAssets.verify(static.finish(), folder).single,
        contains('/_lahg/islands.0123.js, which is not part of the build'),
      );
    });
  });

  group('modules', () {
    AppModules modulesOf(Map<String, String> files, [String config = '']) {
      writeFiles(folder, {
        'pubspec.yaml':
            'name: app\ndependencies:\n  lahg_server: any\nlahg:\n'
            '  root: .\n$config',
        'views/index.lah':
            "import Used from '../components/used.lah';\n"
            'function P() { return <p><Used /></p>; }\nexport default P;',
        'components/used.lah':
            'function Used() { return <b />; }\n'
            'function helper() { return <i />; }\nexport default Used;',
        'components/unused.lah': 'export default 1;',
        'bin/server.dart': 'void main() {}',
        ...files,
      });
      final project = Project.load(folder.path);
      return AppModules.of(project, ModuleCheck(project).analyzer);
    }

    List<String> names(Iterable<String> paths) =>
        [for (final path in paths) path.split('/').last]..sort();

    test('nothing uses are left out', () {
      final modules = modulesOf({});
      expect(names(modules.sources.keys), ['index.lah', 'used.lah']);
      expect(names(modules.removedFiles), ['unused.lah']);
      final used = modules.sources.entries.last.value;
      expect(
        modules.sources.entries
            .firstWhere((entry) => entry.key.endsWith('used.lah'))
            .value,
        isNot(contains('helper')),
        reason: used,
      );
    });

    test('stay when Dart code or a page may name them', () {
      for (final files in [
        {'lib/x.dart': "final file = 'components/unused.lah';"},
        {'lib/x.dart': r"String file(String n) => 'components/$n.lah';"},
        {'lib/x.dart': "String file(String n) => 'components/' + n + '.lah';"},
        {'lib/x.dart': 'final runtime = LahgRuntime(root: ".");'},
        {
          'views/routes.lah': "export const routes = [{ path: '/u', file: 'components/unused.lah' }];",
        },
      ]) {
        expect(
          names(modulesOf(files).sources.keys),
          contains('unused.lah'),
          reason: '$files',
        );
        for (final path in files.keys) {
          File('${folder.path}/$path').deleteSync();
        }
      }
      expect(
        names(modulesOf({}, '  treeShaking: false\n').sources.keys),
        contains('unused.lah'),
      );
    });

    test('decide whether the runtime is split', () {
      const island =
          'function C() { const [n] = useState(0); return <b>{n}</b>; }\nexport default C;';
      const action =
          'function F() { return <form data-lahg-post="/x" />; }\nexport default F;';
      expect(modulesOf({}).splitsRuntime, isFalse);
      expect(modulesOf({'views/a.lah': island}).splitsRuntime, isFalse);
      expect(modulesOf({'views/b.lah': action}).splitsRuntime, isTrue);
      File('${folder.path}/views/b.lah').deleteSync();
      expect(
        modulesOf({
          'views/a.lah': island.replaceFirst(
            '<b>',
            '<b data-lahg-hydrate="visibility">',
          ),
        }).splitsRuntime,
        isTrue,
      );
    });

    test('that load a missing file are reported with the place', () {
      final modules = modulesOf({
        'public/there.png': 'x',
        'lib/x.dart': "final route = '/made.png';",
        'views/a.lah':
            'function A() {\n  return <div><img src="/there.png" />\n'
            '    <img src="/gone.png?v=1" /><img src="/made.png" />\n'
            '    <a href="/also-gone.png">x</a><img src={"/x.png"} /></div>;\n}\n'
            'export default A;',
      });
      expect(modules.warnings, ['views/a.lah:3: /gone.png is not there']);
    });
  });
}
