// `cycle.navigator` in the browser. The page of a test cannot be left, so this
// moves between places of the same page; integration_test/test/navigator_test
// opens others.
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

HTMLElement _el(String id) => document.getElementById(id)! as HTMLElement;

String _go(String event, String method, [String? address, String? values]) =>
    'data-lahg-go=\'{"$event":{"method":"$method"'
    '${address == null ? '' : ',"address":"$address"'}'
    '${values == null ? '' : ',"values":"$values"'}}}\'';

void main() {
  final errors = <String>[];

  setUpAll(() {
    final console = globalContext['console']! as JSObject;
    console['error'] = ((JSAny? text) {
      errors.add('${text.dartify()}');
    }).toJS;
    final host = document.createElement('div');
    host.innerHTML =
        '''
<div data-lahg-island="nav" data-lahg-state='{"at":"one","next":"https://evil.test/"}'>
  <button id="to" ${_go('click', 'to', 'here + \\"#:at\\"')}>x</button>
  <button id="hash" ${_go('click', 'to', 'here + \\"#\\" + at')}>x</button>
  <button id="set" data-lahg-on='{"click":["at"]}' data-lahg-update='{"at":"\\"two\\""}'>x</button>
  <button id="replace" ${_go('click', 'replace', 'here + \\"#three\\"')}>x</button>
  <button id="back" ${_go('click', 'back')}>x</button>
  <button id="next" ${_go('click', 'to', 'next')}>x</button>
  <button id="missing" ${_go('click', 'to', '\\"/a/:id\\"', '{id: null}')}>x</button>
  <a id="link" href="#link" ${_go('click', 'to', 'here + \\"#link-handler\\"')}>x</a>
  <form id="form" action="/nowhere" ${_go('submit', 'to', 'here + \\"#sent\\"')}><button id="send">x</button></form>
  <button id="other" ${_go('blur', 'to', 'here + \\"#blurred\\"')}>x</button>
</div>'''
            .replaceAll(
              '"at":"one"',
              '"at":"one","here":"${window.location.pathname}${window.location.search}"',
            )
            .toJS;
    document.body!.appendChild(host);
    runtime.main();
  });
  setUp(errors.clear);

  Future<void> click(String id) async {
    _el(id).click();
    // Moving inside of a page takes a task or two.
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }

  String hash() => window.location.hash;

  test('to, replace and back', () async {
    await click('hash');
    expect(hash(), '#one');
    await click('set');
    await click('hash');
    expect(hash(), '#two', reason: 'the state when it was clicked');
    final length = window.history.length;
    await click('replace');
    expect(hash(), '#three');
    expect(window.history.length, length);
    await click('back');
    expect(hash(), '#one');
    expect(errors, isEmpty);
  });

  test('instead of the link or the form around it', () async {
    await click('link');
    expect(hash(), '#link-handler');
    await click('send');
    expect(hash(), '#sent');
  });

  test('another event does nothing', () async {
    final before = hash();
    await click('other');
    expect(hash(), before);
  });

  test('other sites and scripts are not opened', () async {
    final before = window.location.href;
    final own = window.location.origin;
    for (final address in [
      'https://evil.test/',
      '//evil.test/',
      r'/\\evil.test',
      'javascript:document.title=1',
      'blob:$own/1',
      'data:text/html,x',
      'http://',
    ]) {
      _el('next').setAttribute(
        'data-lahg-go',
        '{"click":{"method":"to","address":"\'${address.replaceAll(r'\', r'\\')}\'"}}',
      );
      errors.clear();
      await click('next');
      expect(errors, hasLength(1), reason: address);
      expect(window.location.href, before, reason: address);
    }
  });

  test('nor one with a value missing', () async {
    final before = window.location.href;
    await click('missing');
    expect(errors.single, contains('":id" of "/a/:id" has no value'));
    expect(window.location.href, before);
  });
}
