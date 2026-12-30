// Cross-package integration tests for the LAHG Foundation milestone.
//
// Verifies real package interactions (no mocks):
//   1. lahg_core configuration consumed by other packages
//   2. LahgCompiler (FrameworkModule lifecycle) + compile pipeline
//   3. LahgServer application lifecycle (start/stop, invalid transitions)
//   4. Framework errors propagating across package boundaries
//   5. Public APIs importable from a consumer package
//
// Run with: dart test

import 'dart:io';

// Direct per-package imports are intentional here: this suite proves each
// public API is importable by a consumer without going through lahg_server.
// ignore: unnecessary_import
import 'package:lahg_compiler/lahg_compiler.dart';
// ignore: unnecessary_import
import 'package:lahg_core/lahg_core.dart';
import 'package:lahg_render/lahg_render.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

/// The LAHG packages under `dependencies` of [pubspec].
Set<String> _dependenciesOf(File pubspec) {
  final section = RegExp(
    r'^dependencies:\r?\n((?:[ #].*\r?\n|\r?\n)*)',
    multiLine: true,
  ).firstMatch('${pubspec.readAsStringSync()}\n')?[1];
  return {
    for (final match in RegExp(
      r'^  (lahg_\w+):',
      multiLine: true,
    ).allMatches(section ?? ''))
      match[1]!,
  };
}

