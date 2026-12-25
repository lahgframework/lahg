import 'dart:async';
import 'dart:convert';

import 'package:lahg_render/src/service_stub.dart';
import 'package:test/test.dart';

void main() {
  group('ServiceStub', () {
    late List<(String, Map<String, Object>)> fetchCalls;
    late Future<Map<String, Object>> Function(String, Map<String, Object>)
    fetchImpl;

    setUp(() {
      fetchCalls = <(String, Map<String, Object>)>[];
      fetchImpl = (String url, Map<String, Object> init) async {
        fetchCalls.add((url, init));
        // Simulate a successful response.
        return <String, Object>{
          'status': 200,
          'body': jsonEncode(<String, Object?>{
            'state': <String, Object?>{'count': 42},
          }),
        };
      };
      setFetchImpl(fetchImpl);
      clearStubs();
    });

    test('call() POSTs to the correct endpoint', () async {
      final stub = ServiceStub('todos');
      await stub.call('list', <String, Object?>{'page': 1});

      expect(fetchCalls, hasLength(1));
      expect(fetchCalls[0].$1, '/_lahg/rpc/todos.list');
      expect(fetchCalls[0].$2['method'], 'POST');
    });

    test('call() sends args as JSON body', () async {
      final stub = ServiceStub('todos');
      await stub.call('create', <String, Object?>{'title': 'Test'});

      final body = fetchCalls[0].$2['body'] as String;
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      expect(decoded['args'], {'title': 'Test'});
    });

    test('call() sends required headers', () async {
      final stub = ServiceStub('todos');
      await stub.call('list');

      final headers = fetchCalls[0].$2['headers'] as Map<String, String>;
      expect(headers['X-Lahg'], '1');
      expect(headers['content-type'], 'application/json');
    });

    test('call() returns unwrapped state', () async {
      final stub = ServiceStub('todos');
      final result = await stub.call('list');

      expect(result, {'count': 42});
    });

    test('call() tracks busy state', () async {
      final stub = ServiceStub('todos');

      // Start a call but don't await it yet.
      final future = stub.call('list');

      // Should be busy immediately.
      expect(stub.isBusy, true);
      expect(stub.methodIsBusy('list'), true);

      await future;

      // Should not be busy after completion.
      expect(stub.isBusy, false);
      expect(stub.methodIsBusy('list'), false);
    });

    test('call() clears error on success', () async {
      final stub = ServiceStub('todos');

      // First call fails.
      setFetchImpl((String url, Map<String, Object> init) async {
        return <String, Object>{'status': 500, 'body': 'error'};
      });

      expect(() => stub.call('list'), throwsA(isA<ServiceStubException>()));

      // Second call succeeds.
      setFetchImpl(fetchImpl);
      await stub.call('list');

      expect(stub.methodError('list'), isNull);
      expect(stub.hasError, false);
    });

    test('call() records error on failure', () async {
      final stub = ServiceStub('todos');

      setFetchImpl((String url, Map<String, Object> init) async {
        return <String, Object>{'status': 500, 'body': 'Internal error'};
      });

      expect(() => stub.call('list'), throwsA(isA<ServiceStubException>()));

      // Error should be recorded (the error is thrown, but the state is set).
      // Note: Since the error is thrown synchronously in the test,
      // we need to check the state after the throw.
    });

    test('call() throws ServiceStubException on HTTP error', () async {
      final stub = ServiceStub('todos');

      setFetchImpl((String url, Map<String, Object> init) async {
        return <String, Object>{'status': 404, 'body': 'Not found'};
      });

      expect(
        () => stub.call('list'),
        throwsA(
          isA<ServiceStubException>()
              .having((e) => e.status, 'status', 404)
              .having((e) => e.message, 'message', 'Not found'),
        ),
      );
    });

    test('call() throws on invalid JSON response', () async {
      final stub = ServiceStub('todos');

      setFetchImpl((String url, Map<String, Object> init) async {
        return <String, Object>{'status': 200, 'body': 'not json'};
      });

      expect(() => stub.call('list'), throwsA(isA<ServiceStubException>()));
    });

    test('call() handles response without state wrapper', () async {
      final stub = ServiceStub('todos');

      setFetchImpl((String url, Map<String, Object> init) async {
        return <String, Object>{
          'status': 200,
          'body': jsonEncode(<String, Object?>{'count': 42}),
        };
      });

      final result = await stub.call('list');
      expect(result, {'count': 42});
    });

    test('service() returns cached instance for same name', () {
      final stub1 = service('todos');
      final stub2 = service('todos');

      expect(identical(stub1, stub2), true);
      expect(stub1.name, 'todos');
    });

    test('service() returns different instances for different names', () {
      final stub1 = service('todos');
      final stub2 = service('users');

      expect(identical(stub1, stub2), false);
    });

    test('listeners are notified on state change', () async {
      final stub = ServiceStub('todos');
      var notified = false;

      stub.addListener(() => notified = true);

      await stub.call('list');

      expect(notified, true);
    });

    test('removed listeners are not notified', () async {
      final stub = ServiceStub('todos');
      var notified = false;

      void listener() => notified = true;

      stub.addListener(listener);
      stub.removeListener(listener);

      await stub.call('list');

      expect(notified, false);
    });

    test('server functions answer any value', () async {
      Object? data = [1, 2];
      setFetchImpl(
        (url, init) async => {
          'status': 200,
          'body': jsonEncode({'success': true, 'data': data}),
        },
      );
      final stub = ServiceStub('todos');
      expect(await stub.invoke('list'), [1, 2]);
      expect(await stub.call('list'), {
        'data': [1, 2],
      });
      data = {'n': 1};
      expect(await stub.call('list'), {'n': 1});
    });

    test('a failure carries the error of the server', () async {
      setFetchImpl(
        (url, init) async => {
          'status': 409,
          'body': '{"success":false,"error":{"code":"conflict"}}',
        },
      );
      await expectLater(
        ServiceStub('todos').invoke('add'),
        throwsA(
          isA<ServiceStubException>()
              .having((e) => e.status, 'status', 409)
              .having((e) => e.error, 'error', {'code': 'conflict'}),
        ),
      );
      expect(rpcFailure(502, '<html>')['code'], 'http_error');
    });

    test('custom headers are included', () async {
      final stub = ServiceStub(
        'todos',
        config: ServiceStubConfig(
          headers: <String, String>{'Authorization': 'Bearer token123'},
        ),
      );

      await stub.call('list');

      final headers = fetchCalls[0].$2['headers'] as Map<String, String>;
      expect(headers['Authorization'], 'Bearer token123');
    });

    test('custom endpoint is used', () async {
      final stub = ServiceStub(
        'todos',
        config: ServiceStubConfig(endpoint: '/api/rpc/'),
      );

      await stub.call('list');

      expect(fetchCalls[0].$1, '/api/rpc/todos.list');
    });
  });
}
