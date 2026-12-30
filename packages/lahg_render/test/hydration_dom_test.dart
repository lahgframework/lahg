// Hydration in the real DOM: every island starts from the state in its own
// `data-lahg-state`. One without a usable state is left as the server
// rendered it, and does not disturb the others.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

Element _el(String id) {
  final element = document.getElementById(id);
  if (element == null) throw StateError('missing #$id in the fixture');
  return element;
}

String _text(String id) => _el(id).textContent ?? '';

String _stateAttr(String id) => _el(id).getAttribute('data-lahg-state') ?? '';

Future<void> _click(String id) async {
  (_el(id) as HTMLElement).click();
  await pumpEventQueue();
}

String _island(String id, String state, String key) =>
    '''
<div id="$id" data-lahg-island="$id" $state>
  <span id="$id-text" data-lahg-bind="$key">server</span>
  <span id="$id-label" data-lahg-bind="label">server</span>
  <button id="$id-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>inc</button>
</div>''';

void main() {
  setUpAll(() {
    final host = document.createElement('div');
    host.innerHTML = [
      _island(
        'good',
        '''data-lahg-state='{"count":7,"label":"own"}\'''',
        'count',
      ),
      _island(
        'other',
        '''data-lahg-state='{"count":1,"label":"a"}\'''',
        'count',
      ),
      _island('broken', "data-lahg-state='{oops'", 'count'),
      _island('list', "data-lahg-state='[1]'", 'count'),
      _island('none', '', 'count'),
      _island('late', '''data-lahg-state='{"count":1,"label":"b"}\'''', r'n$'),
    ].join().toJS;
    document.body!.append(host);
    // What came with the end of a page that was sent in parts.
    document.body!.append(
      document.createElement('script')
        ..id = '__lahg_hydration__'
        ..setAttribute('type', 'application/json')
        ..textContent = r'{"late":{"n$":"n"},"gone":{"n$":"n"}}',
    );
    runtime.main();
  });

  test('an island shows its state', () {
    expect(_text('good-text'), '7');
    expect(_text('good-label'), 'own');
    expect(_text('other-text'), '1');
  });

  test('and changes it, without touching what did not change', () async {
    _el('good-label').textContent = 'MUTATED';
    await _click('good-inc');
    await _click('good-inc');
    expect(_text('good-text'), '9');
    expect(_text('good-label'), 'MUTATED');
    expect(_stateAttr('good'), contains('"count":9'));
    expect(_text('other-text'), '1');
  });

  test('a state that is none leaves the island as it came', () async {
    for (final id in ['broken', 'list', 'none']) {
      expect(_text('$id-text'), 'server', reason: id);
      await _click('$id-inc');
      expect(_text('$id-label'), 'server', reason: id);
    }
  });

  test('what came late is given to its island', () {
    expect(_el('late').getAttribute('data-lahg-props'), r'{"n$":"n"}');
    expect(document.getElementById('__lahg_hydration__'), isNull);
  });
}
