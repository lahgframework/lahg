@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import '../example/sign_up.dart';

void main() {
  test('the example', () async {
    final server = await startServer(
      build(
        port: 0,
        root: Directory('example/sign_up'),
        clientRuntime: await buildClientRuntime(),
      ),
    );
    expect((await server.client().get('/')).page, isAccessible);

    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');
    expect(await browser.hydrationChanges(), isEmpty);
    await browser.type('#name', 'ada');
    await browser.type('#email', 'ada@example.com');
    await browser.click('#send');
    await browser.until("document.querySelector('#terms-error')");
    await browser.click('#terms');
    await browser.click('#send');
    await browser.until("document.querySelector('#name-error')");
    expect(await browser.text('#name-error'), 'is taken already');
    await browser.type('#name', 'grace');
    await browser.click('#send');
    await browser.until("document.querySelector('#message')");
    expect(await browser.text('#message'), 'Welcome, grace!');
    expect(await browser.eval("document.querySelector('#name').value"), '');
    expect(browser.errors, isEmpty);
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
