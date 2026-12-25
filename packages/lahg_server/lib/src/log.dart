/// The server's log: lines for people, or JSON for machines.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart' show LogFormat, LogLevel;

import 'context.dart';
import 'errors.dart';

/// Writes what the server has to say, and one entry per request in
/// [LogFormat.json].
///
/// Entries never contain headers, cookies, query strings or bodies, and
/// [redact] removes credentials that error messages repeat.
class ServerLog {
  ServerLog({
    this.format = LogFormat.text,
    this.level = LogLevel.info,
    void Function(String line)? write,
  }) : _write =
           write ??
           (format == LogFormat.json ? stdout.writeln : stderr.writeln);

  final LogFormat format;

  /// The least serious entries that are written.
  final LogLevel level;

  final void Function(String line) _write;

  /// The log of the server the calling code runs in.
  static ServerLog get current =>
      Zone.current[ServerLog] as ServerLog? ?? _fallback;
  static final ServerLog _fallback = ServerLog();

  bool get isJson => format == LogFormat.json;

  bool writes(LogLevel level) =>
      this.level != LogLevel.off && level.index >= this.level.index;

  /// Writes [message]; [request], [error] and [fields] are what a JSON entry
  /// says beyond it.
  void add(
    LogLevel level,
    String message, {
    LahgContext? request,
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?> fields = const {},
  }) {
    if (!writes(level)) return;
    if (!isJson) {
      _write(redact(message));
      if (stackTrace != null) _write('$stackTrace');
      return;
    }
    _write(
      jsonEncode({
        'time': DateTime.now().toUtc().toIso8601String(),
        'level': level.name,
        'message': redact(message),
        if (request != null) ...{
          'requestId': request.id,
          'method': request.request.method,
          'path': request.uri.path,
        },
        ...fields,
        if (error != null)
          'error': {
            'type': '${error.runtimeType}',
            if (error is ApiException) 'code': error.code,
            'message': redact(error is ApiException ? error.message : '$error'),
            if (stackTrace != null) 'stack': '$stackTrace',
          },
      }),
    );
  }

  /// One finished request.
  void request(LahgContext context, int status, Duration elapsed) => add(
    status >= 500 ? LogLevel.error : LogLevel.info,
    'request',
    request: context,
    fields: {'status': status, 'durationMs': elapsed.inMicroseconds / 1000},
  );

  /// [text] without the credentials it may repeat: those of a URL, a bearer
  /// token, and values named password, token, secret or key.
  static String redact(String text) => text
      .replaceAllMapped(_urlCredentials, (match) => '${match[1]}***@')
      .replaceAllMapped(_bearer, (match) => '${match[1]} ***')
      .replaceAllMapped(_named, (match) => '${match[1]}***');

  static final _urlCredentials = RegExp(r'(\w+://)[^\s/@]+@');
  static final _bearer = RegExp(
    r'\b(Bearer|Basic)\s+[\w.~+/=-]{8,}',
    caseSensitive: false,
  );

  /// `token: x` alone is left alone: parsers complain like that.
  static final _named = RegExp(
    r'''(\b[\w-]*(?:(?:password|passwd|secret|[_-]token|api[_-]?key)["']?\s*[=:]'''
    r'''|token=)\s*["']?)'''
    r'''[^\s"',;&)}\]]+''',
    caseSensitive: false,
  );
}
