/// The browser-side ServiceStub — a client proxy for LAHG services.
///
/// Mirrors the server's `service('name').method(args)` shape, giving the
/// browser a programmatic API with built-in busy/error state management.
/// Works alongside `cycle.query()` for render-time queries and
/// `data-lahg-rpc` for declarative event bindings.
///
/// Usage in a component:
/// ```dart
/// function Todos(props, cycle) {
///   const stub = cycle.service('todos');
///   const result = cycle.query(() => stub.list({}), []);
///   if (result.isBusy) return <p>loading...</p>;
///   return <ul>{result.data.items.map(t => <li>{t.title}</li>)}</ul>;
/// }
/// ```
///
/// Or imperatively in an event handler:
/// ```dart
/// <button onClick={async () => {
///   await stub.toggle({id: 1});
///   await cycle.refresh();
/// }}>Toggle</button>
/// ```
library;

import 'dart:convert';

import 'package:lahg_core/lahg_core.dart';

/// Configuration for a ServiceStub instance.
class ServiceStubConfig {
  const ServiceStubConfig({
    this.endpoint = '/_lahg/rpc/',
    this.headers = const {},
  });

  /// RPC endpoint prefix (must match the server's `rpcPrefix`).
  final String endpoint;

  /// Additional headers to send with every request (e.g., auth token).
  final Map<String, String> headers;
}

/// A client-side proxy for a named service.
///
/// Each method call becomes an RPC POST to `<endpoint><service>.<method>`,
/// returning a `Future` that resolves with the response state map.
/// Busy/error state is tracked per-method and exposed via [isBusy]/[error].
class ServiceStub {
  ServiceStub(this._name, {ServiceStubConfig? config})
    : _config = config ?? const ServiceStubConfig();

  final String _name;
  final ServiceStubConfig _config;

  /// Current busy state: which method calls are in flight.
  final Set<String> _busyMethods = <String>{};

  /// Last error per method, cleared on success.
  final Map<String, String> _errors = <String, String>{};

  /// Listeners notified when busy/error state changes.
  final List<void Function()> _listeners = <void Function()>[];

  /// Whether any method call is currently in flight.
  bool get isBusy => _busyMethods.isNotEmpty;

  /// Whether any method has a pending error.
  bool get hasError => _errors.isNotEmpty;

  /// The service name this stub proxies.
  String get name => _name;

  /// Whether [method] is currently in flight.
  bool methodIsBusy(String method) => _busyMethods.contains(method);

  /// The last error for [method], or `null`.
  String? methodError(String method) => _errors[method];

  /// Adds a listener called when busy/error state changes.
  void addListener(void Function() fn) => _listeners.add(fn);

  /// Removes a listener.
  void removeListener(void Function() fn) => _listeners.remove(fn);

  /// Calls [method] on this service with [args].
  ///
  /// Returns the response state map. On error, records the error and
  /// rethrows so callers can catch it.
  ///
  /// The answer of a server function may be any JSON value; use [invoke] to
  /// get it as it is. Here one that is no object arrives as `{'data': it}`.
  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?> args = const <String, Object?>{},
  ]) async {
    final answer = await invoke(method, args);
    return answer is Map
        ? answer.map((k, v) => MapEntry('$k', v))
        : <String, Object?>{'data': answer};
  }

  /// Calls [method] with [args] and returns what it answered: any JSON value
  /// for a server function, the state map for an action.
  Future<Object?> invoke(
    String method, [
    Map<String, Object?> args = const <String, Object?>{},
  ]) async {
    _busyMethods.add(method);
    _notify();

    try {
      final response = await _post(method, args);
      _errors.remove(method);
      return response;
    } catch (error) {
      final message = '$error';
      _errors[method] = message;
      rethrow;
    } finally {
      _busyMethods.remove(method);
      _notify();
    }
  }

  /// Convenience: POST to `<endpoint><service>.<method>`.
  Future<Object?> _post(String method, Map<String, Object?> args) async {
    final url = '${_config.endpoint}$_name.$method';
    final body = jsonEncode(<String, Object?>{'args': args});

    final init = <String, Object>{
      'method': 'POST',
      'headers': <String, String>{
        'X-Lahg': '1',
        'content-type': 'application/json',
        ..._config.headers,
      },
      'body': body,
    };

    // Use the global fetch (available in all modern browsers).
    final response = await _fetch(url, init);
    final status = response['status'] as int;
    final text = response['body'] as String;

    if (status < 200 || status >= 300) {
      throw ServiceStubException(status, text);
    }

    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw ServiceStubException(status, 'Response is not valid JSON');
    }
    if (decoded is! Map) {
      throw ServiceStubException(status, 'Response is not a JSON object');
    }

    // A server function answers {"success": true, "data": ...}, an action
    // {"state": {...}} — unwrap either.
    if (decoded['success'] == true) return decoded['data'];
    if (decoded['state'] case final Map<Object?, Object?> state) return state;

    // Some endpoints return the state directly.
    return decoded;
  }

  void _notify() {
    for (final fn in List.of(_listeners)) {
      try {
        fn();
      } catch (_) {
        // Listener errors are non-fatal.
      }
    }
  }

  /// Calls `fetch` and returns `{status, body}`.
  /// Uses a microtask-friendly approach for Dart-to-JS interop.
  Future<Map<String, Object>> _fetch(String url, Map<String, Object> init) {
    // In a real browser this would call window.fetch; we use a callback
    // pattern that works with dart:js_interop's package:web.
    return _browserFetch(url, init);
  }
}

