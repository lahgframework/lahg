import 'package:lahg_core/language.dart';
import 'package:test/test.dart';

void main() {
  test('numbers read like in JavaScript', () {
    expect(stringify(2.0), '2');
    const failure = {
      'code': 'conflict',
      'message': 'Try again',
      'status': 409,
      'fields': <String, Object?>{},
    };
    expect(stringify(failure), 'Try again');
    expect(stringify({'message': 'a'}), '{message: a}');
    expect(stringify(-0.0), '0');
    expect(stringify(2.5), '2.5');
    expect(stringify(18446744073709551616.0), '18446744073709552000');
    expect(stringify(1e21), '1e+21');
    expect(stringify(double.nan), 'NaN');
  });

  test('whole numbers stay whole, and do not overflow', () {
    expect(binaryOperation('+', 1, 2), isA<int>());
    expect(
      binaryOperation('*', 9223372036854775807, 2),
      18446744073709552000.0,
    );
    expect((binaryOperation('*', 0, -1)! as num).isNegative, isTrue);
  });

  test('a count from outside cannot fill the memory', () {
    for (final (method, args) in [
      ('repeat', <Object?>[1e12]),
      ('repeat', <Object?>[double.infinity]),
      ('padStart', <Object?>[1e12, 'x']),
      ('padEnd', <Object?>[1e12]),
    ]) {
      expect(() => callMethod('abc', method, args), throwsArgumentError);
    }
    expect(() => callMethod('abc', 'repeat', [-1]), throwsArgumentError);
    expect(callMethod('', 'repeat', [1e12]), '');
  });

  test('unknown methods are told from methods that return nothing', () {
    expect(callMethod('a', 'nope', []), same(noSuchMethodResult));
    expect(callMethod({'a': 1}, 'toString', []), same(noSuchMethodResult));
    expect(callMethod(null, 'trim', []), same(noSuchMethodResult));
    expect(callMethod([null], 'at', [0]), isNull);
  });

  test('toSpliced takes out and puts in, and leaves the list alone', () {
    const list = [1, 2, 3, 4];
    for (final (arguments, result) in [
      (<Object?>[], [1, 2, 3, 4]),
      ([1], [1]),
      ([1, 1], [1, 3, 4]),
      ([1, 2, 'a', 'b', 'c'], [1, 'a', 'b', 'c', 4]),
      ([4, 0, 5], [1, 2, 3, 4, 5]),
      ([-1, 1], [1, 2, 3]),
      ([-9, 1], [2, 3, 4]),
      ([9, 9, 5], [1, 2, 3, 4, 5]),
      ([0, -1], [1, 2, 3, 4]),
    ]) {
      expect(callMethod(list, 'toSpliced', arguments), result);
    }
    expect(list, [1, 2, 3, 4]);
  });

  test('numbers in another base: right, or refused', () {
    expect(callMethod(255, 'toString', [16]), 'ff');
    expect(callMethod(255.0, 'toString', [16]), 'ff');
    expect(callMethod(double.nan, 'toString', [2]), 'NaN');
    for (final (value, base) in [(1, 1), (1, 37), (0.5, 2), (1e300, 16)]) {
      expect(
        () => callMethod(value, 'toString', [base]),
        throwsArgumentError,
        reason: '$value in base $base',
      );
    }
  });

  test('attributes: booleans, words, lists', () {
    expect(attributeText('disabled', true), '');
    expect(attributeText('disabled', false), isNull);
    expect(attributeText('title', null), isNull);
    expect(attributeText('aria-expanded', false), 'false');
    expect(attributeText('aria-expanded', true), 'true');
    expect(attributeText('contentEditable', false), 'false');
    expect(attributeText('class', ['a', 'b']), 'a b');
    expect(attributeText('width', 2.0), '2');
  });

  test('names that would end the tag or start another attribute', () {
    for (final bad in ['', 'a b', 'a>', 'a/b', 'a=b', '"', "'", '<', 'a\n']) {
      expect(isAttributeName(bad), isFalse, reason: bad);
    }
    for (final good in ['a', 'data-x', 'xlink:href', '@click', 'größe']) {
      expect(isAttributeName(good), isTrue, reason: good);
    }
    expect(isScriptAttribute('onClick'), isTrue);
    expect(isScriptAttribute('ONLOAD'), isTrue);
    expect(isScriptAttribute('on'), isFalse);
    expect(isScriptAttribute('option'), isFalse);
  });

  test('javascript: addresses, however they are written', () {
    for (final bad in [
      'javascript:alert(1)',
      ' \x01\tJaVaScRiPt:alert(1)',
      'java\nscript:alert(1)',
      'j\ta\rv\na\tscript\t:alert(1)',
    ]) {
      expect(isScriptUrl(bad), isTrue, reason: bad);
      expect(safeAttribute('href', bad), startsWith('unsafe:'));
      expect(safeAttribute('formAction', bad), startsWith('unsafe:'));
      expect(safeAttribute('title', bad), bad);
    }
    for (final good in [
      '/javascript:x',
      'https://a.example/?q=javascript:1',
      '#javascript:',
      'java script:x',
      'javascript',
    ]) {
      expect(safeAttribute('href', good), good);
    }
  });

  test('the places of an address are filled in, encoded', () {
    expect(addressParameters('/a/:id/b/:name?page=:page&x=1#c'), {
      'id',
      'name',
      'page',
    });
    expect(fillAddress('/tasks/:id', {'id': 7}), '/tasks/7');
    expect(
      fillAddress('/a/:id/:name?q=:q#end', {
        'id': '..x',
        'name': 'a/b?c#d',
        'q': 'x&y=ö z',
      }),
      '/a/..x/a%2Fb%3Fc%23d?q=x%26y%3D%C3%B6%20z#end',
    );
    // Two dots go up a folder in a path only.
    expect(fillAddress('/a?q=:q', {'q': '..'}), '/a?q=..');
    // No places: a time, a scheme, a part of a segment.
    for (final address in ['/at/10:30', 'https://a.b', '/a/x:id', '/a/:id.x']) {
      expect(addressParameters(address), isEmpty, reason: address);
      expect(fillAddress(address, const {}), address);
    }
  });

  test('a value that does not fill its place is refused', () {
    for (final value in [
      null,
      '',
      '.',
      '..',
      '../x',
      r'a\..\b',
      const [1],
      const {'a': 1},
    ]) {
      expect(
        () => fillAddress('/tasks/:id', {'id': value}),
        throwsFormatException,
        reason: '$value',
      );
    }
    expect(() => fillAddress('/tasks/:id', const {}), throwsFormatException);
    expect(() => fillAddress('/tasks', const {'id': 1}), throwsFormatException);
  });

  test('which addresses start at the root of the own site', () {
    for (final address in ['/', '/tasks/:id', '/a?b=c#d']) {
      expect(isRootedAddress(address), isTrue, reason: address);
    }
    for (final address in [
      '',
      'tasks',
      '//evil.test',
      r'/\evil.test',
      '/\t/evil.test',
      'https://evil.test',
      'javascript:alert(1)',
    ]) {
      expect(isRootedAddress(address), isFalse, reason: address);
    }
  });
}
