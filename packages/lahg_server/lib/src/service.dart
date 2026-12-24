/// A **Service** groups related server-side methods into one namespace,
/// each callable from the browser via RPC.
///
/// Services sit above the flat [RpcRegistry]: instead of registering
/// individual `lahg.rpc('todos.toggle', ...)` actions, you declare a
/// service once and every method becomes an RPC endpoint under
/// `/<service>.<method>`:
///
/// ```dart
/// lahg.service('todos', (s) {
///   s.method('getAll', (call) async => {'todos': await allTodos()});
///   s.method('toggle', (call) async {
///     await toggleTodo(int.parse(call.args['id'] as String));
///     return {'todos': await allTodos()};
///   });
/// });
/// ```
///
/// From `.lah` JSX an island calls a service method with the same syntax
/// as `rpc()`:
///
/// ```jsx
/// <button onClick={() => service('todos').toggle({id: todo.id})}>Toggle</button>
/// ```
///
/// The compiler recognises the pattern and emits the identical
/// `data-lahg-rpc` payload — the browser runtime needs no new machinery.
/// The action name is always `<service>.<method>`.
library;

import 'package:lahg_compiler/lahg_compiler.dart' show LahgException;

import 'rpc.dart';

/// Builds a [Service] by registering its methods.
typedef ServiceBuilder = void Function(Service service);

/// A named group of RPC-callable methods.
///
/// The [name] becomes the first segment of every action URL:
/// `POST /_lahg/rpc/<name>.<method>`.
class Service {
  Service(this.name) {
    if (!_serviceNamePattern.hasMatch(name)) {
      throw LahgException(
        'invalid service name "$name": '
        'letters, digits, ".", "_" and "-" only, starting alphanumeric',
      );
    }
  }

  /// Service namespace (`todos`, `auth`, ...).
  final String name;

  /// Method name → handler, in registration order.
  final Map<String, RpcHandler> methods = <String, RpcHandler>{};

  /// Registers [handler] under [method] within this service.
  ///
  /// The full RPC action name becomes `<name>.<method>` — e.g. service
  /// `todos` with method `toggle` mounts `POST /_lahg/rpc/todos.toggle`.
  /// A duplicate method name throws a [LahgException], matching how
  /// duplicate routes and RPC actions behave.
  Service method(String name, RpcHandler handler) {
    if (!_methodNamePattern.hasMatch(name)) {
      throw LahgException(
        'invalid service method name "$name": '
        'letters, digits, ".", "_" and "-" only, starting alphanumeric',
      );
    }
    if (methods.containsKey(name)) {
      throw LahgException(
        'duplicate method "$name" in service "${this.name}"',
      );
    }
    methods[name] = handler;
    return this;
  }

  /// Full RPC action names this service exposes (`todos.toggle`, ...).
  Iterable<String> get actionNames =>
      methods.keys.map((method) => '$name.$method');

  static final RegExp _serviceNamePattern =
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');
  static final RegExp _methodNamePattern =
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');
}

/// All registered services, keyed by name, plus the RPC registry they
/// feed into.
///
/// [Lahg.service] calls [register], which pushes every method into the
/// shared [RpcRegistry] so both the per-name door (`/_lahg/rpc/<action>`)
/// and the dispatcher door (`/_lahg/rpc`) reach them without knowing
/// anything about services.
class ServiceRegistry {
  ServiceRegistry({required RpcRegistry rpc}) : _rpc = rpc {
    // Wire the back-reference so every RpcRequest can make inter-service
    // calls through callService().
    rpc.services = this;
  }

  final RpcRegistry _rpc;
  final Map<String, Service> _services = <String, Service>{};

  /// Services by name, in registration order.
  Map<String, Service> get services => Map.unmodifiable(_services);

  /// Whether [name] has been registered.
  bool contains(String name) => _services.containsKey(name);

  /// The service named [name], or `null`.
  Service? operator [](String name) => _services[name];

  /// Registers [service]: every method becomes an RPC action
  /// `<service>.<method>` in the shared [RpcRegistry].
  ///
  /// A duplicate service name throws a [LahgException].
  void register(Service service) {
    if (_services.containsKey(service.name)) {
      throw LahgException('duplicate service "${service.name}"');
    }
    _services[service.name] = service;
    for (final entry in service.methods.entries) {
      final action = '${service.name}.${entry.key}';
      _rpc.register(action, entry.value);
    }
  }

  /// Convenience: build and register in one call.
  ///
  /// ```dart
  /// services.build('todos', (s) {
  ///   s.method('getAll', (call) async => {'todos': await allTodos()});
  /// });
  /// ```
  Service build(String name, ServiceBuilder builder) {
    final service = Service(name);
    builder(service);
    register(service);
    return service;
  }

  /// Action names of every registered service method.
  Iterable<String> get actionNames =>
      _services.values.expand((service) => service.actionNames);
}
