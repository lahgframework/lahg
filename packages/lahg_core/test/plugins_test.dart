// Registration, configuration, order and lifecycle of plugins.

import 'dart:async';

import 'package:lahg_core/lahg_core.dart';
import 'package:test/test.dart';

class _Plugin extends LahgPlugin {
  _Plugin(
    String id,
    this.journal, {
    String version = '1.0.0',
    Map<String, String> requires = const {},
    int apiVersion = pluginApiVersion,
    this.settings = const {},
    this.onInitialize,
    this.onRelease,
  }) : info = PluginInfo(
         id: id,
         version: version,
         description: 'A test.',
         requires: requires,
         apiVersion: apiVersion,
       );

  @override
  final PluginInfo info;
  final List<String> journal;
  final Map<String, PluginSetting> settings;
  final FutureOr<void> Function(PluginContext context)? onInitialize;
  final FutureOr<void> Function()? onRelease;

  @override
  PluginConfigSchema get configSchema => PluginConfigSchema(settings);

  @override
  Future<void> initialize(PluginContext context) async {
    journal.add('+${info.id}');
    await onInitialize?.call(context);
  }

  @override
  Future<void> dispose() async {
    journal.add('-${info.id}');
    await onRelease?.call();
  }
}

class _Other extends _Plugin {
  _Other(super.id, super.journal);
}

Matcher _fails(String code, [Object? message]) => throwsA(
  isA<PluginException>()
      .having((e) => e.code, 'code', code)
      .having((e) => e.message, 'message', message ?? anything),
);

