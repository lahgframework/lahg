/// The one place every command writes to the terminal through.
library;

import 'dart:io';

/// How important a line of output is. A [Logger] leaves out what is below its
/// level.
enum LogLevel { debug, info, warn, error }

/// Writes leveled messages: warnings and errors to stderr, the rest to stdout.
class Logger {
  Logger({
    this.level = LogLevel.info,
    void Function(String line)? out,
    void Function(String line)? err,
    bool? color,
  }) : _out = out ?? stdout.writeln,
       _err = err ?? stderr.writeln,
       _color = color ?? _terminalHasColor();

  /// Least severe level that is shown.
  LogLevel level;

  final void Function(String line) _out;
  final void Function(String line) _err;
  final bool _color;

  static bool _terminalHasColor() =>
      !Platform.environment.containsKey('NO_COLOR') &&
      stdout.hasTerminal &&
      stdout.supportsAnsiEscapes;

  bool get isVerbose => level == LogLevel.debug;
  bool get isQuiet => level.index > LogLevel.info.index;

  void debug(String message) => log(LogLevel.debug, message);
  void info(String message) => log(LogLevel.info, message);
  void warn(String message) => log(LogLevel.warn, message);
  void error(String message) => log(LogLevel.error, message);

  void log(LogLevel level, String message) {
    if (level.index < this.level.index) return;
    final (label, code) = switch (level) {
      LogLevel.debug => ('DEBUG', 90),
      LogLevel.info => ('INFO ', 36),
      LogLevel.warn => ('WARN ', 33),
      LogLevel.error => ('ERROR', 31),
    };
    final lines = message.trimRight().split('\n');
    final sink = level.index >= LogLevel.warn.index ? _err : _out;
    sink('${paint(label, code)} ${lines.first}');
    for (final line in lines.skip(1)) {
      sink(line.isEmpty ? '' : '      $line');
    }
  }

  /// Output that is the result of a command rather than news about it: no
  /// label, and always shown.
  void write(String text) => _out(text);

  /// Output of a program run on the user's behalf, passed on as it is.
  void passThrough(String line, {bool error = false}) =>
      (error ? _err : _out)(line);

  String paint(String text, int code) =>
      _color ? '\x1b[${code}m$text\x1b[0m' : text;
}
