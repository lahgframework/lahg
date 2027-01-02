/// How a finished body travels: compression and validators.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'cache_policy.dart';

/// What the server that answers a request may do to its body.
class Delivery {
  Delivery({this.compression = false, this.etags = false});

  /// Whether bodies are compressed for clients that accept gzip.
  final bool compression;

  /// Whether complete answers get an `ETag`.
  final bool etags;

  /// Compressed static files.
  final CompressedFiles files = CompressedFiles();

  /// Smaller bodies fit in one packet either way.
  static const int minCompressedBytes = 1024;

  /// Larger ones are compressed while they are sent, not before.
  static const int maxCompressedAtOnce = 256 * 1024;

  /// Larger ones are not worth hashing to maybe save a transfer.
  static const int maxHashedBytes = 1024 * 1024;

  static final Expando<Delivery> _byRequest = Expando('lahg.delivery');
  static final Delivery _plain = Delivery();

  static Delivery of(HttpRequest request) => _byRequest[request] ?? _plain;

  void attach(HttpRequest request) => _byRequest[request] = this;

  /// Called before an answer is sent.
  final List<void Function(HttpRequest request)> beforeSend = [];

  static final Expando<bool> _hooksFailed = Expando('lahg.delivery.hooks');

  /// The answer to [request] is complete but for its body: last chance to
  /// change its headers.
  static void announce(HttpRequest request) {
    final hooks = of(request).beforeSend;
    if (hooks.isEmpty || _hooksFailed[request] == true) return;
    try {
      for (final hook in hooks) {
        hook(request);
      }
    } catch (_) {
      // Not again for the error page this turns into.
      _hooksFailed[request] = true;
      rethrow;
    }
  }

  /// Whether the answer to [request] is to be compressed. Announces with
  /// `Vary` that it depends on the request, whichever way it goes.
  ///
  /// Status and headers must be set; [length] is the size when it is known.
  bool compresses(HttpRequest request, {int? length}) {
    final headers = request.response.headers;
    if (!compression ||
        (length != null && length < minCompressedBytes) ||
        request.response.statusCode == HttpStatus.partialContent ||
        !isCompressible(headers.contentType) ||
        headers.value(HttpHeaders.contentEncodingHeader) != null ||
        (headers.value(HttpHeaders.cacheControlHeader) ?? '').contains(
          'no-transform',
        )) {
      return false;
    }
    _varyByEncoding(headers);
    return acceptsGzip(request.headers);
  }
}

void _varyByEncoding(HttpHeaders headers) {
  final vary = headers[HttpHeaders.varyHeader] ?? const [];
  final known = vary
      .expand((line) => line.split(','))
      .map((name) => name.trim().toLowerCase());
  if (known.contains('accept-encoding') || known.contains('*')) return;
  headers.add(HttpHeaders.varyHeader, 'Accept-Encoding');
}

/// Whether content of [type] gets smaller. Images, fonts and archives in
/// common use are compressed already; an event stream must not be held up.
bool isCompressible(ContentType? type) {
  if (type == null) return false;
  final mime = type.mimeType;
  if (type.primaryType == 'text') return mime != 'text/event-stream';
  return _compressible.contains(mime) ||
      mime.endsWith('+json') ||
      mime.endsWith('+xml');
}

const Set<String> _compressible = {
  'application/javascript',
  'application/json',
  'application/wasm',
  'application/xml',
  'font/otf',
  'font/ttf',
};

/// Whether the client behind [headers] takes gzip, and does not prefer the
/// body as it is.
bool acceptsGzip(HttpHeaders headers) {
  double? gzip, any, identity;
  for (final item
      in (headers[HttpHeaders.acceptEncodingHeader] ?? const <String>[]).expand(
        (line) => line.split(','),
      )) {
    final parts = item.split(';');
    var quality = 1.0;
    for (final part in parts.skip(1)) {
      final text = part.trim().toLowerCase();
      if (text.startsWith('q=')) {
        quality = double.tryParse(text.substring(2)) ?? 0;
      }
    }
    switch (parts.first.trim().toLowerCase()) {
      case 'gzip' || 'x-gzip':
        gzip = quality;
      case 'identity':
        identity = quality;
      case '*':
        any = quality;
    }
  }
  final quality = gzip ?? any ?? 0;
  return quality > 0 && quality >= (identity ?? 0);
}

/// Whether `If-None-Match` names [etag]; `null` without that header.
bool? matchesEtag(HttpHeaders headers, String etag) {
  final match = headers[HttpHeaders.ifNoneMatchHeader];
  if (match == null) return null;
  String opaque(String tag) => tag.startsWith('W/') ? tag.substring(2) : tag;
  return match
      .expand((line) => line.split(','))
      .map((tag) => tag.trim())
      .any((tag) => tag == '*' || opaque(tag) == opaque(etag));
}

/// [etag] for the compressed form of the same content: it is a different
/// sequence of bytes, so it needs a name of its own.
String compressedEtag(String etag) =>
    '${etag.substring(0, etag.length - 1)}-gz"';

/// Turns the response into a `304`, which has no body.
void writeNotModified(HttpResponse response) {
  response.statusCode = HttpStatus.notModified;
  response.headers
    ..contentLength = -1
    ..removeAll(HttpHeaders.contentTypeHeader)
    ..removeAll(HttpHeaders.contentEncodingHeader);
}

