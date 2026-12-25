// The runtime as `lahg build` compiles it.
@TestOn('vm')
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
}
