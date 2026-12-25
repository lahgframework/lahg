/// What `lahg dev` and the application it runs say to each other.
///
/// The application is a child process. Commands reach it as lines of JSON on
/// its standard input, which also tells it when the tool is gone: the input
/// ends. It answers on its standard output, between its own output, in lines
/// that carry a marker only this session knows.
library;

import 'dart:convert';
import 'dart:math';

/// What the application needs to know before it starts.
class DevSettings {
  const DevSettings({
    required this.marker,
    required this.root,
    required this.runtime,
    required this.client,
    this.host,
    this.port,
  });

  factory DevSettings.decode(String text) {
    final json = jsonDecode(text) as Map<String, Object?>;
    return DevSettings(
      marker: json['marker']! as String,
      root: json['root']! as String,
      runtime: json['runtime']! as String,
      client: json['client']! as String,
      host: json['host'] as String?,
      port: json['port'] as int?,
    );
  }

  /// Environment variable the settings travel in.
  static const String variable = 'LAHG_DEV_SESSION';

  final String marker;

  /// Folder of the pages.
  final String root;

  /// The compiled browser runtime.
  final String runtime;

  /// The compiled development client.
  final String client;

  final String? host;
  final int? port;

  String encode() => jsonEncode({
    'marker': marker,
    'root': root,
    'runtime': runtime,
    'client': client,
    'host': ?host,
    'port': ?port,
  });
}

/// A marker that will not turn up in an application's output by accident.
String newMarker() {
  final random = Random.secure();
  return [
    '#lahg-',
    for (var i = 0; i < 12; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    '#',
  ].join();
}
