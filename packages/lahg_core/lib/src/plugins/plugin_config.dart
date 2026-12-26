/// The settings of plugins: what exists, what is valid, and their values.
library;

import '../server_only.dart';

/// One setting a plugin understands.
final class PluginSetting {
  /// Text; with [allowed], one of those.
  const PluginSetting.string({
    String? defaultValue,
    this.required = false,
    this.env,
    this.allowed,
    this.description,
  }) : type = String,
       fallback = defaultValue,
       secret = false,
       min = null,
       max = null;

  /// Text that must never be shown: a key, a password, an address with one.
  ///
  /// It has no default, reads as [ServerOnly] and appears in no message.
  const PluginSetting.secret({
    this.required = false,
    this.env,
    this.description,
  }) : type = String,
       fallback = null,
       secret = true,
       allowed = null,
       min = null,
       max = null;

  /// A whole number from [min] to [max].
  const PluginSetting.integer({
    int? defaultValue,
    this.required = false,
    this.env,
    this.min,
    this.max,
    this.description,
  }) : type = int,
       fallback = defaultValue,
       secret = false,
       allowed = null;

  /// `true` or `false`.
  const PluginSetting.boolean({
    bool? defaultValue,
    this.required = false,
    this.env,
    this.description,
  }) : type = bool,
       fallback = defaultValue,
       secret = false,
       allowed = null,
       min = null,
       max = null;

  /// Several texts; in an environment variable, separated by commas.
  const PluginSetting.strings({
    List<String>? defaultValue,
    this.required = false,
    this.env,
    this.allowed,
    this.description,
  }) : type = List,
       fallback = defaultValue,
       secret = false,
       min = null,
       max = null;

  final Type type;
  final Object? fallback;

  /// Whether the plugin cannot do without.
  final bool required;

  /// The environment variable that sets it when the application does not.
  final String? env;

  final bool secret;
  final Set<String>? allowed;
  final int? min;
  final int? max;
  final String? description;

  /// What is wrong with [value], or `null`. Never repeats a secret.
  String? problemWith(Object value) {
    switch (value) {
      case String() when type == String:
        if (value.isEmpty && (required || secret)) return 'must not be empty';
        if (allowed case final allowed? when !allowed.contains(value)) {
          return 'must be one of ${allowed.join(', ')}';
        }
      case int() when type == int:
        if (min case final min? when value < min)
          return 'must be at least $min';
        if (max case final max? when value > max) return 'must be at most $max';
      case bool() when type == bool:
        return null;
      case List<Object?>() when type == List:
        if (value.any((item) => item is! String)) return 'must hold texts only';
        if (allowed case final allowed? when !value.every(allowed.contains)) {
          return 'may only hold ${allowed.join(', ')}';
        }
      default:
        return 'must be ${switch (type) {
          const (int) => 'a whole number',
          const (bool) => 'true or false',
          const (List) => 'a list of texts',
          _ => 'a text',
        }}';
    }
    return null;
  }

  /// The value [text], from an environment variable, stands for; [text]
  /// itself when it does not fit, which [problemWith] then reports.
  Object parse(String text) => switch (type) {
    const (int) => int.tryParse(text) ?? text,
    const (bool) => switch (text.toLowerCase()) {
      'true' || '1' || 'yes' || 'on' => true,
      'false' || '0' || 'no' || 'off' => false,
      _ => text,
    },
    const (List) => [
      for (final part in text.split(','))
        if (part.trim().isNotEmpty) part.trim(),
    ],
    _ => text,
  };
}

/// The settings of a plugin, by name.
final class PluginConfigSchema {
  const PluginConfigSchema(this.settings);

  final Map<String, PluginSetting> settings;

  /// Combines [given] with [environment] and the defaults, in this order of
  /// precedence.
  ///
  /// Every problem is added to [problems]; the result is only complete when
  /// there is none.
  PluginConfig resolve(
    Map<String, Object?> given, {
    Map<String, String> environment = const {},
    required List<String> problems,
  }) {
    final values = <String, Object>{};
    for (final name in given.keys) {
      if (settings.containsKey(name)) continue;
      problems.add(
        'unknown setting "$name" '
        '${settings.isEmpty ? '(it has none)' : '(known: ${settings.keys.join(', ')})'}',
      );
    }
    for (final MapEntry(key: name, value: setting) in settings.entries) {
      var value = given[name];
      var source = '"$name"';
      if (value is ServerOnly) value = value.value as Object?;
      if (value == null) {
        final variable = setting.env;
        final text = variable == null ? null : environment[variable];
        if (text != null && text.isNotEmpty) {
          value = setting.parse(text);
          source = '"$name" (from $variable)';
        }
      }
      value ??= setting.fallback;
      if (value == null) {
        if (setting.required) {
          problems.add(
            '"$name" is required'
            '${setting.env == null ? '' : '; it can also be set as ${setting.env}'}',
          );
        }
        continue;
      }
      if (setting.problemWith(value) case final problem?) {
        problems.add('$source $problem');
        continue;
      }
      values[name] = value;
    }
    return PluginConfig._(this, Map.unmodifiable(values));
  }
}

/// The settings a plugin was registered with, defaults included.
///
/// Reading a name the schema does not have, or as another type, is a mistake
/// in the plugin and throws an [ArgumentError].
final class PluginConfig {
  const PluginConfig._(this._schema, this._values);

  final PluginConfigSchema _schema;
  final Map<String, Object> _values;

  String string(String name) => _read<String>(name)!;
  int integer(String name) => _read<int>(name)!;
  bool boolean(String name) => _read<bool>(name)!;
  List<String> strings(String name) =>
      List.unmodifiable(_read<List<Object?>>(name)!.cast<String>());

  /// The secret [name]; `null` when it was not given.
  ServerOnly<String>? secret(String name) {
    final setting = _setting(name);
    if (!setting.secret) {
      throw ArgumentError.value(name, 'name', 'is not a secret');
    }
    final value = _values[name];
    return value == null ? null : ServerOnly(value as String);
  }

  /// Whether [name] has a value.
  bool has(String name) {
    _setting(name);
    return _values.containsKey(name);
  }

  PluginSetting _setting(String name) =>
      _schema.settings[name] ??
      (throw ArgumentError.value(name, 'name', 'is not a setting'));

  T? _read<T extends Object>(String name) {
    final setting = _setting(name);
    if (setting.secret) {
      throw ArgumentError.value(name, 'name', 'is a secret: use secret()');
    }
    final value = _values[name];
    if (value == null) {
      throw ArgumentError.value(name, 'name', 'has no value: ask has() first');
    }
    if (value is! T) {
      throw ArgumentError.value(name, 'name', 'is a ${setting.type}');
    }
    return value;
  }

  /// The settings by name, with `[server-only]` in place of secrets.
  Map<String, Object?> describe() => {
    for (final MapEntry(:key, :value) in _values.entries)
      key: _schema.settings[key]!.secret ? '${ServerOnly(value)}' : value,
  };

  @override
  String toString() => 'PluginConfig${describe()}';
}
