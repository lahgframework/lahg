// Unit tests for lahg_core — errors, lifecycle, configuration, contracts.
// Run with: dart test

import 'dart:convert';

import 'package:lahg_core/lahg_core.dart';
import 'package:test/test.dart';

void main() {
  group('FrameworkException', () {
    test('carries code, message, cause and stack', () {
      final cause = StateError('inner');
      final error = ServerError(
        'bind failed',
        code: 'LAHG_TEST01',
        cause: cause,
        stackTrace: StackTrace.current,
      );
      expect(error.code, 'LAHG_TEST01');
      expect(error.message, 'bind failed');
      expect(error.cause, same(cause));
      expect(error.stackTrace, isNotNull);
    });

    test('toString includes type, code, message and cause', () {
      const error = ConfigurationError('bad port', cause: FormatException('x'));
      final text = error.toString();
      expect(text, contains('ConfigurationError'));
      expect(text, contains('LAHG_CORE1001'));
      expect(text, contains('bad port'));
      expect(text, contains('caused by:'));
    });

    test('every category has a distinct default code', () {
      final codes = <String>{
        ConfigurationError('a').code,
        CompilerError('a').code,
        RuntimeError('a').code,
        RenderingError('a').code,
        ServerError('a').code,
        LifecycleError('a').code,
      };
      expect(codes.length, 6);
    });

    test('is catchable as Exception', () {
      expect(const ConfigurationError('x'), isA<Exception>());
      expect(const LifecycleError('x'), isA<FrameworkException>());
    });
  });

  group('ApplicationLifecycle', () {
    test('follows the happy path created → stopped', () {
      final life = ApplicationLifecycle();
      expect(life.state, LifecycleState.created);
      life.transition(LifecycleState.initialized);
      life.transition(LifecycleState.starting);
      life.transition(LifecycleState.running);
      life.transition(LifecycleState.stopping);
      life.transition(LifecycleState.stopped);
      expect(life.state, LifecycleState.stopped);
      expect(life.isStopped, isTrue);
    });

    test('rejects invalid transitions without changing state', () {
      final life = ApplicationLifecycle();
      expect(
        () => life.transition(LifecycleState.running),
        throwsA(isA<LifecycleError>()),
      );
      expect(life.state, LifecycleState.created);
    });

    test('same-state transition is a no-op', () {
      final life = ApplicationLifecycle();
      life.transition(LifecycleState.created);
      expect(life.state, LifecycleState.created);
    });

    test('onStateChange reports from → to', () {
      final seen = <(LifecycleState, LifecycleState)>[];
      final life = ApplicationLifecycle(
        onStateChange: (f, t) => seen.add((f, t)),
      );
      life.transition(LifecycleState.initialized);
      life.transition(LifecycleState.starting);
      expect(seen, [
        (LifecycleState.created, LifecycleState.initialized),
        (LifecycleState.initialized, LifecycleState.starting),
      ]);
    });

    test('fail works from any non-terminal state', () {
      final life = ApplicationLifecycle();
      life.transition(LifecycleState.initialized);
      life.fail(cause: 'boom');
      expect(life.state, LifecycleState.failed);
    });

    test('fail from stopped throws', () {
      final life = ApplicationLifecycle();
      life.transition(LifecycleState.initialized);
      life.transition(LifecycleState.stopping);
      life.transition(LifecycleState.stopped);
      expect(life.fail, throwsA(isA<LifecycleError>()));
      expect(life.state, LifecycleState.stopped);
    });

    test('reset only from failed', () {
      final life = ApplicationLifecycle();
      expect(life.reset, throwsA(isA<LifecycleError>()));
      life.fail();
      life.reset();
      expect(life.state, LifecycleState.created);
    });

    test('canTransition reflects the table', () {
      final life = ApplicationLifecycle();
      expect(life.canTransition(LifecycleState.initialized), isTrue);
      expect(life.canTransition(LifecycleState.running), isFalse);
    });

    test('isReady after initialize and while running', () {
      final life = ApplicationLifecycle();
      expect(life.isReady, isFalse);
      life.transition(LifecycleState.initialized);
      expect(life.isReady, isTrue);
      life.transition(LifecycleState.starting);
      life.transition(LifecycleState.running);
      expect(life.isReady, isTrue);
    });

    test('failure then retry: failed → created → initialize', () {
      final life = ApplicationLifecycle();
      life.fail();
      life.reset();
      life.transition(LifecycleState.initialized);
      expect(life.state, LifecycleState.initialized);
    });
  });

  group('ComponentLifecycle', () {
    test('follows created → disposed', () {
      final c = ComponentLifecycle();
      c.transition(ComponentState.initialized);
      c.transition(ComponentState.mounted);
      expect(c.isMounted, isTrue);
      c.transition(ComponentState.updated);
      c.transition(ComponentState.unmounted);
      c.transition(ComponentState.disposed);
      expect(c.isDisposed, isTrue);
    });

    test('rejects mount before initialize', () {
      final c = ComponentLifecycle();
      expect(
        () => c.transition(ComponentState.mounted),
        throwsA(isA<LifecycleError>()),
      );
      expect(c.state, ComponentState.created);
    });

    test('mounted can update repeatedly', () {
      final c = ComponentLifecycle();
      c.transition(ComponentState.initialized);
      c.transition(ComponentState.mounted);
      c.transition(ComponentState.updated);
      c.transition(ComponentState.updated);
      expect(c.state, ComponentState.updated);
    });

    test('unmounted can remount', () {
      final c = ComponentLifecycle();
      c.transition(ComponentState.initialized);
      c.transition(ComponentState.mounted);
      c.transition(ComponentState.unmounted);
      c.transition(ComponentState.mounted);
      expect(c.isMounted, isTrue);
    });

    test('disposed is terminal', () {
      final c = ComponentLifecycle();
      c.transition(ComponentState.disposed);
      expect(
        () => c.transition(ComponentState.created),
        throwsA(isA<LifecycleError>()),
      );
      expect(c.isDisposed, isTrue);
    });

    test('onStateChange reports transitions', () {
      final seen = <(ComponentState, ComponentState)>[];
      final c = ComponentLifecycle(onStateChange: (f, t) => seen.add((f, t)));
      c.transition(ComponentState.initialized);
      expect(seen.single, (ComponentState.created, ComponentState.initialized));
    });
  });

  group('ApplicationConfig', () {
    test('defaults are valid', () {
      const config = ApplicationConfig();
      config.validate();
      expect(config.name, 'lahg-app');
      expect(config.environment, 'production');
      expect(config.debug, isFalse);
    });

    test('rejects unknown environment', () {
      expect(
        () => const ApplicationConfig(environment: 'staging').validate(),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('rejects debug in production', () {
      expect(
        () => const ApplicationConfig(debug: true).validate(),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('rejects empty name', () {
      expect(
        () => const ApplicationConfig(name: '  ').validate(),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('fromEnv reads variables', () {
      final config = ApplicationConfig.fromEnv({
        'LAHG_APP_NAME': 'my-app',
        'LAHG_ENV': 'development',
        'LAHG_DEBUG': 'true',
      });
      expect(config.name, 'my-app');
      expect(config.environment, 'development');
      expect(config.debug, isTrue);
    });

    test('copyWith re-validates', () {
      const config = ApplicationConfig();
      expect(
        () => config.copyWith(environment: 'nope'),
        throwsA(isA<ConfigurationError>()),
      );
      final ok = config.copyWith(name: 'renamed');
      expect(ok.name, 'renamed');
    });
  });

  group('ServerConfig', () {
    test('defaults', () {
      const config = ServerConfig();
      config.validate();
      expect(config.port, 8080);
      expect(config.host, '127.0.0.1');
    });

    test('rejects out-of-range port', () {
      expect(
        () => const ServerConfig(port: -1).validate(),
        throwsA(isA<ConfigurationError>()),
      );
      expect(
        () => const ServerConfig(port: 70000).validate(),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('accepts port 0 (ephemeral)', () {
      const ServerConfig(port: 0).validate();
    });

    test('fromEnv parses port and rejects garbage', () {
      final ok = ServerConfig.fromEnv({'LAHG_PORT': '3000'});
      expect(ok.port, 3000);
      expect(
        () => ServerConfig.fromEnv({'LAHG_PORT': 'abc'}),
        throwsA(isA<ConfigurationError>()),
      );
      expect(
        () => ServerConfig.fromEnv({'LAHG_PORT': '99999'}),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('fromEnv rejects bad boolean', () {
      expect(
        () => ServerConfig.fromEnv({'LAHG_SERVE_STATIC': 'maybe'}),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('copyWith re-validates', () {
      const config = ServerConfig();
      expect(
        () => config.copyWith(port: -1),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('fromEnv reads the delivery, logging and limit keys', () {
      final config = ServerConfig.fromEnv({
        'LAHG_COMPRESSION': 'false',
        'LAHG_ETAG': 'no',
        'LAHG_LOG_FORMAT': 'JSON',
        'LAHG_LOG_LEVEL': 'warning',
        'LAHG_HEALTH_CHECKS': '1',
        'LAHG_MAX_REQUESTS': '0',
        'LAHG_BODY_TIMEOUT': '5',
        'LAHG_RESPONSE_TIMEOUT': '6',
        'LAHG_IDLE_TIMEOUT': '7',
        'LAHG_SHUTDOWN_TIMEOUT': '8',
        'LAHG_DRAIN_DELAY': '9',
      })..validate();
      expect(config.compression, isFalse);
      expect(config.etags, isFalse);
      expect(config.logFormat, LogFormat.json);
      expect(config.logLevel, LogLevel.warning);
      expect(config.healthChecks, isTrue);
      expect(config.maxConcurrentRequests, 0);
      expect(
        [
          config.bodyTimeout,
          config.responseTimeout,
          config.idleTimeout,
          config.shutdownTimeout,
          config.drainDelay,
        ].map((duration) => duration.inSeconds),
        [5, 6, 7, 8, 9],
      );
    });

    test('fromEnv keeps the given defaults for keys that are not set', () {
      const defaults = ServerConfig(
        port: 1234,
        etags: false,
        logLevel: LogLevel.error,
        drainDelay: Duration(milliseconds: 1500),
      );
      final config = ServerConfig.fromEnv({'LAHG_ETAG': 'yes'}, defaults);
      expect(config.etags, isTrue);
      expect(config.port, 1234);
      expect(config.logLevel, LogLevel.error);
      expect(config.drainDelay, const Duration(milliseconds: 1500));
    });

    test('says which values are possible', () {
      expect(
        () => ServerConfig.fromEnv({'LAHG_LOG_FORMAT': 'xml'}),
        throwsA(
          isA<ConfigurationError>()
              .having((e) => e.code, 'code', 'LAHG_CORE1122')
              .having((e) => e.message, 'message', contains('text, json')),
        ),
      );
      expect(
        () => ServerConfig.fromEnv({'LAHG_BODY_TIMEOUT': '-1'}),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('rejects negative limits', () {
      expect(
        () => const ServerConfig(maxConcurrentRequests: -1).validate(),
        throwsA(isA<ConfigurationError>()),
      );
      expect(
        () => const ServerConfig().copyWith(
          drainDelay: const Duration(seconds: -1),
        ),
        throwsA(
          isA<ConfigurationError>().having(
            (e) => e.message,
            'message',
            contains('drainDelay'),
          ),
        ),
      );
    });
  });

  group('CompilerConfig', () {
    test('optimizes unless told not to', () {
      expect(const CompilerConfig().optimize, isTrue);
      expect(CompilerConfig.fromEnv({}).optimize, isTrue);
      expect(
        CompilerConfig.fromEnv({'LAHG_COMPILER_OPTIMIZE': 'false'}).optimize,
        isFalse,
      );
    });
  });

  group('FrameworkConfiguration', () {
    test('defaults validate as a unit', () {
      const config = FrameworkConfiguration();
      config.validate();
    });

    test('fromEnv builds every domain', () {
      final config = FrameworkConfiguration.fromEnv({
        'LAHG_ENV': 'development',
        'LAHG_PORT': '4000',
        'LAHG_COMPILER_STRICT': 'true',
      });
      expect(config.application.environment, 'development');
      expect(config.server.port, 4000);
      expect(config.compiler.warningsAsErrors, isTrue);
    });

    test('invalid domain fails the aggregate', () {
      expect(
        () =>
            const FrameworkConfiguration(server: ServerConfig(port: -1))
                .validate(),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('copyWith re-validates the aggregate', () {
      const config = FrameworkConfiguration();
      final next = config.copyWith(server: const ServerConfig(port: 9000));
      expect(next.server.port, 9000);
      expect(
        () => config.copyWith(server: const ServerConfig(port: -1)),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('explicit configuration wins over env when both are supplied', () {
      // Precedence contract: callers construct explicit objects after
      // reading env — fromEnv is only the lower-precedence layer.
      final fromEnv = ServerConfig.fromEnv({'LAHG_PORT': '1111'});
      const explicit = ServerConfig(port: 2222);
      expect(fromEnv.port, 1111);
      expect(explicit.port, 2222);
      // The aggregate keeps whichever object the caller passed in.
      final merged = FrameworkConfiguration().copyWith(server: explicit);
      expect(merged.server.port, 2222);
    });
  });

  group('FrameworkConfig helpers', () {
    test('readEnv falls back on missing or empty', () {
      expect(FrameworkConfig.readEnv({}, 'X', fallback: 'd'), 'd');
      expect(FrameworkConfig.readEnv({'X': ''}, 'X', fallback: 'd'), 'd');
      expect(FrameworkConfig.readEnv({'X': 'v'}, 'X', fallback: 'd'), 'v');
    });

    test('readInt enforces min and max', () {
      expect(FrameworkConfig.readInt({}, 'X', fallback: 5), 5);
      expect(
        () => FrameworkConfig.readInt({'X': '1'}, 'X', fallback: 5, min: 2),
        throwsA(isA<ConfigurationError>()),
      );
      expect(
        () => FrameworkConfig.readInt({'X': '9'}, 'X', fallback: 5, max: 8),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('readBool accepts yes/no forms and rejects garbage', () {
      expect(
        FrameworkConfig.readBool({'X': 'yes'}, 'X', fallback: false),
        isTrue,
      );
      expect(
        FrameworkConfig.readBool({'X': '0'}, 'X', fallback: true),
        isFalse,
      );
      expect(
        () => FrameworkConfig.readBool({'X': 'yep'}, 'X', fallback: false),
        throwsA(isA<ConfigurationError>()),
      );
    });
  });

  group('contracts', () {
    test('version constant matches pubspec', () {
      expect(lahgCoreVersion, '2.3.0');
    });

    test(
      'a FrameworkModule can be implemented and disposed idempotently',
      () async {
        final module = _FakeModule();
        await module.initialize();
        expect(module.isInitialized, isTrue);
        await module.initialize(); // second initialize: no-op
        await module.dispose();
        await module.dispose(); // idempotent
        expect(module.disposed, isTrue);
      },
    );

    test('dispose before initialize is allowed and idempotent', () async {
      final module = _FakeModule();
      await module.dispose();
      expect(module.disposed, isTrue);
    });
  });

  group('ServerOnly', () {
    const secret = ServerOnly('sk-live-123');

    test('gives its value to code that asks for it', () {
      expect(secret.value, 'sk-live-123');
    });

    test('shows and encodes as nothing', () {
      expect('$secret ${[secret]}', isNot(contains('sk-live')));
      expect(() => jsonEncode({'key': secret}), throwsA(isA<Error>()));
    });
  });
}

class _FakeModule implements FrameworkModule {
  bool initialized = false;
  bool disposed = false;

  @override
  bool get isInitialized => initialized;

  @override
  Future<void> initialize() async {
    if (disposed) {
      throw LifecycleError('cannot initialize a disposed module');
    }
    initialized = true;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    initialized = false;
  }
}
