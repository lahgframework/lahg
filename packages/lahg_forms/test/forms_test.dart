import 'package:lahg_forms/lahg_forms.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

final _order = FormDefinition(
  Field.object({
    'email': Field.email(),
    'count': Field.integer(min: 1, max: 9),
    'day': Field.date().optional(),
    'size': Field.string(oneOf: {'s', 'm'}).withDefault('s'),
    'gift': Field.boolean(),
    'code': Field.string(max: 20),
  }),
  initial: {'count': 1, 'day': DateTime.utc(2026, 5, 4)},
  secrets: {'code'},
);

void main() {
  group('state', () {
    final start = _order.start({'email': 'a@b.co'});

    test('starts with what is given, as texts and booleans', () {
      expect(start.values, {
        'email': 'a@b.co', 'count': '1', 'day': '2026-05-04', //
        'size': '', 'gift': false, 'code': '',
      });
      expect((start.isDirty, start.status), (false, FormStatus.idle));
      expect(() => _order.start({'emial': ''}), throwsArgumentError);
    });

    test('values, touched, dirty', () {
      final one = start.enter('email', 'x').leave('email', 'not an address');
      expect(one.values['email'], 'x');
      expect(one.touched, {'email'});
      expect(one.dirty, {'email'});
      expect(one.errors, {'email': 'not an address'});
      // What was wrong before is no longer said while typing.
      expect(one.enter('email', 'xy').errors, isEmpty);
      expect(one.enter('email', 'a@b.co').isDirty, isFalse);
      expect(start.values['email'], 'a@b.co', reason: 'nothing changes');
      expect(one.reset().toJson(), start.toJson());
    });

    test('knows its fields', () {
      expect(() => start.enter('nope', 'x'), throwsArgumentError);
      expect(() => start.enter('gift', 'yes'), throwsArgumentError);
      expect(() => start.leave('nope'), throwsArgumentError);
    });

    test('refused, accepted', () {
      final dirty = start.enter('count', '3').enter('code', 'abc');
      final refused = dirty.refuse({'count': 'too many'}, message: 'Sorry');
      expect(refused.status, FormStatus.invalid);
      expect(refused.touched, hasLength(6));
      expect((refused.message, refused.values['count']), ('Sorry', '3'));
      expect(refused.enter('email', '').message, isNull);

      final kept = refused.accept(message: 'Saved');
      expect((kept.status, kept.message), (FormStatus.submitted, 'Saved'));
      expect((kept.initial['count'], kept.isDirty), ('3', false));
      expect(kept.errors, isEmpty);
      final cleared = dirty.accept(clear: true);
      expect(cleared.values, start.values);
      expect(dirty.without({'code'}).values['code'], '');
    });

    test('survives the way to the browser and back', () {
      final state = start.enter('count', '3').enter('gift', true);
      final back = FormState.fromJson(state.toJson(), blank: _order.start());
      expect(back.values, state.values);
      expect(back.initial, state.initial);
      expect(back.dirty, {'count', 'gift'});
      expect(state.toJson()['changes'], 2);
    });

    test('takes nothing from a client that is no field', () {
      for (final json in [
        null, 'x', <Object?>[], //
        {
          'values': {'isAdmin': true, 'count': 5, 'gift': 'yes', 'email': 7},
        },
        {
          'values': 'x',
          'touched': ['email'],
          'initial': 3,
        },
        {
          'touched': {'isAdmin': true},
        },
      ]) {
        final state = FormState.fromJson(json, blank: _order.start());
        expect(state.toJson(), _order.start().toJson(), reason: '$json');
      }
    });
  });

  group('definition', () {
    test('converts what was entered', () async {
      final state = _order
          .start()
          .enter('email', ' a@b.co ')
          .enter('count', '2')
          .enter('day', '');
      final result = await _order.check(state);
      // Left empty: the optional one is missing, the other has its default.
      expect(result.value, {
        'email': 'a@b.co',
        'count': 2,
        'size': 's',
        'gift': false,
        'code': '', //
      });
      final wrong = await _order.check(state.enter('count', 'x'));
      expect(wrong.errors, {'count': 'must be a whole number'});
    });

    test('gives pages the state and the HTML attributes', () {
      final props = _order.props();
      expect((props['state']! as Map)['status'], 'idle');
      final fields = props['fields']! as Map;
      expect(fields['email'], containsPair('type', 'email'));
      expect(fields['count'], containsPair('max', 9));
      expect(fields['gift'], {'type': 'checkbox'});
      expect(fields['day'], isNot(contains('required')));
    });

    test('refuses what a form cannot hold', () {
      expect(
        () => FormDefinition(Field.object({'a': Field.object({})})),
        throwsArgumentError,
      );
      expect(
        () => FormDefinition(Field.object({}), secrets: {'a'}),
        throwsArgumentError,
      );
    });
  });

  group('server function', () {
    final got = <Object?>[];
    late TestClient client;
    setUp(() async {
      got.clear();
      final server = await serveFiles(
        {},
        routes: (app) => app.formFunction(
          'order',
          _order,
          access: Access.public,
          onSubmit: (context, values) {
            got.add(values['count']);
            return switch (values['count']) {
              2 => const FormResult.done(message: 'Thanks', clear: true),
              3 => const FormResult.invalid({'count': 'only two are left'}),
              4 => const FormResult.invalid({}, message: 'We are closed'),
              5 => throw ValidationException({'email': 'is blocked'}),
              6 => throw StateError('no database'),
              _ => const FormResult.done(),
            };
          },
        ),
      );
      client = server.client();
    });

    Future<TestResponse> send(FormState state) =>
        client.call('order', {'form': state.toJson()});

    FormState order(String count) => _order
        .start()
        .enter('email', 'a@b.co')
        .enter('count', count)
        .enter('code', 'hunter2');

    test('does not run before everything is valid', () async {
      final answer = (await send(order('0').enter('email', 'x'))).data! as Map;
      expect(answer['status'], 'invalid');
      expect(answer['errors'], {
        'email': 'must be an email address',
        'count': 'must be at least 1',
      });
      expect(got, isEmpty);
    });

    test('answers with the next state', () async {
      final done = (await send(order('2'))).data! as Map;
      expect((done['status'], done['message']), ('submitted', 'Thanks'));
      expect((done['values'] as Map)['email'], '');
      final kept = (await send(order('1'))).data! as Map;
      expect((kept['values'] as Map)['email'], 'a@b.co');
      expect(kept['changes'], 0);
      final refused = (await send(order('3'))).data! as Map;
      expect(refused['errors'], {'count': 'only two are left'});
      expect((refused['values'] as Map)['count'], '3');
      final closed = (await send(order('4'))).data! as Map;
      expect(
        (closed['status'], closed['message']),
        ('invalid', 'We are closed'),
      );
      final blocked = (await send(order('5'))).data! as Map;
      expect(blocked['errors'], {'email': 'is blocked'});
    });

    test('never sends a secret back', () async {
      for (final count in ['0', '1', '2', '3', '4', '5']) {
        expect((await send(order(count))).body, isNot(contains('hunter2')));
      }
    });

    test('a failure is one', () async {
      final answer = await send(order('6'));
      expect(answer.status, 500);
      expect(answer.body, isNot(contains('database')));
    });

    test('bears whatever is sent', () async {
      for (final input in [
        <String, Object?>{},
        {'form': null},
        {'form': 'x'},
        {'form': <String, Object?>{}, 'more': 1},
        {
          'form': {'values': <Object?>[]},
        },
      ]) {
        final answer = await client.call('order', input);
        expect(answer.status, anyOf(200, 422), reason: '$input');
      }
      expect(got, isEmpty);
    });
  });
}
