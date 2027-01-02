/// The static files of a production build, as `lahg build` lists them.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart' show AssetManifest;
import 'package:lahg_core/lahg_core.dart' show ConfigurationError;

/// One file browsers can load.
class BuildAsset {
  const BuildAsset({
    required this.url,
    required this.file,
    required this.bytes,
    required this.gzipBytes,
    required this.sha256,
  });

  /// URL path that names the content; the plain one when it was not hashed.
  final String url;

  /// Path relative to the build output, with `/`.
  final String file;

  /// Size as it is and compressed.
  final int bytes;
  final int gzipBytes;

  /// Digest of the content, in hexadecimal.
  final String sha256;

  Map<String, Object> toJson() => {
    'url': url,
    'file': file,
    'bytes': bytes,
    'gzip': gzipBytes,
    'sha256': sha256,
  };
}

/// The content of `assets.json`: each file by the URL path it is written
/// with in the application's source.
class BuildAssets {
  BuildAssets(this.files, {this.directory = '.'});

  /// Reads the list in [file].
  ///
  /// Throws a [ConfigurationError] when it is not one this version writes.
  factory BuildAssets.read(File file) {
    Never invalid(String why) => throw ConfigurationError(
      '${file.path} $why; run "lahg build" again',
      code: 'LAHG_BUNDLE',
    );
    final Object? json;
    try {
      json = jsonDecode(file.readAsStringSync());
    } on FileSystemException {
      invalid('is missing');
    } on FormatException {
      invalid('is not valid JSON');
    }
    if (json case {
      'format': format,
      'files': final Map<String, Object?> files,
    }) {
      return BuildAssets({
        for (final MapEntry(:key, :value) in files.entries)
          if (value case {
            'url': final String url,
            'file': final String path,
            'bytes': final int bytes,
            'gzip': final int gzipBytes,
            'sha256': final String sha256,
          })
            key: BuildAsset(
              url: url,
              file: path,
              bytes: bytes,
              gzipBytes: gzipBytes,
              sha256: sha256,
            )
          else
            key: invalid('is incomplete'),
      }, directory: file.parent.path);
    }
    return invalid('is not a list of assets');
  }

  static const String fileName = 'assets.json';
  static const int format = 1;

  /// Before the path of an imported stylesheet, in the application's folder,
  /// that pages can load as a file of its own.
  static const String stylesPath = '/_lahg/styles/';

  final Map<String, BuildAsset> files;

  /// Folder the paths of [files] are relative to.
  final String directory;

  /// Whether the file written as [path] has an address of its own, under
  /// which it never changes.
  bool isHashed(String path) => manifest.urls.containsKey(path);

  /// The addresses of the files that were given one of their own.
  late final AssetManifest manifest = AssetManifest({
    for (final MapEntry(key: path, value: asset) in files.entries)
      if (asset.url != path) path: asset.url,
  });

  Map<String, Object> toJson() => {
    'format': format,
    'files': {
      for (final path in files.keys.toList()..sort()) path: files[path]!,
    },
  };
}
