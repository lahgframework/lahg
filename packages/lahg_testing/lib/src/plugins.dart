import 'package:lahg_core/lahg_core.dart';
import 'package:test/test.dart';

/// Starts [plugins], each with its settings, and disposes them after the
/// test.
///
/// Settings come from here and [environment] only, never from the machine
/// running the test. What the plugins log goes to [log].
Future<PluginRegistry> startPlugins(
  Map<LahgPlugin, Map<String, Object?>> plugins, {
  Map<String, String> environment = const {},
  bool isProduction = false,
  void Function(String message)? log,
}) async {
  final registry = PluginRegistry(
    environment: environment,
    isProduction: isProduction,
    log: log,
  );
  plugins.forEach(
    (plugin, config) => registry.register(plugin, config: config),
  );
  addTearDown(registry.dispose);
  await registry.initialize();
  return registry;
}

/// Starts and stops the plugin [create] makes the way an application may, and
/// fails when something does not hold:
///
/// * it starts, and can be stopped,
/// * the same plugin can be started once more after it was stopped,
/// * a second one works next to it, so nothing is shared by accident,
/// * it can be stopped without ever having been started.
///
/// [companions] makes the plugins it requires.
Future<void> checkPluginLifecycle(
  LahgPlugin Function() create, {
  Map<String, Object?> config = const {},
  List<LahgPlugin> Function()? companions,
}) async {
  PluginRegistry registryWith(LahgPlugin plugin) {
    final registry = PluginRegistry(environment: const {}, log: (_) {});
    companions?.call().forEach(registry.register);
    return registry..register(plugin, config: config);
  }

  final plugin = create();
  final id = plugin.info.id;
  final first = registryWith(plugin);
  final second = registryWith(create());
  await first.initialize();
  await second.initialize();
  expect(first.stateOf(id), PluginState.active);
  await first.dispose();
  expect(first.stateOf(id), PluginState.disposed);
  expect(second.stateOf(id), PluginState.active);
  await second.dispose();

  final again = registryWith(plugin);
  await again.initialize();
  expect(again.stateOf(id), PluginState.active);
  await again.dispose();
  await registryWith(create()).dispose();
}

/// Matches a [PluginException] with [code], such as
/// [PluginException.configuration].
TypeMatcher<PluginException> isPluginException(String code) =>
    isA<PluginException>().having((error) => error.code, 'code', code);
