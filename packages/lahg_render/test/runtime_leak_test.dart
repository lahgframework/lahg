// What leaves the page is let go of: islands that were swapped out, rows that
// were removed, branches and dialogs that were closed.
//
// Only Chrome collects elements soon enough to tell (Firefox keeps even those
// the runtime never saw for minutes); what holds on to them is the same code.
@TestOn('chrome')
@Timeout(Duration(minutes: 3))
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

const _rounds = 60;

Element _el(String id) => document.getElementById(id)!;

Future<void> _click(String id) async {
  (_el(id) as HTMLElement).click();
  await pumpEventQueue();
}

/// How many of [elements] are still in memory once the collector has taken
/// elements the runtime never saw, which hold on to themselves the same way.
Future<int> _kept(List<WeakReference<Element>> elements) async {
  final control = <WeakReference<Element>>[];
  for (var i = 0; i < _rounds; i++) {
    final element = document.createElement('div');
    element.addEventListener('click', ((Event _) => element.remove()).toJS);
    document.body!.append(element);
    element.remove();
    control.add(WeakReference(element));
  }
  int left(List<WeakReference<Element>> all) =>
      all.where((element) => element.target != null).length;

  var rest = 40;
  final time = Stopwatch()..start();
  while (time.elapsed < const Duration(seconds: 90)) {
    final garbage = [for (var j = 0; j < 40; j++) List.filled(50000, '$j')];
    if (garbage.length != 40) break;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (left(elements) == 0) return 0;
    if (left(control) <= 2) {
      // Collected in steps: what is free goes with the next ones.
      if (left(elements) <= 3) return left(elements);
      if (rest-- == 0) return left(elements);
    }
  }
  fail(
    'the browser collected too little to tell: '
    '${left(control)} of ${control.length} untouched elements are left',
  );
}

String _island(int round) =>
    '''
<div id="in" data-lahg-island="island-2" data-lahg-state='{"n":$round,"on":true,"rows":[1,2,3]}'>
  <span data-lahg-bind="n">$round</span>
  <button id="in-inc" data-lahg-on='{"click":["n","rows"]}' data-lahg-update='{"n":"n + 1","rows":"[n]"}'>+</button>
  <ul><!--lahg:each:island-2-b0--><li data-lahg-k="1" data-lahg-bind="row">1</li><li data-lahg-k="2" data-lahg-bind="row">2</li><li data-lahg-k="3" data-lahg-bind="row">3</li><template data-lahg-block="each" data-lahg-block-id="island-2-b0" data-lahg-each="rows" data-lahg-item="row" data-lahg-key="row"><li data-lahg-k="__tpl__" data-lahg-bind="row">1</li></template><!--/lahg:each:island-2-b0--></ul>
</div>
<div id="later" data-lahg-island="island-3" data-lahg-hydrate="interaction" data-lahg-state='{"n":0}'><i data-lahg-bind="n">0</i></div>
<div id="seen" data-lahg-island="island-4" data-lahg-hydrate="visibility" data-lahg-state='{"n":0}' style="margin-top: 9999px"><i data-lahg-bind="n">0</i></div>''';

Future<void> _swap(String html) async {
  final blob = Blob(
    ['<div id="box" data-new="1">$html</div>'.toJS].toJS,
    BlobPropertyBag(type: 'text/html'),
  );
  final url = URL.createObjectURL(blob);
  _el('go').setAttribute('data-lahg-get', url);
  _el('box').removeAttribute('data-new');
  (_el('go') as HTMLElement).click();
  for (var i = 0; i < 500 && !_el('box').hasAttribute('data-new'); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  URL.revokeObjectURL(url);
  expect(_el('box').hasAttribute('data-new'), isTrue, reason: 'no swap');
  await pumpEventQueue();
}

void main() {
  setUpAll(() async {
    final host = document.createElement('div');
    host.innerHTML =
        '''
<div data-lahg-island="stays" data-lahg-state='{"n":0,"on":false,"rows":[]}'>
  <button id="more" data-lahg-on='{"click":["n","rows"]}' data-lahg-update='{"n":"n + 1","rows":"[n, n + 0.5]"}'>more</button>
  <ul id="rows"><!--lahg:each:stays-b0--><template data-lahg-block="each" data-lahg-block-id="stays-b0" data-lahg-each="rows" data-lahg-item="row" data-lahg-key="row"><li data-lahg-k="__tpl__" data-lahg-bind="row">1</li></template><!--/lahg:each:stays-b0--></ul>
  <ul id="inner"><!--lahg:each:stays-b2--><template data-lahg-block="each" data-lahg-block-id="stays-b2" data-lahg-each="rows" data-lahg-item="row" data-lahg-key="row"><li data-lahg-k="__tpl__" data-lahg-island="row" data-lahg-state='{"own":1}' data-lahg-props='{"row\$":"row","n\$":"n"}' data-lahg-first='{"own":"row\$ + 1"}'><i data-lahg-bind="row\$">1</i>/<i data-lahg-bind="n\$">1</i>/<i data-lahg-bind="own">1</i></li></template><!--/lahg:each:stays-b2--></ul>
  <button id="toggle" data-lahg-on='{"click":["on"]}' data-lahg-update='{"on":"!on"}'>toggle</button>
  <div><!--lahg:block:stays-b1--><template data-lahg-block="if" data-lahg-block-id="stays-b1" data-lahg-test="on" data-lahg-kind="show" data-lahg-branch="1"><p id="branch">n is <b data-lahg-bind="n">0</b></p></template><!--/lahg:block:stays-b1--></div>
</div>
<div id="box">${_island(0)}</div>
<button id="go" data-lahg-target="#box">go</button>'''
            .toJS;
    document.body!.append(host);
    runtime.main();
    await pumpEventQueue();
  });

  test('islands that were swapped out', () async {
    final gone = <WeakReference<Element>>[];
    for (var i = 1; i <= _rounds; i++) {
      for (final id in ['in', 'later', 'seen']) {
        gone.add(WeakReference(_el(id)));
      }
      await _click('in-inc');
      await _swap(_island(i));
    }
    expect(_el('in').textContent, contains('$_rounds'));
    expect(await _kept(gone), lessThanOrEqualTo(3));
  });

  test('rows of a list', () async {
    final gone = <WeakReference<Element>>[];
    for (var i = 0; i < _rounds; i++) {
      await _click('more');
      final rows = _el('rows').querySelectorAll('li');
      expect(rows.length, 2);
      gone.add(WeakReference(rows.item(0)! as Element));
    }
    await _click('more');
    expect(await _kept(gone), lessThanOrEqualTo(2));
  });

  test('rows with state of their own', () async {
    final gone = <WeakReference<Element>>[];
    for (var i = 0; i < _rounds; i++) {
      await _click('more');
      final rows = _el('inner').querySelectorAll('li');
      expect(rows.length, 2);
      final n = int.parse((rows.item(0)! as Element).firstChild!.textContent!);
      expect((rows.item(0)! as Element).textContent, '$n/$n/${n + 1}');
      gone.add(WeakReference(rows.item(0)! as Element));
    }
    await _click('more');
    expect(await _kept(gone), lessThanOrEqualTo(2));
  });

  test('a branch that comes and goes', () async {
    final gone = <WeakReference<Element>>[];
    for (var i = 0; i < _rounds; i++) {
      await _click('toggle');
      gone.add(WeakReference(_el('branch')));
      await _click('more');
      await _click('toggle');
      expect(document.getElementById('branch'), isNull);
    }
    expect(await _kept(gone), lessThanOrEqualTo(2));
  });
}
