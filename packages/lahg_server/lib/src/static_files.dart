/// Static files: which paths may leave the app, and how a file is sent.
library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart' show LahgRuntime;

import 'delivery.dart';
import 'errors.dart';

/// Whether [path] points into a private area of the app: a segment starting
/// with `_` or `.` (`.env`, `.git`, `.dart_tool`), or a directory named
/// `data` — databases and other app-internal files live there. Compared
/// case-insensitively, because `/Data/x.db` opens the same file on Windows
/// and macOS.
///
/// One rule for pages and assets. [isFile] says the last segment is a file
/// name, so a page called `data.lah` stays possible.
bool isPrivatePath(String path, {bool isFile = false}) {
  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  for (var i = 0; i < segments.length; i++) {
    final segment = segments[i];
    if (segment.startsWith('_') || segment.startsWith('.')) return true;
    if (isFile && i == segments.length - 1) continue;
    if (segment.toLowerCase() == 'data') return true;
  }
  return false;
}

/// Whether a segment of [urlPath] is a spelling the filesystem may map onto
/// a *different* name, which would slip past every name-based rule.
///
/// Windows drops trailing dots and spaces (`page.lah.`), reads `:` as a
/// stream separator (`page.lah::$DATA`) and accepts 8.3 short names
/// (`DART_T~1`). The first two are refused on every platform so an app
/// behaves the same wherever it runs.
bool isAliasedPath(String urlPath) => urlPath
    .split('/')
    .any(
      (segment) =>
          segment.endsWith('.') ||
          segment.endsWith(' ') ||
          segment.contains(':') ||
          segment.codeUnits.any((unit) => unit < 0x20) ||
          (Platform.isWindows && _shortName.hasMatch(segment)),
    );

final RegExp _shortName = RegExp(r'~\d');

/// Page and module sources: rendered or imported, never sent as they are.
bool isSourceFile(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.html') ||
      lower.endsWith('.htm') ||
      lower.endsWith('.lah') ||
      lower.endsWith('.jsx');
}

/// Path of [file] relative to [directory] once every symbolic link in both is
/// resolved, or `null` when the file really lives somewhere else (or is
/// gone).
///
/// Checking names is not enough: a link inside the directory may point
/// anywhere. Callers apply their name rules to the returned path again,
/// since a link may also lead to a private file of the same app.
String? realRelativePath(String file, String directory) {
  try {
    final base = _segments(Directory(directory).resolveSymbolicLinksSync());
    final real = _segments(File(file).resolveSymbolicLinksSync());
    if (real.length <= base.length) return null;
    for (var i = 0; i < base.length; i++) {
      if (real[i] != base[i]) return null;
    }
    return real.sublist(base.length).join('/');
  } on FileSystemException {
    return null;
  }
}

List<String> _segments(String path) =>
    LahgRuntime.normalizePath(path)
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();

/// Whether [path] has the extension of a known web asset — the only files
/// served from an app without a `publicDir`.
bool isWebAsset(String path) =>
    contentTypeFor(path).mimeType != 'application/octet-stream';

/// Content type for common static asset extensions.
ContentType contentTypeFor(String path) {
  final dot = path.lastIndexOf('.');
  final ext = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'html' || 'htm' => ContentType.html,
    'css' => ContentType('text', 'css', charset: 'utf-8'),
    'js' || 'mjs' => ContentType('text', 'javascript', charset: 'utf-8'),
    'json' => ContentType('application', 'json', charset: 'utf-8'),
    'txt' || 'text' => ContentType('text', 'plain', charset: 'utf-8'),
    'xml' => ContentType('text', 'xml', charset: 'utf-8'),
    'svg' => ContentType('image', 'svg+xml'),
    'png' => ContentType('image', 'png'),
    'jpg' || 'jpeg' => ContentType('image', 'jpeg'),
    'gif' => ContentType('image', 'gif'),
    'webp' => ContentType('image', 'webp'),
    'avif' => ContentType('image', 'avif'),
    'ico' => ContentType('image', 'x-icon'),
    'woff' => ContentType('font', 'woff'),
    'woff2' => ContentType('font', 'woff2'),
    'ttf' => ContentType('font', 'ttf'),
    'otf' => ContentType('font', 'otf'),
    'wasm' => ContentType('application', 'wasm'),
    'webmanifest' => ContentType('application', 'manifest+json'),
    'pdf' => ContentType('application', 'pdf'),
    'mp4' => ContentType('video', 'mp4'),
    'webm' => ContentType('video', 'webm'),
    'mp3' => ContentType('audio', 'mpeg'),
    'wav' => ContentType('audio', 'wav'),
    _ => ContentType('application', 'octet-stream'),
  };
}

