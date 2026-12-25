/// RPC: the third interaction layer — an island event that needs the server
/// (a database, a rule the browser must not decide) calls a registered Dart
/// action and receives the island's full new state back as JSON.
///
/// Two transport doors, one registry:
///
/// * `POST /_lahg/rpc/<name>` — a real code-first route, so a wrong method
///   answers `405 Allow`, middleware sees it, and an unknown name is a plain
///   `404` from routing;
/// * `POST /_lahg/rpc` with `{"name": ..., "args": {...}}` — a single
///   dispatcher checked in `Lahg._route` before routing, for clients that
///   prefer one URL.
///
/// Both answer `{"state": {...}}` on success and the `ApiException` JSON
/// envelope on failure; `Lahg.rpc` is the only way in.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart' show LahgException;

import 'errors.dart';
import 'request.dart';
// Forward reference: ServiceRegistry is defined in service.dart, which
// imports this file. Dart resolves circular imports fine as long as the
// types are visible.
import 'service.dart' show ServiceRegistry;

/// The single-dispatcher door: `POST {"name": ..., "args": {...}}`.
const String rpcDispatcherUrl = '/_lahg/rpc';

/// The per-name door: `POST /_lahg/rpc/<name>` with `{"args": {...}}`.
const String rpcPrefix = '/_lahg/rpc/';

/// One RPC call: the action name, its arguments and the request it came in
/// on (headers, cookies, client address — everything a handler may need).
///
/// Handlers can also call **other services** through [callService]:
///
/// ```dart
/// lahg.service('todos', (s) {
///   s.method('create', (call) async {
///     final user = await call.callService('auth', 'verify', {
///       'token': call.args['token'],
///     });
///     // ... create the todo for user['user']['id']
///   });
/// });
/// ```
class RpcRequest {
  RpcRequest({
    required this.name,
    required this.args,
    required this.request,
    ServiceRegistry? services,
  }) : _services = services;

  /// The registered action name (`todos.refresh`).
  final String name;

  /// Arguments decoded from the request body — the island's
  /// `rpc('name', args)` expression, evaluated in the browser before send.
  final Map<String, Object?> args;

  /// The underlying request.
  final HttpRequest request;

  /// The service registry for inter-service calls, or `null` when the
  /// registry is not wired in.
  final ServiceRegistry? _services;

  /// Calls another service's method and returns its result.
  ///
  /// This is the inter-service RPC path from the architecture diagram:
  /// the Dart Server forwards to Auth Service, which forwards to the DB.
  /// Within one process this is a direct call, but the shape matches what
  /// a networked deployment would do — swap the transport, not the code.
  ///
  /// ```dart
  /// final result = await call.callService('auth', 'verify', {'token': token});
  /// final user = (result['user'] as Map);
  /// ```
  ///
  /// Throws [ApiException] `404 unknown_service` when the service does not
  /// exist, or `404 unknown_method` when the method is not registered.
  Future<Map<String, Object?>> callService(
    String serviceName,
    String method,
    Map<String, Object?> args,
  ) async {
    final registry = _services;
    if (registry == null) {
      throw ApiException(
        status: 500,
        code: 'no_service_registry',
        message: 'service registry is not available in this context',
      );
    }
    final service = registry[serviceName];
    if (service == null) {
      throw ApiException(
        status: 404,
        code: 'unknown_service',
        message: 'no service named "$serviceName"',
      );
    }
    final handler = service.methods[method];
    if (handler == null) {
      throw ApiException(
        status: 404,
        code: 'unknown_method',
        message: 'service "$serviceName" has no method "$method"',
      );
    }
    return handler(
      RpcRequest(
        name: '$serviceName.$method',
        args: args,
        request: request,
        services: registry,
      ),
    );
  }
}

/// A server-side action an island may call:
///
/// ```dart
/// lahg.rpc('todos.toggle', (call) async {
///   toggleTodo(int.parse(call.args['id'] as String));
///   return {'todos': allTodos()};   // full island state → rebind
/// });
/// ```
///
/// The returned map is written as `{"state": ...}`; the runtime assigns it
/// over the island's live state, so **the server is the source of truth** —
/// a partial or stale client state cannot survive a round trip.
typedef RpcHandler = FutureOr<Map<String, Object?>> Function(RpcRequest call);

/// Registered actions plus the two doors that reach them.
class RpcRegistry {
  /// Actions by name, in registration order.
  final Map<String, RpcHandler> handlers = <String, RpcHandler>{};

  /// The service registry this registry feeds into, set by [ServiceRegistry]
  /// at construction so every [RpcRequest] can make inter-service calls.
  ServiceRegistry? services;