/// Exception thrown on HTTP errors or malformed responses.
///
/// Extends [FrameworkException] from `package:lahg_core` so browser-side
/// failures share the framework error shape (stable `code`, `message`,
/// optional `cause`) with server-side errors.
class ServiceStubException extends FrameworkException {
  ServiceStubException(this.status, String message)
    : super(message, code: 'LAHG_RENDER2001');

  /// HTTP status of the failed RPC call (0 when the response was malformed).
  final int status;

  /// The server's `error` object (`{code, message, details}`), or `null` when
  /// the answer was not one.
  late final Map<String, Object?>? error = rpcError(message);

  @override
  String toString() => 'ServiceStubException($status): $message';
}

/// The `error` object of a failed answer's [body], or `null`.
Map<String, Object?>? rpcError(String body) {
  try {
    final decoded = jsonDecode(body);
    final error = decoded is Map ? decoded['error'] : null;
    return error is Map ? error.map((k, v) => MapEntry('$k', v)) : null;
  } on FormatException {
    return null;
  }
}

/// What an island is told about a failed call: always `code`, `message`,
/// `status` and `fields` (messages by field, empty unless the input was not
/// valid), so a page can read them without checking.
Map<String, Object?> rpcFailure(int status, String body) {
  final error = rpcError(body);
  final details = error?['details'];
  final fields = details is Map ? details['fields'] : null;
  return <String, Object?>{
    'code': error?['code'] ?? (status == 0 ? 'network_error' : 'http_error'),
    'message':
        error?['message'] ??
        (status == 0
            ? 'The server cannot be reached'
            : 'The request failed ($status)'),
    'status': status,
    'fields': fields is Map ? fields : const <String, Object?>{},
  };
}

/// Browser fetch implementation — injected via [setFetchImpl] for testability.
/// Defaults to a no-op that throws (indicating no browser context).
Future<Map<String, Object>> Function(String url, Map<String, Object> init)
_browserFetch = (String url, Map<String, Object> init) {
  throw StateError(
    'ServiceStub: no fetch implementation set. '
    'Call setFetchImpl() with a browser fetch function.',
  );
};

/// Sets the underlying fetch implementation. Called by the runtime at startup.
void setFetchImpl(
  Future<Map<String, Object>> Function(String url, Map<String, Object> init)
  impl,
) {
  _browserFetch = impl;
}

/// Global registry of ServiceStub instances, keyed by service name.
final Map<String, ServiceStub> _stubs = <String, ServiceStub>{};

/// Returns the ServiceStub for [name], creating it if needed.
///
/// Multiple calls with the same name return the same instance, so
/// busy/error state is shared across the app.
ServiceStub service(String name, {ServiceStubConfig? config}) {
  return _stubs.putIfAbsent(name, () => ServiceStub(name, config: config));
}

/// Clears all registered stubs (for testing).
void clearStubs() {
  _stubs.clear();
}