/// Sends [body], which is complete, as the answer to [request]. Status,
/// content type and the application's headers must be set.
///
/// [identity] is what the body has in common with the other forms the same
/// answer can take: a client that has one of them is told that it is current.
///
/// `HEAD` gets the headers only.
Future<void> sendBody(
  HttpRequest request,
  List<int> body, {
  List<int>? identity,
}) async {
  final response = request.response;
  final headers = response.headers;
  final delivery = Delivery.of(request);
  CachePolicy.apply(request);
  Delivery.announce(request);
  final compress = delivery.compresses(request, length: body.length);

  if (delivery.etags && _mayHaveEtag(request, body)) {
    final digest = sha256.convert(identity ?? body).bytes.sublist(0, 16);
    var etag = '"${base64Url.encode(digest).replaceAll('=', '')}"';
    if (identity != null) etag = 'W/$etag';
    if (compress) etag = compressedEtag(etag);
    headers.set(HttpHeaders.etagHeader, etag);
    if (matchesEtag(request.headers, etag) ?? false) {
      return writeNotModified(response);
    }
  }

  var bytes = body;
  if (compress) {
    headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
    if (body.length > Delivery.maxCompressedAtOnce) {
      headers.contentLength = -1;
      if (request.method == 'HEAD') return;
      return response.addStream(gzipStream(_slices(body), flush: false));
    }
    bytes = _gzip.encode(body);
  }
  headers.contentLength = bytes.length;
  if (request.method != 'HEAD') response.add(bytes);
}

/// Level 5 is within a few percent of the default 6 and clearly faster; a
/// page is compressed for each visitor again.
const int _dynamicLevel = 5;
final GZipCodec _gzip = GZipCodec(level: _dynamicLevel);

/// Whether a client may be told that the answer to [request] is the one it
/// already has.
///
/// Personal answers are left out: they carry a new CSRF token each time, so
/// they never repeat.
bool _mayHaveEtag(HttpRequest request, List<int> body) {
  final response = request.response;
  return (request.method == 'GET' || request.method == 'HEAD') &&
      response.statusCode == HttpStatus.ok &&
      body.length <= Delivery.maxHashedBytes &&
      response.headers.value(HttpHeaders.etagHeader) == null &&
      !(response.headers.value(HttpHeaders.cacheControlHeader) ?? '').contains(
        'no-store',
      ) &&
      !CachePolicy.isPersonal(request);
}

Stream<List<int>> _slices(List<int> body) async* {
  final bytes = body is Uint8List ? body : Uint8List.fromList(body);
  for (var at = 0; at < bytes.length; at += 65536) {
    yield Uint8List.sublistView(
      bytes,
      at,
      at + 65536 < bytes.length ? at + 65536 : bytes.length,
    );
  }
}

/// [source] compressed. With [flush], everything received so far can be read
/// by the client after each event.
Stream<List<int>> gzipStream(
  Stream<List<int>> source, {
  bool flush = true,
}) async* {
  final gzip = GzipPieces();
  await for (final chunk in source) {
    final out = gzip.add(chunk, flush: flush);
    if (out.isNotEmpty) yield out;
  }
  yield gzip.close();
}

/// A gzip body made of pieces.
class GzipPieces {
  final RawZLibFilter _filter = RawZLibFilter.deflateFilter(
    gzip: true,
    level: _dynamicLevel,
  );

  List<int> add(List<int> chunk, {bool flush = true}) {
    _filter.process(chunk, 0, chunk.length);
    return _take(flush: flush);
  }

  List<int> close() => _take(end: true);

  List<int> _take({bool flush = false, bool end = false}) {
    final out = BytesBuilder(copy: false);
    var piece = _filter.processed(flush: flush, end: end);
    while (piece != null) {
      out.add(piece);
      piece = _filter.processed(flush: flush, end: end);
    }
    return out.takeBytes();
  }
}

/// Compressed static files, kept up to [maxBytes] in total; the ones asked
/// for longest ago go first.
class CompressedFiles {
  CompressedFiles({this.maxBytes = 32 * 1024 * 1024});

  final int maxBytes;

  /// Larger files are compressed while they are sent.
  static const int maxFileBytes = 1024 * 1024;

  final Map<String, ({String etag, Uint8List bytes})> _entries = {};
  final Map<(String, String), Future<Uint8List>> _pending = {};
  int _bytes = 0;

  /// The compressed content of the file at [path] in the version [etag].
  /// [read] is only called when it is not known, and once however many
  /// requests ask at the same time.
  Future<Uint8List> of(
    String path,
    String etag,
    Future<List<int>> Function() read,
  ) {
    final known = _entries.remove(path);
    if (known != null) {
      if (known.etag == etag) {
        _entries[path] = known; // now the most recent one
        return Future.value(known.bytes);
      }
      _bytes -= known.bytes.length;
    }
    return _pending[(path, etag)] ??= () async {
      try {
        final bytes = Uint8List.fromList(gzip.encode(await read()));
        final previous = _entries.remove(path);
        if (previous != null) _bytes -= previous.bytes.length;
        if (bytes.length <= maxBytes) {
          _entries[path] = (etag: etag, bytes: bytes);
          _bytes += bytes.length;
        }
        while (_bytes > maxBytes) {
          _bytes -= _entries.remove(_entries.keys.first)!.bytes.length;
        }
        return bytes;
      } finally {
        _pending.remove((path, etag))?.ignore();
      }
    }();
  }
}
