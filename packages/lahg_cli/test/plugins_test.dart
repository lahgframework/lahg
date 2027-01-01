/// Plugins of an application in `lahg build`, `analyze` and `dev`.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:test/test.dart';

import 'support.dart';

const _plugins = r'''
import 'dart:async';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

PluginRegistry createPlugins() =>
    PluginRegistry(environment: Platform.environment)
      ..register(Everything())
      ..register(Guard());

/// Compiler and build plugin.
class Everything extends LahgPlugin with CompilerPlugin, BuildPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'test.everything',
    version: '1.0.0',
    description: 'Uses every hook.',
  );

  @override
  void initialize(PluginContext context) {
    print('initialized');
    // Must not keep the tool from ending.
    Timer.periodic(const Duration(hours: 1), (_) {});
  }

  @override
  void dispose() => print('disposed');

  @override
  void transformSource(SourceEditor source) => source.replaceAll(
    RegExp(r'@shout\((\w+)\)'),
    (match) => '<Shout text="${match[1]!}" />',
  );

  @override
  List<Statement> transformModule(ParsedModule module) =>
      _Titles().statements(module.statements);

  @override
  Iterable<Diagnostic> check(ParsedModule module) sync* {
    for (final statement in module.statements) {
      if (statement case FunctionDeclaration(name: 'Bad')) {
        yield Diagnostic(
          code: 'TEST1',
          message: 'no component may be called Bad',
          severity: DiagnosticSeverity.error,
          span: statement.span,
          file: module.path,
        );
      }
    }
  }

  @override
  String transformStylesheet(String css, String path) =>
      '$css\n.from-plugin { color: teal }\n';

  @override
  void beforeBuild(BuildContext build) =>
      File('${build.directory}/public/before.txt').writeAsStringSync('before');

  @override
  Future<List<int>?> processFile(StaticFile file, BuildContext build) async =>
      file.url.endsWith('.svg')
      ? '<!-- processed -->${file.text}'.codeUnits
      : null;

  @override
  void finishFiles(StaticFiles files, BuildContext build) {
    files
      ..writeText(/*file*/ '/seo/robots.txt', files.urls.join(' '))
      ..remove('/before.txt');
  }

  @override
  void afterBuild(BuildSummary summary, BuildContext build) => File(
    '${build.directory}/after.txt',
  ).writeAsStringSync('${summary.pages} ${summary.addresses['/seo/robots.txt']}');
}

/// Calls `hidden()` where a page says `visible()`.
class _Titles extends AstRewriter {
  List<Statement> statements(List<Statement> all) => [
    for (final one in all) statement(one),
  ];

  @override
  Expression expression(Expression node) =>
      node is IdentifierExpression && node.name == 'visible'
      ? IdentifierExpression('hidden', span: node.span)
      : super.expression(node);
}

/// Server plugin whose key only exists where the application runs.
class Guard extends LahgPlugin with ServerPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'test.guard',
    version: '1.0.0',
    description: 'Needs a key.',
  );

  @override
  PluginConfigSchema get configSchema => const PluginConfigSchema({
    'key': PluginSetting.secret(required: true, env: 'GUARD_KEY'),
  });

  @override
  void initialize(PluginContext context) => print('guard started');

  @override
  void install(ServerExtensions server) => server
    ..onResponse(
      (request) => request.response.headers.set('X-Guard', 'on'),
    );
}
''';

/// In braces, where `@` is an error to everyone but the plugin: between tags it
/// would be text.
const _home = '''
import Layout from '../components/layout.lah';
import Shout from '../components/shout.lah';

const hidden = () => 'called by the plugin';
const visible = () => 'called by the text';

function Home() {
  return (
    <Layout title="app">
      <img src="/favicon.svg" alt="" />
      {@shout(hello)}
      <p>{visible()}</p>
    </Layout>
  );
}

export default Home;
''';

const _shout = '''
function Shout({ text }) {
  return <b>{text.toUpperCase()}!</b>;
}

export default Shout;
''';

