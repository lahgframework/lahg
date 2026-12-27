// `data-lahg-scroll-to`: a list shows one of its items when the page loads.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

Element _el(String id) => document.getElementById(id)!;

const String _size = 'height:100px;width:100px;overflow:auto';

/// Items of 20 pixels, the one at [current] is marked.
String _list(
  String id, {
  int current = 50,
  int count = 100,
  String style = _size,
  String to = '[aria-current]',
}) {
  final items = [
    for (var i = 0; i < count; i++)
      '<p style="margin:0;height:20px" '
          '${i == current ? 'aria-current="page"' : ''}>$i</p>',
  ];
  return '<div id="$id" style="$style" data-lahg-scroll-to="$to">'
      '${items.join()}</div>';
}

/// The middle of item 50 (1010) in the middle of the list (50).
const int _middle = 960;

Matcher _near(num value) => closeTo(value, 2);

Future<void> _swap(String html) async {
  final page = '<div id="box" data-new="1">$html</div>';
  final blob = Blob([page.toJS].toJS, BlobPropertyBag(type: 'text/html'));
  _el('go').setAttribute('data-lahg-get', URL.createObjectURL(blob));
  _el('box').removeAttribute('data-new');
  (_el('go') as HTMLElement).click();
  for (var i = 0; i < 100 && !_el('box').hasAttribute('data-new'); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(_el('box').hasAttribute('data-new'), isTrue, reason: 'no swap');
  await pumpEventQueue();
}

void main() {
  setUpAll(() async {
    final host = document.createElement('div');
    host.innerHTML =
        '''
<div style="height:3000px"></div>
${_list('broken', to: '[')}
${_list('long')}
${_list('smooth', style: '$_size;scroll-behavior:smooth')}
${_list('start', current: 1)}
${_list('end', current: 99)}
${_list('fits', current: 2, count: 3)}
${_list('none', current: -1)}
${_list('hidden', style: '$_size;display:none')}
<div id="wide" style="$_size;white-space:nowrap" data-lahg-scroll-to="b"><i style="display:inline-block;width:500px">a</i><b style="display:inline-block;width:20px">b</b><i style="display:inline-block;width:500px">c</i></div>
<div id="box"></div>
<button id="go" data-lahg-target="#box">go</button>
<div style="height:3000px"></div>'''
            .toJS;
    document.body!.append(host);
    runtime.main();
    await pumpEventQueue();
  });

  test('the item is in the middle, at once', () {
    expect(_el('long').scrollTop, _near(_middle));
    expect(_el('smooth').scrollTop, _near(_middle));
    expect(_el('wide').scrollLeft, _near(460));
  });

  test('or as close to it as the list goes', () {
    expect(_el('start').scrollTop, 0);
    final end = _el('end');
    expect(end.scrollTop, _near(end.scrollHeight - end.clientHeight));
  });

  test('the page stays where it is', () => expect(window.scrollY, 0));

  test('nothing happens without an item, or with one that is not shown', () {
    for (final id in ['fits', 'none', 'hidden', 'broken']) {
      expect(_el(id).scrollTop, 0, reason: id);
    }
  });

  test('a swap brings new lists, and leaves the others alone', () async {
    _el('long').scrollTop = 40;
    await _swap(_list('new'));
    expect(_el('new').scrollTop, _near(_middle));
    expect(_el('long').scrollTop, _near(40), reason: 'the visitor was there');
  });
}
