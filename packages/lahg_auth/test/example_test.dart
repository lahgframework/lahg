import 'dart:io';

import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import '../example/accounts.dart';

void main() {
  test('the example', () async {
    final server = await startServer(
      build(port: 0, root: Directory('example/accounts')),
    );
    final ada = server.client();
    expect((await ada.get('/')).page, isAccessible);
    const account = {'email': 'ada@example.com', 'password': 'correct horse'};
    final made = await ada.submit('/register', account);
    expect((made.status, made.header('location')), (303, '/account'));
    expect((await ada.get('/account')).page.text, contains('ada@example.com'));
    await ada.submit('/logout', {});

    final sent = await ada.get('/account', headers: {'accept': 'text/html'});
    expect(sent.header('location'), startsWith('/login?'));
    final page = (await ada.get(sent.header('location')!)).page;
    expect(page, isAccessible);
    expect(page.find('[name=next]').attributes['value'], '/account');

    final wrong = await ada.submit('/login', {...account, 'password': 'nope!'});
    expect(wrong.header('location'), contains('problem=invalid_credentials'));
    expect(
      (await ada.get(wrong.header('location')!)).page.role('alert').text,
      'That did not work.',
    );
    final right = await ada.submit('/login', account);
    expect(right.header('location'), '/account');
  });
}