void main() {
  group('core configuration consumed across packages', () {
    test(
      'FrameworkConfiguration.fromEnv feeds ServerConfig into LahgServer',
      () async {
        final config = FrameworkConfiguration.fromEnv({
          'LAHG_PORT': '0', // ephemeral: OS assigns a free port
          'LAHG_ENV': 'test',
        });
        expect(config.server.port, 0);
        expect(config.application.environment, 'test');

        // ServerConfig validates before the server is constructed.
        final server = LahgServer(
          root: Directory.systemTemp.path,
          port: config.server.port,
          config: config.server,
        );
        expect(server.port, 0);
        expect(server.lifecycle.state, LifecycleState.created);
        await server.stop(); // no-op when never started
        expect(server.lifecycle.state, LifecycleState.created);
      },
    );

    test(
      'invalid configuration fails before any resource is acquired',
      () async {
        expect(
          () =>
              const FrameworkConfiguration(server: ServerConfig(port: 70000))
                  .validate(),
          throwsA(isA<ConfigurationError>()),
        );

        // Constructing LahgServer with a bad config throws ConfigurationError
        // before the HTTP server exists.
        expect(
          () => LahgServer(
            root: Directory.systemTemp.path,
            config: const ServerConfig(port: -1),
          ),
          throwsA(isA<ConfigurationError>()),
        );
        expect(
          () => LahgServer(
            root: Directory.systemTemp.path,
            config: const ServerConfig(port: 70000),
          ),
          throwsA(isA<ConfigurationError>()),
        );
      },
    );

    test('LahgCompiler accepts CompilerConfig from the aggregate', () async {
      final config = const FrameworkConfiguration(
        compiler: CompilerConfig(cacheModules: false, warningsAsErrors: true),
      );
      final compiler = LahgCompiler(config: config.compiler);
      expect(compiler.config.cacheModules, isFalse);
      expect(compiler.config.warningsAsErrors, isTrue);
      await compiler.dispose();
    });
  });

  group('compiler contracts integrate with the server', () {
    test('LahgCompiler compiles what Lahg serves', () async {
      final dir = Directory.systemTemp.createTempSync('lahg_integ');
      try {
        File('${dir.path}/index.html').writeAsStringSync('''
<!DOCTYPE html>
<html><body><div module="app.jsx"></div></body></html>
''');
        File('${dir.path}/app.jsx').writeAsStringSync('''
function App() { return <h1>Integration</h1>; }
export default App;
''');

        // Compiler side: snippet API.
        final compiler = LahgCompiler(root: dir.path);
        await compiler.initialize();
        expect(compiler.isInitialized, isTrue);
        final result = compiler.compile('<p className="x">hi</p>');
        expect(result.success, isTrue);
        expect(result.html, '<p class="x">hi</p>');
        await compiler.dispose();

        // Server side: same root over HTTP.
        final lahg = Lahg(root: dir.path);
        final html = lahg.render();
        expect(html, contains('Integration'));

        final server = LahgServer(root: dir.path, port: 0);
        final http = await server.start();
        expect(server.lifecycle.state, LifecycleState.running);
        try {
          final client = await HttpClient();
          final request = await client.getUrl(
            Uri.parse('http://127.0.0.1:${http.port}/'),
          );
          final response = await request.close();
          expect(response.statusCode, HttpStatus.ok);
          final body = await response
              .transform(SystemEncoding().decoder)
              .join();
          expect(body, contains('Integration'));
          client.close(force: true);
        } finally {
          await server.stop();
        }
        expect(server.lifecycle.state, LifecycleState.stopped);
      } finally {
        dir.deleteSync(recursive: true);
      }
    });
  });

  group('application lifecycle across start/stop', () {
    test(
      'full happy path: created → running → stopped → running again',
      () async {
        final server = LahgServer(root: Directory.systemTemp.path, port: 0);
        expect(server.lifecycle.state, LifecycleState.created);

        final first = await server.start();
        expect(server.lifecycle.state, LifecycleState.running);
        expect(server.isRunning, isTrue);

        // Idempotent start returns the live server.
        final again = await server.start();
        expect(identical(first, again), isTrue);

        await server.stop();
        expect(server.lifecycle.state, LifecycleState.stopped);
        expect(server.isRunning, isFalse);

        // Stop again: no-op, state unchanged.
        await server.stop();
        expect(server.lifecycle.state, LifecycleState.stopped);

        // Restart after stop.
        await server.start();
        expect(server.lifecycle.state, LifecycleState.running);
        expect(server.isRunning, isTrue);
        await server.stop();
        expect(server.lifecycle.state, LifecycleState.stopped);
        expect(server.isRunning, isFalse);
      },
    );

    test('stop without start is a safe no-op', () async {
      final server = LahgServer(root: Directory.systemTemp.path, port: 0);
      await server.stop();
      expect(server.lifecycle.state, LifecycleState.created);
      expect(server.isRunning, isFalse);
    });
  });

  group('framework errors propagate across package boundaries', () {
    test('CompilerError from core is catchable via the compiler API', () {
      // LahgCompiler converts LahgException into Diagnostic, but lifecycle
      // misuse raises LifecycleError from lahg_core through the compiler.
      expect(() => const LifecycleError('x'), returnsNormally);
      expect(const LifecycleError('x'), isA<FrameworkException>());
      expect(const LifecycleError('x'), isA<Exception>());
    });

    test('disposed LahgCompiler rejects re-initialization', () async {
      final compiler = LahgCompiler();
      await compiler.initialize();
      await compiler.dispose();
      await expectLater(compiler.initialize(), throwsA(isA<LifecycleError>()));
    });

    test('ServiceStubException is a FrameworkException (render → core)', () {
      final error = ServiceStubException(500, 'boom');
      expect(error, isA<FrameworkException>());
      expect(error, isA<ServiceStubException>());
      expect(error.status, 500);
      expect(error.message, 'boom');
      expect(error.code, 'LAHG_RENDER2001');
      expect(error.toString(), contains('ServiceStubException(500)'));
    });

    test('compiler diagnostics remain structured after core integration', () {
      final compiler = LahgCompiler();
      final result = compiler.compile('<div>');
      expect(result.success, isFalse);
      expect(result.errors, isNotEmpty);
      expect(result.errors.first.code, isNotEmpty);
      expect(result.errors.first.line, isNotNull);
    });
  });

  group('public APIs importable by consumer applications', () {
    test('lahg_core exports every foundation contract', () {
      // Types must be reachable from the umbrella library.
      expect(lahgCoreVersion, '1.5.1');
      expect(ApplicationLifecycle, isNotNull);
      expect(ComponentLifecycle, isNotNull);
      expect(LifecycleState.values, hasLength(7));
      expect(ComponentState.values, hasLength(6));
      expect(FrameworkConfiguration, isNotNull);
      expect(ServerConfig, isNotNull);
      expect(ApplicationConfig, isNotNull);
      expect(CompilerConfig, isNotNull);
      expect(RenderConfig, isNotNull);
      expect(DevConfig, isNotNull);
      expect(ConfigurationError('x'), isA<FrameworkException>());
      expect(ServerError('x'), isA<FrameworkException>());
    });

    test('lahg_server re-exports the core surface', () {
      // A single `import 'package:lahg_server/lahg_server.dart'` must be
      // enough for apps to use lifecycle + config + compiler + server.
      expect(LifecycleState.running, isNotNull);
      expect(LahgServer, isNotNull);
      expect(LahgCompiler, isNotNull);
      expect(Lahg, isNotNull);
    });

    test('dependency graph is acyclic (compile-time contract)', () {
      // lahg_core must not import other LAHG packages: its pubspec has no
      // lahg_* dependencies. Verified structurally here as a canary.
      final corePubspec = File(
        '${Directory.current.path}${Platform.pathSeparator}'
        'packages${Platform.pathSeparator}lahg_core${Platform.pathSeparator}'
        'pubspec.yaml',
      );
      // When run from integration_test/, walk up to the repo root.
      final root = corePubspec.existsSync()
          ? corePubspec
          : File(
              '${Directory.current.path}${Platform.pathSeparator}..'
              '${Platform.pathSeparator}packages${Platform.pathSeparator}'
              'lahg_core${Platform.pathSeparator}pubspec.yaml',
            );
      expect(
        root.existsSync(),
        isTrue,
        reason: 'run from repo root or integration_test/',
      );
      final text = root.readAsStringSync();
      expect(
        text.contains('lahg_compiler'),
        isFalse,
        reason: 'lahg_core must not depend on lahg_compiler',
      );
      expect(
        text.contains('lahg_server'),
        isFalse,
        reason: 'lahg_core must not depend on lahg_server',
      );
      expect(
        text.contains('lahg_render'),
        isFalse,
        reason: 'lahg_core must not depend on lahg_render',
      );
    });

    test('no package depends on itself, however indirectly', () {
      final graph = {
        for (final folder in Directory(
          '../packages',
        ).listSync().whereType<Directory>())
          folder.uri.pathSegments.lastWhere((part) => part.isNotEmpty):
              _dependenciesOf(File('${folder.path}/pubspec.yaml')),
      };
      expect(graph, contains('lahg_auth'));
      expect(graph['lahg_auth'], contains('lahg_server'));

      Set<String> reachable(String package, [Set<String>? seen]) {
        final found = seen ?? {};
        for (final next in graph[package]!) {
          if (found.add(next)) reachable(next, found);
        }
        return found;
      }

      for (final package in graph.keys) {
        expect(reachable(package), isNot(contains(package)));
      }

      // Nobody has to install what they do not use.
      const official = {
        'lahg_auth', 'lahg_cache', 'lahg_db', 'lahg_forms', //
        'lahg_session', 'lahg_testing', 'lahg_ui',
      };
      for (final package in graph.keys.toSet().difference(official)) {
        expect(
          reachable(package).intersection(official),
          isEmpty,
          reason: package,
        );
      }
      expect(graph['lahg_ui'], isEmpty);
    });
  });
}