void main() {
  late List<String> journal;
  setUp(() => journal = []);

  group('registering', () {
    test('refuses a second plugin with the same id', () {
      final plugins = PluginRegistry()..register(_Plugin('a', journal));
      expect(
        () => plugins.register(_Plugin('a', journal, version: '2.0.0')),
        _fails(PluginException.duplicate, contains('"a" (2.0.0)')),
      );
      expect(plugins.plugins, hasLength(1));
    });

    test('refuses ids, versions and contracts it cannot work with', () {
      final plugins = PluginRegistry();
      for (final id in ['', 'A', 'a b', 'a.', '1a', 'a/b']) {
        expect(
          () => plugins.register(_Plugin(id, journal)),
          _fails(PluginException.invalid),
          reason: id,
        );
      }
      expect(
        () => plugins.register(_Plugin('a', journal, version: '1.0')),
        _fails(PluginException.invalid, contains('"1.0"')),
      );
      expect(
        () => plugins.register(_Plugin('a', journal, requires: {'b': '^1'})),
        _fails(PluginException.invalid),
      );
      expect(
        () => plugins.register(_Plugin('a', journal, apiVersion: 99)),
        _fails(PluginException.invalid, contains('99')),
      );
    });

    test('is over once the plugins were started', () async {
      final plugins = PluginRegistry()..register(_Plugin('a', journal));
      await plugins.initialize();
      expect(
        () => plugins.register(_Plugin('b', journal)),
        _fails(PluginException.lifecycle),
      );
      await plugins.dispose();
    });
  });

  group('configuration', () {
    const settings = {
      'name': PluginSetting.string(defaultValue: 'x', env: 'P_NAME'),
      'mode': PluginSetting.string(defaultValue: 'on', allowed: {'on', 'off'}),
      'size': PluginSetting.integer(defaultValue: 5, min: 1, max: 9, env: 'N'),
      'quiet': PluginSetting.boolean(defaultValue: false, env: 'Q'),
      'tags': PluginSetting.strings(defaultValue: ['t'], env: 'T'),
      'key': PluginSetting.secret(required: true, env: 'P_KEY'),
    };

    Future<PluginConfig> configure(
      Map<String, Object?> config, [
      Map<String, String> environment = const {},
    ]) async {
      final plugin = _Plugin('p', journal, settings: settings);
      final plugins = PluginRegistry(environment: environment)
        ..register(plugin, config: config);
      await plugins.initialize();
      addTearDown(plugins.dispose);
      return plugin.config;
    }

    test('given values win over the environment, that over defaults', () async {
      final config = await configure(
        {'name': 'given', 'key': 's3cret'},
        {'P_NAME': 'env', 'N': '7', 'Q': 'yes', 'T': 'a, b,'},
      );
      expect(config.string('name'), 'given');
      expect(config.integer('size'), 7);
      expect(config.boolean('quiet'), isTrue);
      expect(config.strings('tags'), ['a', 'b']);
      expect(config.string('mode'), 'on');
      expect(config.secret('key')!.value, 's3cret');
    });

    test('all problems are reported at once, without secrets', () {
      expect(
        () => PluginRegistry(environment: {'N': 'many'}).register(
          _Plugin('p', journal, settings: settings),
          config: {
            'nmae': 1,
            'mode': 'maybe',
            'quiet': 'no',
            'tags': [1],
          },
        ),
        _fails(
          PluginException.configuration,
          allOf([
            contains('unknown setting "nmae"'),
            contains('"mode" must be one of on, off'),
            contains('"size" (from N) must be a whole number'),
            contains('"quiet" must be true or false'),
            contains('"tags" must hold texts only'),
            contains('"key" is required; it can also be set as P_KEY'),
          ]),
        ),
      );
      expect(
        () => PluginRegistry(environment: const {}).register(
          _Plugin('p', journal, settings: settings),
          config: {'key': 12345},
        ),
        _fails(PluginException.configuration, isNot(contains('12345'))),
      );
    });

    test('a secret shows nowhere', () async {
      final config = await configure({'key': 's3cret'});
      expect('$config ${config.describe()}', isNot(contains('s3cret')));
      expect(() => config.string('key'), throwsArgumentError);
      expect(() => config.secret('name'), throwsArgumentError);
      expect(() => config.string('nothing'), throwsArgumentError);
      expect(() => config.string('size'), throwsArgumentError);
    });
  });

  group('order', () {
    test('requirements first, else as registered, and back again', () async {
      final plugins = PluginRegistry()
        ..register(_Plugin('c', journal, requires: {'a': '1.0.0'}))
        ..register(_Plugin('b', journal))
        ..register(_Plugin('a', journal));
      await plugins.initialize();
      expect(plugins.active<_Plugin>().map((p) => p.info.id), ['a', 'c', 'b']);
      await plugins.dispose();
      expect(journal, ['+a', '+c', '+b', '-b', '-c', '-a']);
    });

    test('a missing plugin or one of the wrong version is named', () async {
      Future<void> start(String? version, String wanted) {
        final plugins = PluginRegistry()
          ..register(_Plugin('a', journal, requires: {'b': wanted}));
        if (version != null) {
          plugins.register(_Plugin('b', journal, version: version));
        }
        return plugins.initialize();
      }

      await expectLater(
        start(null, '1.0.0'),
        _fails(
          PluginException.dependency,
          'plugin "a" requires "b" 1.0.0, which is not registered',
        ),
      );
      for (final (version, wanted) in const [
        ('1.0.0', '1.0.1'),
        ('1.1.0', '1.2.0'),
        ('2.0.0', '1.9.0'),
        ('0.2.0', '0.1.0'),
      ]) {
        await expectLater(
          start(version, wanted),
          _fails(
            PluginException.dependency,
            contains('registered as $version'),
          ),
          reason: '$version for $wanted',
        );
      }
      expect(journal, isEmpty);
      for (final (version, wanted) in const [
        ('1.0.0', '1.0.0'),
        ('1.4.0', '1.2.3'),
        ('0.1.7', '0.1.2'),
        ('1.0.0-beta.1', '1.0.0'),
      ]) {
        await start(version, wanted);
      }
    });

    test('a circle is refused and shown', () async {
      final plugins = PluginRegistry()
        ..register(_Plugin('x', journal, requires: {'a': '1.0.0'}))
        ..register(_Plugin('a', journal, requires: {'b': '1.0.0'}))
        ..register(_Plugin('b', journal, requires: {'a': '1.0.0'}));
      await expectLater(
        plugins.initialize(),
        _fails(PluginException.cycle, 'plugins require each other: a → b → a'),
      );
      expect(journal, isEmpty);
    });
  });

  group('lifecycle', () {
    test('goes through its stages once', () async {
      late PluginRegistry plugins;
      final seen = <PluginState?>[];
      void look() => seen.add(plugins.stateOf('a'));
      plugins = PluginRegistry()
        ..register(
          _Plugin('a', journal, onInitialize: (_) => look(), onRelease: look),
        );
      look();
      await Future.wait([plugins.initialize(), plugins.initialize()]);
      look();
      await Future.wait([plugins.dispose(), plugins.dispose()]);
      look();
      await plugins.dispose();
      expect(seen, [
        PluginState.registered,
        PluginState.initializing,
        PluginState.active,
        PluginState.disposing,
        PluginState.disposed,
      ]);
      expect(journal, ['+a', '-a']);
    });

    test('can start again after it was disposed', () async {
      final plugins = PluginRegistry()..register(_Plugin('a', journal));
      await plugins.initialize();
      await plugins.dispose();
      await plugins.initialize();
      expect(plugins.stateOf('a'), PluginState.active);
      await plugins.dispose();
      expect(journal, ['+a', '-a', '+a', '-a']);
    });

    test('a failure to start releases everything', () async {
      final plugins = PluginRegistry()
        ..register(_Plugin('a', journal))
        ..register(
          _Plugin(
            'b',
            journal,
            onInitialize: (context) {
              context
                ..onDispose(() => journal.add('b first'))
                ..onDispose(() => journal.add('b second'));
              throw StateError('no connection');
            },
          ),
        )
        ..register(_Plugin('c', journal));
      await expectLater(
        plugins.initialize(),
        throwsA(
          isA<PluginException>()
              .having((e) => e.code, 'code', PluginException.initialization)
              .having((e) => e.pluginId, 'pluginId', 'b')
              .having((e) => e.cause, 'cause', isStateError)
              .having((e) => e.stackTrace, 'stackTrace', isNotNull),
        ),
      );
      expect(journal, ['+a', '+b', 'b second', 'b first', '-b', '-a']);
      expect(plugins.stateOf('a'), PluginState.disposed);
      expect(plugins.stateOf('b'), PluginState.failed);
      expect(plugins.stateOf('c'), PluginState.registered);
    });

    test('a failure to dispose does not stop the others', () async {
      final plugins = PluginRegistry()
        ..register(_Plugin('a', journal))
        ..register(
          _Plugin('b', journal, onRelease: () => throw StateError('stuck')),
        );
      await plugins.initialize();
      await expectLater(
        plugins.dispose(),
        _fails(PluginException.disposal, contains('"b" failed to dispose')),
      );
      expect(journal, ['+a', '+b', '-b', '-a']);
      expect(plugins.stateOf('b'), PluginState.disposed);
    });

    test('disposing while starting waits', () async {
      final go = Completer<void>();
      final plugins = PluginRegistry()
        ..register(_Plugin('a', journal, onInitialize: (_) => go.future));
      final started = plugins.initialize();
      final stopped = plugins.dispose();
      go.complete();
      await started;
      await stopped;
      expect(journal, ['+a', '-a']);
      expect(plugins.stateOf('a'), PluginState.disposed);
    });

    test('plugins that were not started are not skipped silently', () async {
      final plugins = PluginRegistry();
      expect(plugins.active<_Plugin>(), isEmpty);
      plugins.register(_Plugin('a', journal));
      expect(plugins.active<_Other>(), isEmpty);
      expect(
        () => plugins.active<_Plugin>(),
        _fails(PluginException.lifecycle, contains('"a" is registered')),
      );
    });
  });

  test('the context offers the environment and required plugins', () async {
    final log = <String>[];
    final other = _Other('b', journal);
    final plugins =
        PluginRegistry(environment: {'LAHG_ENV': 'production'}, log: log.add)
          ..register(
            _Plugin(
              'a',
              journal,
              requires: {'b': '1.0.0'},
              onInitialize: (context) {
                expect(context.isProduction, isTrue);
                expect(context.plugin<_Other>(), same(other));
                context.log('ready');
              },
            ),
          )
          ..register(other)
          ..register(
            _Plugin(
              'c',
              journal,
              onInitialize: (context) => context.plugin<_Other>(),
            ),
          );
    await expectLater(
      plugins.initialize(),
      _fails(PluginException.initialization, contains('not among the plugins')),
    );
    expect(log, ['[a] ready']);
  });

  test('settings are out of reach outside of the active time', () async {
    final plugin = _Plugin('a', journal);
    final plugins = PluginRegistry()..register(plugin);
    expect(() => plugin.config, throwsStateError);
    await plugins.initialize();
    expect(plugin.config.describe(), isEmpty);
    await plugins.dispose();
    expect(() => plugin.config, throwsStateError);
  });

  group('forBuild', () {
    _Plugin server(String id, {void Function(PluginContext)? onInitialize}) =>
        _Plugin(
          id,
          journal,
          settings: const {
            'key': PluginSetting.secret(required: true, env: 'KEY'),
          },
          onInitialize: onInitialize,
        );

    test('starts only what a build needs', () async {
      final registry = PluginRegistry.forBuild(
        () => PluginRegistry()
          ..register(server('server'))
          ..register(_Plugin('base', journal))
          ..register(_Builder('build', journal, requires: {'base': '1.0.0'})),
      );
      await registry.initialize();
      expect(journal, ['+base', '+build']);
      expect(registry.stateOf('server'), PluginState.registered);
      expect(registry.active<_Plugin>().map((p) => p.info.id), [
        'base',
        'build',
      ]);
      await registry.dispose();
      expect(journal, ['+base', '+build', '-build', '-base']);
    });

    test('still refuses settings of a plugin it starts', () async {
      final registry = PluginRegistry.forBuild(
        () => PluginRegistry()
          ..register(server('key'))
          ..register(_Builder('build', journal, requires: {'key': '1.0.0'})),
      );
      await expectLater(
        registry.initialize(),
        _fails(PluginException.configuration, contains('KEY')),
      );
      expect(journal, isEmpty);
    });

    test('does not affect registries made afterwards', () {
      PluginRegistry.forBuild(PluginRegistry.new);
      expect(
        () => PluginRegistry().register(server('server')),
        _fails(PluginException.configuration),
      );
    });
  });
}

class _Builder extends _Plugin {
  _Builder(super.id, super.journal, {super.requires});

  @override
  Set<ExtensionPoint> get extensionPoints => const {ExtensionPoint.build};
}
