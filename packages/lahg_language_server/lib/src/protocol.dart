/// JSON-RPC 2.0 over a byte stream, framed as the Language Server Protocol
/// asks: a `Content-Length` header, a blank line, a JSON body.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show stderr;
import 'dart:typed_data';

/// An answer other than a result.
class RpcError implements Exception {
  const RpcError(this.code, this.message);

  static const int parseError = -32700;
  static const int methodNotFound = -32601;
  static const int invalidParams = -32602;
  static const int internalError = -32603;
  static const int notInitialized = -32002;

  final int code;
  final String message;
}

/// One end of a JSON-RPC connection.
class RpcConnection {
  RpcConnection(this._input, this._output);

  final Stream<List<int>> _input;
  final void Function(List<int> bytes) _output;

  /// Messages above this size are refused rather than buffered.
  static const int maxMessageBytes = 64 << 20;

  /// Answers every message with [handle] until the input ends.
  ///
  /// `id` is `null` for a notification, whose result is dropped.
  Future<void> listen(
    FutureOr<Object?> Function(String method, Object? params, {Object? id})
    handle,
  ) async {
    await for (final body in _messages()) {
      final Object? message;
      try {
        message = jsonDecode(utf8.decode(body));
      } on FormatException {
        _send({
          'id': null,
          'error': {'code': RpcError.parseError, 'message': 'invalid JSON'},
        });
        continue;
      }
      if (message is! Map<String, Object?>) continue;
      final id = message['id'];
      final method = message['method'];
      if (method is! String) continue; // a response; nothing is ever asked
      try {
        final result = await handle(method, message['params'], id: id);
        if (id != null) _send({'id': id, 'result': result});
      } on RpcError catch (error) {
        if (id == null) continue;
        _send({
          'id': id,
          'error': {'code': error.code, 'message': error.message},
        });
      } catch (error, stackTrace) {
        // One request that goes wrong must not end the editor's session.
        stderr.writeln('lahg language server: $method: $error\n$stackTrace');
        if (id == null) continue;
        _send({
          'id': id,
          'error': {'code': RpcError.internalError, 'message': '$error'},
        });
      }
    }
  }

  void notify(String method, Object? params) =>
      _send({'method': method, 'params': params});

  void _send(Map<String, Object?> message) {
    final body = utf8.encode(jsonEncode({'jsonrpc': '2.0', ...message}));
    _output(ascii.encode('Content-Length: ${body.length}\r\n\r\n'));
    _output(body);
  }

  Stream<Uint8List> _messages() async* {
    var buffer = Uint8List(0);
    int? length;
    await for (final chunk in _input) {
      buffer =
          (BytesBuilder(copy: false)
                ..add(buffer)
                ..add(chunk))
              .takeBytes();
      while (true) {
        if (length == null) {
          final end = _headerEnd(buffer);
          if (end < 0) break;
          final header = ascii.decode(
            buffer.sublist(0, end),
            allowInvalid: true,
          );
          final match = RegExp(
            r'^content-length:\s*(\d+)\s*$',
            caseSensitive: false,
            multiLine: true,
          ).firstMatch(header);
          final size = int.tryParse(match?.group(1) ?? '');
          if (size == null || size > maxMessageBytes) {
            // Without a length there is no telling where the next one begins.
            throw const FormatException('invalid message header');
          }
          length = size;
          buffer = Uint8List.sublistView(buffer, end + 4);
        }
        if (buffer.length < length) break;
        yield Uint8List.sublistView(buffer, 0, length);
        buffer = Uint8List.sublistView(buffer, length);
        length = null;
      }
    }
  }

  static int _headerEnd(Uint8List bytes) {
    for (var i = 0; i + 3 < bytes.length; i++) {
      if (bytes[i] == 13 &&
          bytes[i + 1] == 10 &&
          bytes[i + 2] == 13 &&
          bytes[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }
}
