import 'package:lahg_validation/lahg_validation.dart';
import 'package:test/test.dart';

Map<String, String> _errors(Validator<Object?> field, Object? value) =>
    field.validate(value).errors;

void main() {
  test('converts what is valid', () {
    final note = Field.object({
      'title': Field.string(min: 1, max: 5, trim: true),
      'stars': Field.integer(min: 0, max: 5).withDefault(0),
      'price': Field.number(),
      'done': Field.boolean(),
      'tags': Field.list(Field.string(max: 3), max: 2),
      'note': Field.string().optional(),
    });
    expect(
      note.parse({
        'title': ' a ',
        'price': 1,
        'done': true,
        'tags': <Object?>[],
      }),
      {
        'title': 'a',
        'stars': 0,
        'price': 1.0,
        'done': true,
        'tags': <String>[],
      },
    );
    expect(
      note.validate({
        'title': 'a',
        'price': '2.5',
        'done': 'on',
        'tags': ['x'],
        'stars': '3',
      }, fromText: true).value,
      {
        'title': 'a',
        'price': 2.5,
        'done': true,
        'tags': ['x'],
        'stars': 3,
      },
    );
  });

  test('names every problem by its path', () {
    final order = Field.object({
      'to': Field.object({'city': Field.string(min: 1)}),
      'lines': Field.list(Field.object({'count': Field.integer(min: 1)})),
    });
    expect(
      _errors(order, {
        'to': {'city': ''},
        'lines': [
          {'count': 1},
          {'count': 0},
          {'count': 'x', 'more': 1},
        ],
        'isAdmin': true,
      }),
      {
        'to.city': 'must not be empty',
        'lines[1].count': 'must be at least 1',
        'lines[2].count': 'must be a whole number',
        'lines[2].more': 'is not expected',
        'isAdmin': 'is not expected',
      },
    );
  });

  test('throws the problems, but never the value', () {
    expect(
      () =>
          Field.object({'password': Field.string(min: 8)})
              .parse({'password': 'hunter2'}),
      throwsA(
        isA<ValidationException>()
            .having((e) => e.errors, 'errors', {
              'password': 'must have at least 8 characters',
            })
            .having((e) => '$e', 'text', isNot(contains('hunter2'))),
      ),
    );
    final invalid = Field.integer().validate('x');
    expect(invalid.isValid, isFalse);
    expect(() => invalid.value, throwsA(isA<ValidationException>()));
  });

  test('email addresses', () {
    final email = Field.email();
    for (final good in ['a@b.co', ' first.last+tag@mail.example.org ']) {
      expect(email.parse(good), good.trim());
    }
    for (final bad in [
      '', 'a', 'a@b', '@b.co', 'a@b..co', 'a@-b.co', 'a b@c.de', 1, //
      'a@b.co\n<script>', '${'a' * 250}@b.co',
    ]) {
      expect(_errors(email, bad), {'': 'must be an email address'});
    }
    expect(_errors(email, null), {'': 'must be an email address'});
  });

  test('dates that exist', () {
    final date = Field.date(min: DateTime.utc(2024), max: DateTime.utc(2025));
    expect(date.parse('2024-02-29'), DateTime.utc(2024, 2, 29));
    for (final (value, message) in [
      ('2025-02-30', 'must be a date, like 2026-01-31'),
      ('2025-13-01', 'must be a date, like 2026-01-31'),
      ('2024-2-1', 'must be a date, like 2026-01-31'),
      ('2023-12-31', 'must not be before 2024-01-01'),
      ('2025-01-02', 'must not be after 2025-01-01'),
    ]) {
      expect(_errors(date, value), {'': message});
    }
  });

  test('one of several forms, and free keys', () {
    final id = Field.anyOf<Object>([Field.integer(), Field.string(min: 3)]);
    expect(id.parse(7), 7);
    expect(id.parse('abc'), 'abc');
    expect(_errors(id, 'ab'), {'': 'has none of the accepted forms'});
    final scores = Field.record(Field.integer(), max: 2);
    expect(scores.parse({'a': 1}), {'a': 1});
    expect(_errors(scores, {'a': 'x'}), {'a': 'must be a whole number'});
    expect(_errors(scores, {'a': 1, 'b': 2, 'c': 3}), {
      '': 'must have at most 2 entries',
    });
  });

  group('schemas', () {
    final account = Field.object({
      'email': Field.email(),
      'name': Field.string(min: 1),
    });
    final signUp = account
        .extend({'password': Field.string(min: 8), 'again': Field.string()})
        .refine(
          'again',
          (v) => v['again'] == v['password'] ? null : 'does not match',
        );
    const valid = {
      'email': 'a@b.co',
      'name': 'A',
      'password': '12345678',
      'again': '12345678',
    };

    test('extend, with rules about several fields', () {
      expect(signUp.parse(valid), valid);
      expect(_errors(signUp, {...valid, 'again': 'x'}), {
        'again': 'does not match',
      });
      // Not before the fields are valid by themselves.
      expect(_errors(signUp, {...valid, 'password': 'x', 'again': 'y'}), {
        'password': 'must have at least 8 characters',
      });
      expect(account.fields.keys, ['email', 'name']);
    });

    test('rules stay when a schema is extended', () {
      final more = signUp.extend({'age': Field.integer().optional()});
      expect(_errors(more, {...valid, 'again': 'x'}), {
        'again': 'does not match',
      });
    });

    test('take a part, or make it optional', () {
      expect(signUp.pick({'name'}).parse({'name': 'B'}), {'name': 'B'});
      expect(signUp.omit({'password', 'again'}).fields.keys, ['email', 'name']);
      expect(account.partial().parse(<String, Object?>{}), isEmpty);
      expect(_errors(account.partial(), {'name': ''}), {
        'name': 'must not be empty',
      });
      expect(() => account.pick({'nmae'}), throwsArgumentError);
      expect(() => account.refine('nmae', (_) => null), throwsArgumentError);
    });

    test('contain others, whose rules report below them', () {
      final outer = Field.object({'user': signUp});
      expect(
        _errors(outer, {
          'user': {...valid, 'again': 'x'},
        }),
        {'user.again': 'does not match'},
      );
    });
  });

  group('rules of your own', () {
    test('see valid values only', () {
      final seen = <String>[];
      final even = Field.string(min: 2).rule((text) {
        seen.add(text);
        return text.length.isEven ? null : 'must have an even length';
      });
      expect(_errors(even, 'a'), {'': 'must have at least 2 characters'});
      expect(seen, isEmpty);
      expect(_errors(even, 'abc'), {'': 'must have an even length'});
      expect(even.parse('ab'), 'ab');
    });

    test('replace a message', () {
      final code = Field.string(min: 4, max: 4).withMessage('is no code');
      for (final bad in [null, 1, 'abc', 'abcde']) {
        expect(_errors(code, bad), {'': 'is no code'});
      }
      expect(code.parse('abcd'), 'abcd');
    });
  });

  group('asynchronous rules', () {
    final asked = <String>[];
    final name = Field.string(min: 2).ruleAsync((name) async {
      asked.add(name);
      await Future<void>.delayed(Duration.zero);
      return name == 'taken' ? 'is taken' : null;
    });
    final form = Field.object({'name': name, 'age': Field.integer()});
    setUp(asked.clear);

    test('run when everything else is valid', () async {
      expect(await form.parseAsync({'name': 'free', 'age': 1}), {
        'name': 'free',
        'age': 1,
      });
      expect((await form.validateAsync({'name': 'taken', 'age': 1})).errors, {
        'name': 'is taken',
      });
      asked.clear();
      expect((await form.validateAsync({'name': 'taken', 'age': 'x'})).errors, {
        'age': 'must be a whole number',
      });
      expect(asked, isEmpty);
    });

    test('are not skipped silently', () {
      expect(() => form.parse({'name': 'ab', 'age': 1}), throwsStateError);
    });

    test('that fail are failures, not invalid input', () async {
      final broken = Field.string().ruleAsync(
        (_) async => throw StateError('database gone'),
      );
      await expectLater(broken.validateAsync('x'), throwsStateError);
    });

    test('survive wrapping', () async {
      final wrapped = Field.list(name.withMessage('is no name').optional());
      expect((await wrapped.validateAsync(['ab', null, 'taken'])).errors, {
        '[2]': 'is taken',
      });
    });
  });

  test('constraints for HTML fields', () {
    expect(Field.string(min: 1, max: 80).constraints, {
      'required': true,
      'maxlength': 80,
    });
    expect(Field.string(min: 2).optional().constraints, {'minlength': 2});
    expect(Field.string(pattern: RegExp(r'^\d{5}$')).constraints, {
      'pattern': r'\d{5}',
    });
    // These mean something else as an attribute.
    for (final pattern in [
      RegExp(r'\d'),
      RegExp('^a|b\$'),
      RegExp('^a\$', caseSensitive: false),
    ]) {
      expect(Field.string(pattern: pattern).constraints, isEmpty);
    }
    expect(Field.integer(min: 1).withDefault(1).constraints, {
      'type': 'number',
      'step': 1,
      'min': 1,
    });
    expect(Field.email().rule((_) => null).constraints['type'], 'email');
  });

  test('a huge invalid input gets a limited answer', () {
    final result = Field.list(Field.integer())
        .validate(List.filled(10000, 'x'));
    expect(result.errors, hasLength(Validation.maxErrors));
  });
}