Future<Directory> _project() async {
  final project = await createProject('ssr');
  void change(String path, String from, String to) {
    final file = File('${project.path}/$path');
    expect(file.readAsStringSync(), contains(from));
    file.writeAsStringSync(file.readAsStringSync().replaceFirst(from, to));
  }

  change('pubspec.yaml', 'lahg:\n', 'lahg:\n  plugins: lib/plugins.dart\n');
  change('lib/app.dart', "import 'posts.dart';", '''
import 'plugins.dart';
import 'posts.dart';''');
  change('lib/app.dart', 'data: _dataFor,', '''
data: _dataFor,
  plugins: createPlugins(),''');
  writeFiles(project, {
    'lib/plugins.dart': _plugins,
    'views/home.lah': _home,
    'components/shout.lah': _shout,
  });
  return project;
}

void main() {
  test('take part in a build, which then needs them no more', () async {
    final project = await _project();
    final (code, text) = await lahg(project, ['build']);
    expect(code, ExitCode.success, reason: text);
    // What the server alone needs was not started, and its key not missed.
    expect(text, isNot(contains('guard started')));
    expect('initialized'.allMatches(text), hasLength(1));
    expect('disposed'.allMatches(text), hasLength(1));

    final build = '${project.path}/build';
    String read(String path) => File('$build/$path').readAsStringSync();
    final manifest = jsonDecode(read('lahg.json')) as Map;
    expect(manifest['pluginsApplied'], isTrue);
    final page = read('app/views/home.lah');
    expect(page, contains('<Shout text="hello" />'));
    // Used by the changed tree only, and kept for it.
    expect(page, contains('hidden'));
    expect(read('app/public/favicon.svg'), startsWith('<!-- processed -->'));
    expect(read('app/public/seo/robots.txt'), '/before.txt /favicon.svg');
    expect(File('$build/app/public/before.txt').existsSync(), isFalse);
    final assets = (jsonDecode(read('assets.json')) as Map)['files'] as Map;
    final robots = (assets['/seo/robots.txt'] as Map)['url'] as String;
    expect(robots, isNot('/seo/robots.txt'));
    expect(File('${project.path}/after.txt').readAsStringSync(), '3 $robots');

    // Without the key it says what is missing.
    final (failed, why) = await lahg(project, ['start', '--port', '0']);
    expect(failed, isNot(ExitCode.success));
    expect(why, allOf(contains('test.guard'), contains('GUARD_KEY')));

    final server = await Process.start(
      '$build/${manifest['executable']}',
      const [],
      environment: {'GUARD_KEY': 'k', 'LAHG_PORT': '0', 'LAHG_SUPERVISED': '1'},
    );
    final lines = server.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
    server.stderr.transform(utf8.decoder).listen(stderr.write);
    final url = addressIn(await lines.firstWhere((l) => l.contains('http://')));
    final reply = await get(url);
    expect(reply.body, contains('<b>HELLO!</b>'));
    expect(reply.body, contains('called by the plugin'));
    expect('from-plugin'.allMatches(reply.body), hasLength(1));
    expect(reply.headers.value('x-guard'), 'on');
    expect((await get('$url$robots')).status, 200);
    await server.stdin.close();
    expect(await server.exitCode, 0);
  });

  group('that fail leave the previous build alone:', () {
    late Directory project;
    setUpAll(() async {
      project = await _project();
      writeFiles(project, {
        'build/lahg.json': '{}',
        'build/marker.txt': 'previous',
      });
    });

    void fails(String how, String from, String to, Matcher report) =>
        test(how, () async {
          expect(_plugins, contains(from));
          writeFiles(project, {
            'lib/plugins.dart': _plugins.replaceFirst(from, to),
          });
          final (code, text) = await lahg(project, ['build']);
          expect(code, ExitCode.compilation, reason: text);
          expect(text, report);
          expect(File('${project.path}/build/marker.txt').existsSync(), isTrue);
          expect(
            Directory('${project.path}/.dart_tool/lahg')
                .listSync()
                .where((entry) => entry.path.contains('build-')),
            isEmpty,
          );
        });

    fails(
      'when they start',
      "print('initialized');",
      "throw StateError('no licence');",
      allOf(
        contains('LAHG_PLUGIN1006'),
        contains('"test.everything" failed to initialize'),
        contains('no licence'),
      ),
    );
    fails(
      'because they do not compile',
      "print('disposed')",
      'print(1 +)',
      allOf(contains('lib/plugins.dart'), contains('do not compile')),
    );
    fails(
      'with a file nobody could get',
      "/*file*/ '/seo/robots.txt'",
      "'/secret.lah'",
      contains('/secret.lah, which the server would not serve'),
    );
    fails(
      'with a file outside of the build',
      "/*file*/ '/seo/robots.txt'",
      "'/../../escaped.txt'",
      contains('must be the address of a file'),
    );
    // Text that was fine before is the fault of the plugin.
    fails(
      'with a component that is no longer valid',
      r'@shout\((\w+)\)',
      '<(b)>{',
      allOf(
        contains('components/shout.lah is no longer valid after'),
        contains('LAHG_PLUGIN1009'),
      ),
    );
  });

  test('see modules in "lahg analyze", placed in the original', () async {
    final project = await _project();
    var (code, text) = await lahg(project, ['analyze']);
    expect(code, ExitCode.success, reason: text);
    expect(text, contains('no problems'));

    writeFiles(project, {
      'views/bad.lah':
          '@shout(a) function Bad() { return <p>x</p>; }\n'
          'export default Bad;\n',
      'views/typo.lah':
          'function T() { return <p>@shout(a)</p>; }\n'
          "const a = '@shout(b)'; import { none } from './home.lah';\n"
          'export default T;\n',
    });
    (code, text) = await lahg(project, ['analyze', '--json']);
    expect(code, ExitCode.compilation);
    final found = [
      for (final line in text.split('\n'))
        if (line.startsWith('['))
          for (final problem in jsonDecode(line) as List)
            if ((problem as Map)['kind'] != 'warning')
              '${problem['code']} ${problem['file']}:${problem['line']}:'
                  '${problem['column']}',
    ];
    expect(found, contains('LAHG1015 views/typo.lah:2:33'));
  });

  test('change pages in "lahg dev", and restart with their code', () async {
    final project = await _project();
    final dev = Command(project, ['dev', '--port', '0']);
    addTearDown(dev.interrupt);
    final environment = Platform.environment['GUARD_KEY'];
    expect(environment, isNull);
    // The application lacks its key here: that is a problem to show, and the
    // tool goes on.
    await dev.says('GUARD_KEY');

    writeFiles(project, {
      'lib/plugins.dart': _plugins
          .replaceFirst('required: true, ', '')
          .replaceFirst('toUpperCase', 'toLowerCase'),
    });
    final url = addressIn(await dev.says('serving'));
    expect((await get(url)).body, contains('<b>HELLO!</b>'));

    // A module with a syntax only the plugin knows is no problem …
    var from = dev.lines.length;
    writeFiles(project, {
      'views/home.lah': _home.replaceFirst('@shout(hello)', '@shout(world)'),
    });
    await dev.says('reloaded', from: from);
    expect((await get(url)).body, contains('<b>WORLD!</b>'));

    // … until the plugin does not know it any more.
    from = dev.lines.length;
    writeFiles(project, {
      'lib/plugins.dart': _plugins
          .replaceFirst('required: true, ', '')
          .replaceFirst('@shout', '@whisper'),
    });
    await dev.says('views/home.lah', from: from);
    from = dev.lines.length;
    writeFiles(project, {
      'lib/plugins.dart': _plugins.replaceFirst('required: true, ', ''),
    });
    await dev.says('all problems are fixed', from: from);
    expect(await dev.interrupt(), ExitCode.success);
  });
}
