/// Taking part in `lahg build`.
library;

import 'dart:async';
import 'dart:convert';

import 'package:lahg_core/lahg_core.dart';

import '../diagnostics/diagnostic.dart';

/// The build a [BuildPlugin] takes part in.
abstract interface class BuildContext {
  /// Name of the application.
  String get name;

  /// Absolute path of the project: the folder of its `pubspec.yaml`.
  String get directory;

  /// Reports a [problem]. An error fails the build — after the hook, so that
  /// several can be found at once.
  void report(Diagnostic problem);
}

/// A static file: what browsers ask for as [url].
class StaticFile {
  const StaticFile(this.url, this.bytes);

  /// `/images/logo.svg`, whatever address the build gives it in the end.
  final String url;

  final List<int> bytes;

  /// The content as text. Throws a [FormatException] when it is none.
  String get text => utf8.decode(bytes);
}

/// The static files of a build before they get their final addresses.
abstract interface class StaticFiles {
  /// All addresses, sorted.
  List<String> get urls;

  /// The file at [url]; `null` when there is none.
  StaticFile? operator [](String url);

  /// Adds the file [url], or replaces it.
  ///
  /// The server has to be willing to serve it: the build fails for source
  /// files, private names and, in an application without a `public` folder,
  /// types that are not meant for browsers.
  void write(String url, List<int> bytes);

  /// [write] for text.
  void writeText(String url, String text);

  void remove(String url);
}

/// What came out of a build.
class BuildSummary {
  const BuildSummary({
    required this.output,
    required this.pages,
    required this.files,
    required this.bytes,
    required this.elapsed,
    required this.addresses,
  });

  factory BuildSummary.fromJson(Map<String, Object?> json) => BuildSummary(
    output: json['output']! as String,
    pages: json['pages']! as int,
    files: json['files']! as int,
    bytes: json['bytes']! as int,
    elapsed: Duration(microseconds: json['elapsed']! as int),
    addresses: (json['addresses']! as Map).cast(),
  );

  /// Absolute path of the finished build.
  final String output;

  final int pages;
  final int files;
  final int bytes;
  final Duration elapsed;

  /// The final address of each static file, by the one it has in the source.
  final Map<String, String> addresses;

  Map<String, Object?> toJson() => {
    'output': output,
    'pages': pages,
    'files': files,
    'bytes': bytes,
    'elapsed': elapsed.inMicroseconds,
    'addresses': addresses,
  };
}

/// A plugin that takes part in `lahg build`.
///
/// ```dart
/// class Robots extends LahgPlugin with BuildPlugin {
///   @override
///   PluginInfo get info => const PluginInfo(
///     id: 'acme.robots',
///     version: '1.0.0',
///     description: 'Writes a robots.txt.',
///   );
///
///   @override
///   void finishFiles(StaticFiles files, BuildContext build) =>
///       files.writeText('/robots.txt', 'User-agent: *\nAllow: /\n');
/// }
/// ```
///
/// The hooks run in the order they are listed here, each for one plugin after
/// the other. A failure in any of them fails the build, and leaves the
/// previous one in place — except in [afterBuild], which comes too late for
/// that.
///
/// Modules and the stylesheets they import are changed by a `CompilerPlugin`;
/// a plugin can be both.
mixin BuildPlugin on LahgPlugin {
  @override
  Set<ExtensionPoint> get extensionPoints => {
    ...super.extensionPoints,
    ExtensionPoint.build,
  };

  /// Runs before anything is read or compiled. Files written to the project
  /// here are part of the build.
  FutureOr<void> beforeBuild(BuildContext build) {}

  /// Returns the content to use instead of that of [file], or `null` to leave
  /// it as it is. Called for each static file, before stylesheets are
  /// minified and addresses are decided.
  FutureOr<List<int>?> processFile(StaticFile file, BuildContext build) => null;

  /// Adds, replaces or removes static files, once all of them are processed.
  FutureOr<void> finishFiles(StaticFiles files, BuildContext build) {}

  /// Runs when the new build is in place.
  FutureOr<void> afterBuild(BuildSummary summary, BuildContext build) {}
}