  /// Whether [name] has a handler.
  bool contains(String name) => handlers.containsKey(name);

  /// Registered action names.
  Iterable<String> get names => handlers.keys;

  /// Registers [handler] under [name].
  ///
  /// The name is a URL-safe path segment — letters, digits, `.`, `_`, `-`,
  /// starting with a letter or digit — so it can travel in
  /// `/_lahg/rpc/<name>` unchanged. Registering the same name twice throws a
  /// [LahgException], matching how duplicate routes behave.
  void register(String name, RpcHandler handler) {
    if (!_namePattern.hasMatch(name)) {
      throw LahgException(
        'invalid RPC action name "$name": '
        'letters, digits, ".", "_" and "-" only, starting alphanumeric',
      );
    }
    if (handlers.containsKey(name)) {
      throw LahgException('duplicate RPC action "$name"');
    }
    handlers[name] = handler;
  }

  static final RegExp _namePattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

  /// The per-name door: reads `{"args": {...}}`, runs [name]'s handler and
  /// writes `{"state": ...}`.
  Future<void> serveNamed(HttpRequest request, String name) async {
    _requireJson(request);
    final state = await run(request, name);
    _writeState(request, state);
  }

  /// The dispatcher door: reads `{"name": ..., "args": {...}}`, runs that
  /// action and writes `{"state": ...}`.
  Future<void> serveDispatch(HttpRequest request) async {
    _requireJson(request);
    final body = await request.json();
    if (body is! Map) {
      throw ApiException(
        status: HttpStatus.badRequest,
        code: 'invalid_body',
        message: 'dispatcher body must be {"name": ..., "args": {...}}',
      );
    }
    final name = body['name'];
    if (name is! String || name.isEmpty) {
      throw ApiException(
        status: HttpStatus.badRequest,
        code: 'missing_action',
        message: 'dispatcher body needs a "name"',
      );
    }
    final state = await run(request, name, args: _argsOf(body));
    _writeState(request, state);
  }

  /// Refuses a call that is not declared `application/json`.
  ///
  /// This is the CSRF guard: another site can make a browser send
  /// `text/plain`, a form or an undeclared body with the user's cookies, but
  /// JSON forces a CORS preflight, which only an allowed origin passes.
  static void _requireJson(HttpRequest request) {
    if (request.headers.contentType?.mimeType == 'application/json') return;
    throw ApiException(
      status: HttpStatus.unsupportedMediaType,
      code: 'unsupported_media_type',
      message: 'RPC calls must send Content-Type: application/json',
    );
  }

  /// Resolves [name] and runs its handler.
  ///
  /// [args] is used as-is (the dispatcher already parsed them); otherwise the
  /// request's `{"args": {...}}` body is read here through the shared body
  /// cache. An unknown name is a `404 unknown_action` envelope, a malformed
  /// body a `400`.
  Future<Map<String, Object?>> run(
    HttpRequest request,
    String name, {
    Map<String, Object?>? args,
  }) async {
    final handler = handlers[name];
    if (handler == null) {
      throw ApiException(
        status: HttpStatus.notFound,
        code: 'unknown_action',
        message: 'no RPC action named "$name"',
      );
    }
    args ??= _argsOf(await request.json());
    return handler(
      RpcRequest(name: name, args: args, request: request, services: services),
    );
  }

  /// `{"args": {...}}` (or the whole dispatcher body) → a string-keyed map.
  /// An absent `args` is `{}`; anything else is a typed `400`.
  static Map<String, Object?> _argsOf(Object? body) {
    if (body == null) return <String, Object?>{};
    if (body is! Map) {
      throw ApiException(
        status: HttpStatus.badRequest,
        code: 'invalid_args',
        message: 'RPC body must be a JSON object',
      );
    }
    final args = body['args'];
    if (args == null) return <String, Object?>{};
    if (args is! Map) {
      throw ApiException(
        status: HttpStatus.badRequest,
        code: 'invalid_args',
        message: '"args" must be a JSON object',
      );
    }
    return <String, Object?>{
      for (final entry in args.entries) '${entry.key}': entry.value,
    };
  }

  /// `{"state": ...}` as a complete JSON response — encoded before a byte is
  /// written, so a non-encodable value fails as a 500 instead of a truncated
  /// body.
  static void _writeState(HttpRequest request, Map<String, Object?> state) {
    final body = jsonEncode(<String, Object?>{'state': state});
    final response = request.response;
    response.statusCode = HttpStatus.ok;
    response.headers.contentType = ContentType.json;
    if (request.method != 'HEAD') response.write(body);
  }
}
