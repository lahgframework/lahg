// Smoke test for the browser platform: verifies `dart test -p chrome`
// can run DOM-touching tests in this package.
@TestOn('browser')
library;

import 'package:test/test.dart';
import 'package:web/web.dart';

void main() {
  test('the DOM is reachable', () {
    final div = document.createElement('div');
    div.setAttribute('data-x', '1');
    expect(div.getAttribute('data-x'), '1');
    expect(div.nodeType, 1);
  });
}