/// Sends the file at [path], streamed, with validators so an unchanged file
/// costs the client a `304 Not Modified`.
///
/// [cacheControl] applies unless a middleware already set the header. Throws
/// [NotFoundException] when the file is gone.
///
/// [digest] identifies the content when it is known, as it is for the files of
/// a build; the validator is then the same on every machine that serves it.
Future<void> sendFile(
  HttpRequest request,
  String path, {
  required String cacheControl,
  String? digest,
}) async {
  final RandomAccessFile handle;
  try {
    handle = await File(path).open();
  } on PathNotFoundException {
    throw NotFoundException();
  }
  // Everything below reads through this one handle: replacing the file
  // meanwhile cannot mix the length of one version with the bytes of another.
  try {
    final length = await handle.length();
    final modified = (await FileStat.stat(path)).modified.toUtc();
    var etag = digest != null
        ? '"$digest"'
        : 'W/"${length.toRadixString(16)}-'
              '${modified.microsecondsSinceEpoch.toRadixString(16)}"';

    final response = request.response;
    final headers = response.headers;
    response.statusCode = HttpStatus.ok;
    headers.contentType = contentTypeFor(path);
    final delivery = Delivery.of(request);
    final compress = delivery.compresses(request, length: length);
    if (compress) etag = compressedEtag(etag);
    headers.set(HttpHeaders.etagHeader, etag);
    headers.set(HttpHeaders.lastModifiedHeader, HttpDate.format(modified));
    if (headers.value(HttpHeaders.cacheControlHeader) == null) {
      headers.set(HttpHeaders.cacheControlHeader, cacheControl);
    }
    Delivery.announce(request);

    if (_isUnchanged(request.headers, etag, modified)) {
      return writeNotModified(response);
    }

    if (!compress) {
      headers.contentLength = length;
      if (request.method != 'HEAD') {
        await response.addStream(_chunks(handle, length));
      }
      return;
    }
    headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
    if (length <= CompressedFiles.maxFileBytes) {
      final bytes = await delivery.files.of(
        path,
        etag,
        () => handle.read(length),
      );
      headers.contentLength = bytes.length;
      if (request.method != 'HEAD') response.add(bytes);
    } else {
      headers.contentLength = -1;
      if (request.method != 'HEAD') {
        await response.addStream(
          gzipStream(_chunks(handle, length), flush: false),
        );
      }
    }
  } finally {
    await handle.close();
  }
}

/// Exactly [length] bytes of [handle] — a file still growing is cut there —
/// at most 64 KiB in memory at a time.
Stream<List<int>> _chunks(RandomAccessFile handle, int length) async* {
  var left = length;
  while (left > 0) {
    final chunk = await handle.read(left < 65536 ? left : 65536);
    if (chunk.isEmpty) return; // shrank: the short body fails the transfer
    left -= chunk.length;
    yield chunk;
  }
}

/// Conditional GET: `If-None-Match` decides alone when present, otherwise
/// `If-Modified-Since` with its one-second resolution.
bool _isUnchanged(HttpHeaders headers, String etag, DateTime modified) {
  if (matchesEtag(headers, etag) case final matches?) return matches;
  final since = headers.ifModifiedSince;
  if (since == null) return false;
  return modified.millisecondsSinceEpoch ~/ 1000 <=
      since.millisecondsSinceEpoch ~/ 1000;
}
