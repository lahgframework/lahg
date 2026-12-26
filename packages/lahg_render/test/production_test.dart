// The runtime as `lahg build` compiles it.
@TestOn('vm')
@Timeout(Duration(minutes: 3)) // it compiles, some tests twice
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_render/lahg_render.dart';
import 'package:test/test.dart';

String _digest(List<int> bytes) =>
    bytes.fold(7, (hash, byte) => (hash * 31 + byte) & 0xffffff).toString();

void main() {
  final folder = Directory.systemTemp.createTempSync('lahg_runtime_');
  tearDownAll(() => folder.deleteSync(recursive: true));

  Future<(Directory, ProductionRuntime)> build(
    String name, {
    bool split = true,
    bool minify = true,
    bool sourceMaps = false,
  }) async {
    final directory = Directory('${folder.path}/$name');
    return (
      directory,
      await ClientRuntime().buildForProduction(
        directory,
        split: split,
        minify: minify,
        sourceMaps: sourceMaps,
        digest: _digest,
      ),
    );
  }

  List<String> files(Directory directory) =>
      [for (final file in directory.listSync()) file.uri.pathSegments.last]
        ..sort();

  test('two scripts, one naming the other by its content', () async {
    final results = await Future.wait([build('a'), build('b')]);
    final (directory, runtime) = results.first;
    expect(files(directory), ['islands.js', 'lahg.js']);
    final main = runtime.main.file.readAsStringSync();
    final islands = runtime.islands!;
    expect(main, contains('"${islands.url}"'));
    expect(main, isNot(contains('.part.js')));
    expect(main, isNot(contains('sourceMappingURL')));
    expect(
      islands.url,
      'islands.${_digest(islands.file.readAsBytesSync())}.js',
    );
    expect(
      runtime.main.url,
      'runtime.${_digest(runtime.main.file.readAsBytesSync())}.js',
    );
    // The same source gives the same bytes.
    expect(results.last.$2.main.url, runtime.main.url);
    expect(results.last.$2.islands!.url, islands.url);
  });

  test('one script, readable, with a map that names no folder', () async {
    final (directory, runtime) = await build(
      'c',
      split: false,
      minify: false,
      sourceMaps: true,
    );
    expect(files(directory), ['lahg.js', 'lahg.js.map']);
    expect(runtime.islands, isNull);
    final script = runtime.main.file.readAsStringSync();
    expect(script, endsWith('//# sourceMappingURL=${runtime.main.url}.map\n'));
    expect(script, contains('_hypermediaEvent'));
    final map = jsonDecode(runtime.main.sourceMap!.readAsStringSync()) as Map;
    expect(map['file'], runtime.main.url);
    final sources = (map['sources'] as List).cast<String>();
    expect(sources, contains('package:lahg_render/lib/src/browser/page.dart'));
    expect(sources, everyElement(isNot(contains('..'))));
    expect(sources, everyElement(matches('^(package:|org-dartlang-sdk:)')));
  });

  test('the script is there complete or not at all', () async {
    final output = File('${folder.path}/shared/lahg.js');
    ClientRuntime runtime() => ClientRuntime(output: output);
    // Two servers that start together, and a browser that keeps asking.
    var done = false;
    final builds = Future.wait([
      runtime().build(force: true),
      runtime().build(force: true),
    ]).whenComplete(() => done = true);
    final sizes = <int>{};
    while (!done) {
      try {
        sizes.add(output.readAsBytesSync().length);
      } on FileSystemException {
        // Not there yet, or being replaced.
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    final results = await builds;
    expect(results.map((result) => result.bytes).toSet(), hasLength(1));
    expect(sizes.difference({results.first.bytes}), isEmpty);
    expect(files(output.parent), ['lahg.js', 'lahg.js.deps', 'lahg.js.map']);
  });

  test('another version makes the script stale, whatever its date', () async {
    // What an SDK archive contains has one old date in all versions.
    final old = DateTime(2000);
    void write(String path, String text) => File('${folder.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text)
      ..setLastModifiedSync(old);
    void sdk(String name, {required String render, required String core}) {
      write('$name/lahg_render/pubspec.yaml', 'name: lahg_render\n');
      write('$name/lahg_render/bin/runtime.dart', render);
      write('$name/lahg_core/lib/core.dart', core);
    }

    const render =
        "import 'package:lahg_core/core.dart';\n"
        "void main() => print('1 \$core');\n";
    const core = "const core = 'a';\n";
    sdk('sdk1', render: render, core: core);
    sdk('sdk2', render: render.replaceFirst('1', '2'), core: core);
    sdk('sdk3', render: render, core: core.replaceFirst('a', 'b'));

    final packages = File('${folder.path}/app/package_config.json');
    ClientRuntime using(String render, String core, {bool more = false}) {
      packages
        ..createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode({
            'configVersion': 2,
            'packages': [
              for (final (name, root) in [
                ('lahg_render', '../$render/lahg_render'),
                ('lahg_core', '../$core/lahg_core/'),
                if (more) ('other', '../other'),
              ])
                {'name': name, 'rootUri': root, 'packageUri': 'lib/'},
            ],
          }),
        );
      return ClientRuntime(
        packageRoot: Directory('${folder.path}/$render/lahg_render'),
        packages: packages,
        output: File('${folder.path}/app/lahg.js'),
      );
    }

    expect((await using('sdk1', 'sdk1').build()).built, isTrue);
    expect(using('sdk1', 'sdk1').isStale, isFalse);
    expect(using('sdk1', 'sdk1', more: true).isStale, isFalse);
    expect(using('sdk2', 'sdk2').isStale, isTrue);
    expect(using('sdk1', 'sdk3').isStale, isTrue);

    // Unpacked over the old one.
    sdk('sdk1', render: render, core: core.replaceFirst('a', 'c'));
    expect(using('sdk1', 'sdk1').isStale, isTrue);
    sdk('sdk1', render: render, core: core);
    expect(using('sdk1', 'sdk1').isStale, isFalse);

    // A script that is not the one described next to it.
    final script = using('sdk1', 'sdk1').artifact;
    final built = script.lastModifiedSync();
    script
      ..writeAsStringSync('old')
      ..setLastModifiedSync(built);
    expect(using('sdk1', 'sdk1').isStale, isTrue);
  });

  test('a failed compilation leaves what was there', () async {
    final folder = Directory.systemTemp.createTempSync('lahg_broken_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final output = File('${folder.path}/out/app.js')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    final entry = File('${folder.path}/app.dart')
      ..writeAsStringSync('void main() { nope(); }');
    await expectLater(
      ClientRuntime.compileForBrowser(entry, output: output),
      throwsA(isA<LahgClientException>()),
    );
    expect(output.readAsStringSync(), 'old');
    expect(files(output.parent), ['app.js']);
  });
}
