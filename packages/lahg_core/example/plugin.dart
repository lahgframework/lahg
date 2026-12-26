import 'dart:async';

import 'package:lahg_core/lahg_core.dart';

/// Reminds of something every now and then: a plugin with settings, and
/// something to clean up.
class Reminder extends LahgPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'example.reminder',
    version: '1.0.0',
    description: 'Reminds of something every now and then.',
  );

  @override
  PluginConfigSchema get configSchema => const PluginConfigSchema({
    'text': PluginSetting.string(required: true),
    'milliseconds': PluginSetting.integer(
      defaultValue: 1000,
      min: 10,
      env: 'REMINDER_MILLISECONDS',
    ),
  });

  @override
  void initialize(PluginContext context) {
    final timer = Timer.periodic(
      Duration(milliseconds: config.integer('milliseconds')),
      (_) => context.log(config.string('text')),
    );
    context.onDispose(timer.cancel);
  }
}

Future<void> main() async {
  final plugins = PluginRegistry(
    environment: {'REMINDER_MILLISECONDS': '40'},
    log: print,
  )..register(Reminder(), config: {'text': 'Drink some water'});

  await plugins.initialize();
  print(plugins.stateOf('example.reminder')); // PluginState.active
  await Future<void>.delayed(const Duration(milliseconds: 100));
  await plugins.dispose(); // and the timer is gone

  // Settings are checked before anything runs.
  try {
    PluginRegistry().register(Reminder(), config: {'txet': 'typo'});
  } on PluginException catch (error) {
    print('${error.code}: ${error.message}');
  }
}
