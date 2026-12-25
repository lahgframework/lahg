library;

import 'package:lahg_cli/src/config/project_config.dart';
import 'package:lahg_core/lahg_core.dart' show ConfigurationError;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

ProjectConfig parse(String yaml) => ProjectConfig.parse(loadYaml(yaml));

Matcher refuses(String reason) => throwsA(
  isA<ConfigurationError>().having(
    (e) => e.message,
    'message',
    contains(reason),
  ),
);

void main() {
  test('everything has a default', () {
    final config = ProjectConfig.parse(null);
    expect(config.entry, 'bin/server.dart');
    expect(config.root, '.');
    expect(config.views, 'views');
    expect(config.public, 'public');
    expect(config.output, 'build');
    expect(config.host, isNull);
    expect(config.port, isNull);
    expect(config.strict, isFalse);
    expect(config.watch, isEmpty);
    expect([
      config.minify,
      config.treeShaking,
      config.codeSplitting,
      config.assetHashing,
      config.compilationCache,
    ], everyElement(isTrue));
    expect(config.sourceMaps, isFalse);
    expect(config.declared, isEmpty);
  });

  test('every setting is read', () {
    final config = parse(r'''
entry: bin\main.dart
root: ./web/
views: pages
public: static
host: 0.0.0.0
port: 3000
output: dist
strict: true
watch: [../shared]
minify: false
treeShaking: false
codeSplitting: false
assetHashing: false
compilationCache: false
sourceMaps: true
''');
    expect(config.entry, 'bin/main.dart');
    expect(config.root, 'web');
    expect(config.views, 'pages');
    expect(config.public, 'static');
    expect(config.host, '0.0.0.0');
    expect(config.port, 3000);
    expect(config.output, 'dist');
    expect(config.strict, isTrue);
    expect(config.watch, ['../shared']);
    expect([
      config.minify,
      config.treeShaking,
      config.codeSplitting,
      config.assetHashing,
      config.compilationCache,
    ], everyElement(isFalse));
    expect(config.sourceMaps, isTrue);
    expect(config.declared, hasLength(15));
  });

  test('what is wrong is named', () {
    expect(() => parse('- a'), refuses('must be a map'));
    expect(() => parse('ports: 1'), refuses('unknown setting "ports"'));
    expect(() => parse('port: 65536'), refuses('port must be a number'));
    expect(() => parse('host: 1'), refuses('host must be'));
    expect(() => parse('strict: 1'), refuses('strict must be'));
    expect(() => parse('watch: lib'), refuses('watch must be a list'));
    expect(() => parse('entry: bin/server'), refuses('must be a Dart file'));
    expect(() => parse('views: ../x'), refuses('must stay inside'));
    expect(() => parse('public: /srv'), refuses('must stay inside'));
    expect(() => parse(r'output: C:\out'), refuses('must stay inside'));
    expect(() => parse('views: 1'), refuses('views must be a path'));
  });

  test('the output folder may not hold or be inside the source', () {
    for (final output in ['.', 'lib', 'bin', 'views', 'public/x', 'test']) {
      expect(() => parse('output: $output'), refuses('the output folder'));
    }
    expect(() => parse('root: web\noutput: web'), refuses('the output folder'));
    expect(parse('output: out/web').output, 'out/web');
  });

  test('the environment wins over the file, flags over both', () {
    final config = parse(
      'port: 1\nhost: a',
    ).withEnvironment(const {'LAHG_PORT': '2', 'LAHG_COMPILER_STRICT': 'true'});
    expect(config.port, 2);
    expect(config.host, 'a');
    expect(config.strict, isTrue);
    expect(config.copyWith(port: 3).port, 3);
    expect(config.copyWith().port, 2);
    expect(
      () => const ProjectConfig().withEnvironment(const {'LAHG_PORT': 'x'}),
      throwsA(isA<ConfigurationError>()),
    );
  });
}
