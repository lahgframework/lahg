/// What `lahg build` tells about a build.
library;

import 'package:lahg_server/lahg_server.dart' show BuildAsset, BuildAssets;

/// The outcome of a build, for people ([lines]) and for programs ([toJson]).
class BuildReport {
  const BuildReport({
    required this.pages,
    required this.files,
    required this.bytes,
    required this.elapsed,
    required this.steps,
    required this.reused,
    required this.assets,
    required this.cssBefore,
    required this.cssAfter,
    required this.removedModules,
  });

  final int pages;

  /// Number and size of all files of the build.
  final int files;
  final int bytes;

  final Duration elapsed;

  /// How long each part took. The server and the browser runtime are compiled
  /// at the same time.
  final Map<String, Duration> steps;

  /// The parts that came from the cache.
  final List<String> reused;

  final BuildAssets assets;

  /// Size of the stylesheets as written, and in the build.
  final int cssBefore;
  final int cssAfter;

  /// Modules no page uses.
  final List<String> removedModules;

  Iterable<MapEntry<String, BuildAsset>> _ending(
    String extension, {
    bool? runtime,
  }) => assets.files.entries.where(
    (entry) =>
        entry.key.toLowerCase().endsWith(extension) &&
        (runtime == null || entry.key.startsWith('/_lahg/') == runtime),
  );

  static ({int files, int bytes, int gzip}) _sum(Iterable<BuildAsset> assets) =>
      (
        files: assets.length,
        bytes: assets.fold(0, (sum, asset) => sum + asset.bytes),
        gzip: assets.fold(0, (sum, asset) => sum + asset.gzipBytes),
      );

  /// A few lines worth reading after each build.
  List<String> get lines {
    final scripts = [
      for (final MapEntry(:key, :value) in _ending('.js', runtime: true))
        (
          key.endsWith('/runtime.js') ? 'browser runtime' : 'its islands',
          value,
        ),
    ];
    final others = _sum(
      assets.files.entries
          .where((entry) => !entry.key.startsWith('/_lahg/'))
          .map((entry) => entry.value),
    );
    return [
      for (final (name, asset) in scripts.reversed)
        '$name: ${size(asset.bytes)}, ${size(asset.gzipBytes)} compressed',
      if (cssBefore > 0)
        'styles: ${size(cssAfter)}'
            '${cssAfter == cssBefore ? '' : ', written as ${size(cssBefore)}'}',
      if (others.files > 0)
        'static files: ${others.files}, ${size(others.bytes)}',
      if (removedModules.isNotEmpty)
        'left out, no page uses them: ${removedModules.join(', ')}',
      if (reused.isNotEmpty) 'not compiled again: ${reused.join(', ')}',
    ];
  }

  static String size(int bytes) => bytes < 1024
      ? '$bytes B'
      : bytes < 1024 * 1024
      ? '${(bytes / 1024).toStringAsFixed(1)} KB'
      : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  Map<String, Object?> toJson() {
    Map<String, Object> total(Iterable<MapEntry<String, BuildAsset>> entries) {
      final (:files, :bytes, :gzip) = _sum(entries.map((entry) => entry.value));
      return {'files': files, 'bytes': bytes, 'gzip': gzip};
    }

    return {
      'format': 1,
      'pages': pages,
      'files': files,
      'bytes': bytes,
      'milliseconds': elapsed.inMilliseconds,
      'steps': {
        for (final MapEntry(:key, :value) in steps.entries)
          key: value.inMilliseconds,
      },
      'reused': reused,
      'javascript': {
        'runtime': total(_ending('.js', runtime: true)),
        'own': total(_ending('.js', runtime: false)),
        'chunks': [
          for (final entry in _ending('.js', runtime: true))
            entry.value.toJson(),
        ],
      },
      'css': {
        'files': total(_ending('.css')),
        'bytesBefore': cssBefore,
        'bytesAfter': cssAfter,
      },
      'removedModules': removedModules,
      'assets': assets.toJson(),
    };
  }
}
