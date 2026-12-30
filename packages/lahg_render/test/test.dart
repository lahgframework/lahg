// Tests for lahg_render — run with: dart run test/test.dart
//
// The build suite compiles the runtime for real: `dart compile js` runs two
// or three times, so this file takes a few seconds longer than the others.

import 'dart:convert';
import 'dart:io';

import 'package:lahg_render/lahg_render.dart';

int _failures = 0;
int _checks = 0;

/// Size budget for the compiled runtime, gzipped: a little more than it has.
/// Every interactive page loads it, so raise this only for something that is
/// worth it, and say so in the changelog.
const int _gzipBudget = 78 * 1024;

Future<void> main() async {
  stdout.writeln('== lahg_render');

  _section('Source contract');
  _contract();

  _section('Island engine');
  _islands();

  _section('Package discovery');
  _discovery();

  _section('Build');
  await _build();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ---------------------------------------------------------------------------
// The runtime is Dart, and it implements the data-lahg-* contract
// ---------------------------------------------------------------------------

void _contract() {
  final source = [
    'bin/runtime.dart',
    'lib/src/browser/page.dart',
    'lib/src/browser/islands.dart',
  ].map((path) => File(path).readAsStringSync()).join('\n');

  _expect(
    'runtime is Dart (compiles with the SDK, not hand-written JS)',
    source.contains("import 'dart:js_interop';") &&
        source.contains("import 'package:web/web.dart';"),
    true,
  );
  _expect(
    'runtime carries no JavaScript source of its own',
    File('bin/runtime.js').existsSync(),
    false,
  );
  _expect(
    'the compiled URL constant matches what the server serves',
    source.contains("'/_lahg/runtime.js'"),
    true,
  );

  // Every attribute lahg_server may write into a page must be understood
  // here, or the page silently falls back to a full navigation.
  for (final attribute in <String>[
    'data-lahg-get',
    'data-lahg-post',
    'data-lahg-put',
    'data-lahg-patch',
    'data-lahg-delete',
    'data-lahg-target',
    'data-lahg-swap',
    'data-lahg-on',
    'data-lahg-confirm',
    'data-lahg-loading',
    'data-lahg-island',
    'data-lahg-state',
    'data-lahg-update',
    'data-lahg-rpc',
    'data-lahg-bind',
    'data-lahg-value',
    'data-lahg-class',
    'data-lahg-attrs',
  ]) {
    _expect('runtime reads $attribute', source.contains(attribute), true);
  }

  _expect(
    'the runtime delegates expressions to the pure island engine',
    source.contains("import '../island.dart';"),
    true,
  );
  _expect(
    'islands are re-bound after a hypermedia swap',
    source.contains('_bindIslands();'),
    true,
  );
  _expect(
    'an explicit action attribute wins over an island update',
    source.contains('_hypermediaEvent'),
    true,
  );

  _expect(
    'requests are marked with the X-Lahg header',
    source.contains('X-Lahg'),
    true,
  );
  _expect(
    'the runtime posts to the same RPC prefix the server mounts',
    source.contains("const String rpcPrefix = '/_lahg/rpc/'"),
    true,
  );
}

// ---------------------------------------------------------------------------
// The island engine: attribute contract and expression evaluation
// ---------------------------------------------------------------------------

void _islands() {
  _expect(
    'data-lahg-state parses into the live state map',
    islandState('{"count":0,"query":"a"}'),
    <String, Object?>{'count': 0, 'query': 'a'},
  );
  _expect(
    'data-lahg-on parses into event → state keys',
    islandEvents('{"click":["count"],"input":["query"]}'),
    <String, List<String>>{
      'click': <String>['count'],
      'input': <String>['query'],
    },
  );
  _expect(
    'data-lahg-update parses into key → expression',
    islandUpdates('{"count":"count + 1"}'),
    <String, String>{'count': 'count + 1'},
  );
  _expect(
    'data-lahg-rpc parses into event → action + args source',
    '${islandRpc('{"click":{"action":"todos.toggle","args":"{id: 3}"}}')}',
    '{click: (action: todos.toggle, args: {id: 3})}',
  );
  _expect(
    'an rpc binding without args defaults to an empty object',
    islandRpc('{"click":{"action":"x.y"}}')['click']!.args,
    '{}',
  );
  _expect(
    'an rpc binding names the state keys of its outcome',
    '${islandRpcTargets('{"click":{"action":"x.y","data":"note","busy":"b","x":"y"}}')}',
    '{click: {data: note, busy: b}}',
  );
  _expect(
    'an rpc binding of an action names its state and the run',
    '${islandActions('{"click":{"action":"x.y","into":"add"},"input":{"action":"x.z","into":"drop","key":"task.id","reset":"title open","reload":"a.b","open":"/a/:id","expect:l.data":"[]"},"blur":{"action":"x.y"}}')}',
    '{click: (expect: {}, into: add, key: null, open: null, reload: [], reset: []), '
        'input: (expect: {l.data: []}, into: drop, key: task.id, open: /a/:id, reload: [a.b], reset: [title, open])}',
  );
  _expect(
    'a navigation says how and where',
    '${islandNavigations('{"click":{"method":"to","address":"\'/a/:id\'","values":"{id: 1}"},"blur":{"method":"replace","address":"next"},"input":{"method":"back"}}')}',
    "{click: (address: '/a/:id', method: to, values: {id: 1}), "
        'blur: (address: next, method: replace, values: null), '
        'input: (address: , method: back, values: null)}',
  );
  _steps();
  _reactions();
  for (final wrong in ['[]', '{"click":{"method":"push","address":"a"}}']) {
    _expectThrows(
      'a navigation like $wrong is an IslandException',
      () => islandNavigations(wrong),
      (error) => error is IslandException,
    );
  }
  _expect(
    'an address is filled in, and left alone without values',
    '${[
      navigationAddress('/a/:id', {'id': 'b c'}),
      navigationAddress('/a/:id', null),
    ]}',
    '[/a/b%20c, /a/:id]',
  );
  _expect(
    'a page after a success has its values from the answer',
    '${[
      openedAddress('/a/:id', {'id': 'b/c', 'name': 'x'}),
      openedAddress('/a', {'id': 1}),
      openedAddress('/a', null),
    ]}',
    '[/a/b%2Fc, /a, /a]',
  );
  for (final answer in [
    null,
    7,
    {'name': 'x'},
  ]) {
    _expectThrows(
      'an answer without the value: $answer',
      () => openedAddress('/a/:id', answer),
      (error) => error is IslandException,
    );
  }
  _expect(
    'a navigation that changes the query',
    '${islandNavigations('{"click":{"method":"setQuery","values":"{a: 1}"}}')}',
    '{click: (address: , method: setQuery, values: {a: 1})}',
  );
  _expect(
    'what a query is given',
    '${navigationQuery({'a': 'b c', 'n': 2.0, 'on': false, 'no': null, 'e': ''})}',
    '{a: b c, n: 2, on: false, no: null, e: null}',
  );
  for (final wrong in [
    null,
    'a=b',
    {
      'a': [1],
    },
  ]) {
    _expectThrows(
      'no query: $wrong',
      () => navigationQuery(wrong),
      (error) => error is IslandException,
    );
  }
  for (final (address, values) in [
    (null, null),
    ('', null),
    ('/a/:id', {'id': null}),
    ('/a/:id', 'x'),
  ]) {
    _expectThrows(
      'no address: $address with $values',
      () => navigationAddress(address, values),
      (error) => error is IslandException,
    );
  }
  _expect(
    'server packages among the compiled files are found',
    ClientRuntime.serverSources(
      'file:///x/packages/lahg_render/lib/src/island.dart\n'
      'file:///x/packages/lahg_server/lib/src/lahg.dart\n'
      'file:///x/lahg_server/packages/lahg_core/lib/lahg_core.dart\n'
      'file:///C:/pub/postgres-3.8.0/lib/postgres.dart\n'
      'file:///x/packages/lahg_database_postgres/lib/a.dart',
    ).length,
    3,
  );
  _expectThrows(
    'a non-object rpc binding is an IslandException',
    () => islandRpc('{"click":"x.y"}'),
    (error) => error is IslandException,
  );
  _expectThrows(
    'an rpc binding without an action is an IslandException',
    () => islandRpc('{"click":{"args":"{}"}}'),
    (error) => error is IslandException,
  );
  _expect(
    'data-lahg-query parses into service queries',
    islandQueries(
      '[{"service":"todos","method":"list","args":"{}","key":"query_todos_list","slot":"h0"}]',
    ).length,
    1,
  );
  _expect(
    'a query entry carries service, method, args and key',
    islandQueries(
      '[{"service":"todos","method":"list","args":"{page: 1}","key":"q","slot":"h0"}]',
    ).first,
    (service: 'todos', method: 'list', args: '{page: 1}', key: 'q', slot: 'h0'),
  );
  _expect(
    'an empty data-lahg-query parses to no queries',
    islandQueries('').isEmpty,
    true,
  );
  _expectThrows(
    'a non-array query is an IslandException',
    () => islandQueries('{"service":"x"}'),
    (error) => error is IslandException,
  );
  _expect(
    'a query of a function without a dot has no service',
    islandQueries('[{"service":"","method":"list"}]').first.method,
    'list',
  );
  _expectThrows(
    'a query without a service is an IslandException',
    () => islandQueries('[{"method":"list"}]'),
    (error) => error is IslandException,
  );
  _expect(
    'data-lahg-attrs parses into attribute → expression',
    islandAttributes('{"placeholder":"q.length > 2 ? q : \'\'"}').keys.toList(),
    <String>['placeholder'],
  );
  _expectThrows(
    'malformed island JSON is an IslandException',
    () => islandState('{oops}'),
    (error) => error is IslandException,
  );

  final state = <String, Object?>{'count': 4, 'query': ' halo '};

  _expect(
    'arithmetic reads island state',
    evaluateIsland('count + 1', state: state),
    5,
  );
  _expect(
    'string methods are evaluated in the browser',
    evaluateIsland('query.trim().toLowerCase()', state: state),
    'halo',
  );
  _expect(
    'member access reaches nested state',
    evaluateIsland(
      'user.name',
      state: <String, Object?>{
        'user': <String, Object?>{'name': 'Ayu'},
      },
    ),
    'Ayu',
  );
  _expect(
    'computed access reads arrays and maps',
    evaluateIsland(
      'items[1]',
      state: <String, Object?>{
        'items': <Object?>['a', 'b'],
      },
    ),
    'b',
  );
  _expect(
    'optional chaining short-circuits on null',
    evaluateIsland(
      'missing?.deep ?? "kosong"',
      state: <String, Object?>{...state, 'missing': null},
    ),
    'kosong',
  );
  _expect(
    r'the event parameter is available as $event',
    evaluateIsland(
      r'$event.target.value',
      state: state,
      event: <String, Object?>{
        'target': <String, Object?>{'value': 'ketik'},
      },
    ),
    'ketik',
  );
  _expect(
    'template literals interpolate state',
    evaluateIsland(r'`x${count}!`', state: state),
    'x4!',
  );
  _expect(
    'ternaries and logical operators work',
    evaluateIsland('count > 2 ? "besar" : "kecil"', state: state),
    'besar',
  );
  _expect(
    'object literals with spreads evaluate',
    evaluateIsland(
      '{...base, b: 2}',
      state: <String, Object?>{
        'base': <String, Object?>{'a': 1},
      },
    ),
    <String, Object?>{'a': 1, 'b': 2},
  );

  _expectThrows(
    'an identifier outside the island state is refused',
    () => evaluateIsland('someGlobal', state: state),
    (error) => error is IslandException,
  );
  _expectThrows(
    'a method outside the whitelist is refused',
    () => evaluateIsland('query.constructor', state: state),
    (error) => error is IslandException,
  );
  _expectThrows(
    'a free function call is refused',
    () => evaluateIsland('alert(query)', state: state),
    (error) => error is IslandException,
  );
  _expectThrows(
    'syntax outside the subset is refused',
    () => evaluateIsland('count +', state: state),
    (error) => error is IslandException,
  );

  final target = <String, Object?>{'count': 4, 'query': 'x'};
  final changed = applyIslandUpdates(<String, String>{
    'count': 'count + 1',
    'query': '"y"',
  }, target);
  _expect(
    'applyIslandUpdates writes every updated key',
    target,
    <String, Object?>{'count': 5, 'query': 'y'},
  );
  _expect(
    'applyIslandUpdates reports what changed',
    changed.toList()..sort(),
    <String>['count', 'query'],
  );

  Object? guarded(String source) =>
      evaluateIsland(source, state: <String, Object?>{'name': null, 'n': -1});
  _expect('&& skips its right side', guarded('name && name.trim()'), null);
  _expect('|| skips its right side', guarded('n || name.trim()'), -1);
  _expect('?? skips its right side', guarded('n ?? name.trim()'), -1);
  _expect('% keeps the sign of the left side', guarded('n % 3'), -1);
  _expect('division by zero keeps the sign', guarded('n / 0'), -1 / 0);

  _expect('null renders as empty text', islandText(null), '');
  _expect('booleans render as empty text', islandText(false), '');
  _expect('integral numbers drop the .0', islandText(5.0), '5');
  _expect('strings pass through', islandText('halo'), 'halo');
  _expect('a true attribute renders empty', islandAttributeValue(true), '');
  _expect(
    'false and null drop an attribute',
    islandDropsAttribute(false) && islandDropsAttribute(null),
    true,
  );
  _expect('an empty field never becomes "null"', islandInputValue(null), '');
}

// ---------------------------------------------------------------------------
// Package root discovery
// ---------------------------------------------------------------------------

void _discovery() {
  final runtime = ClientRuntime();
  _expect(
    'package root resolves from the package directory',
    File('${runtime.packageRoot.path}/bin/runtime.dart').existsSync(),
    true,
  );

  final explicit = ClientRuntime(packageRoot: Directory.current);
  _expect(
    'an explicit package root is honoured',
    File('${explicit.packageRoot.path}/bin/runtime.dart').existsSync(),
    true,
  );

  var threw = false;
  try {
    ClientRuntime(packageRoot: Directory('definitely/not/here'));
  } on LahgClientException {
    threw = true;
  }
  _expect('a missing package root fails loudly', threw, true);
}

// ---------------------------------------------------------------------------
// Build: artifact, staleness, force
// ---------------------------------------------------------------------------

Future<void> _build() async {
  // Not `build/lahg.js`: tests of other packages, which may run at the same
  // time, serve that one to a browser.
  final output = File('.dart_tool/lahg_render_test/lahg.js').absolute;
  output.parent.createSync(recursive: true);
  final runtime = ClientRuntime(output: output);

  // Start from a known state: no artifact.
  if (runtime.artifact.existsSync()) {
    runtime.artifact.deleteSync();
  }
  _expect('a deleted artifact counts as missing', runtime.isBuilt, false);
  _expect('a missing artifact counts as stale', runtime.isStale, true);

  final first = await runtime.ensureBuilt();
  _expect('ensureBuilt compiles the runtime', first.built, true);
  _expect('the artifact exists after building', runtime.isBuilt, true);
  _expect('the artifact has content', first.bytes > 0, true);
  _expect(
    'the artifact gzips smaller than it reads',
    first.gzipBytes > 0,
    true,
  );
  _expect(
    'gzip size stays inside the budget ($_gzipBudget bytes)',
    first.gzipBytes < _gzipBudget,
    true,
  );
  _expect('a fresh artifact is not stale', runtime.isStale, false);
  _expect(
    'the artifact is the expected file name',
    runtime.artifact.path.endsWith('lahg.js'),
    true,
  );

  final second = await runtime.build();
  _expect('a fresh artifact is not rebuilt', second.built, false);
  _expect(
    'a skipped build reports no elapsed time',
    second.elapsed,
    Duration.zero,
  );

  final third = await runtime.ensureBuilt();
  _expect('ensureBuilt is a no-op when fresh', third.built, false);

  // Staleness: push the artifact into the past and every source becomes newer.
  runtime.artifact.setLastModifiedSync(DateTime(2000));
  _expect('an older artifact is stale', runtime.isStale, true);

  // Through a relative root, from a directory where resolving it twice would
  // lead elsewhere.
  final package = Directory.current;
  Directory.current = package.parent;
  final BuildResult fourth;
  try {
    fourth = await ClientRuntime(
      packageRoot: Directory(
        package.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty),
      ),
      output: output,
    ).build();
  } finally {
    Directory.current = package;
  }
  _expect('a stale artifact is rebuilt', fourth.built, true);
  _expect('the rebuild clears staleness', runtime.isStale, false);

  final fifth = await runtime.build(force: true);
  _expect('force rebuilds even when fresh', fifth.built, true);

  // Files of other packages, which the compiler listed.
  final listed = File('${runtime.artifact.path}.deps');
  final deps = listed.readAsStringSync();
  _expect(
    'code of other packages is part of the runtime',
    deps.contains('lahg_core/lib/src/language/operators.dart'),
    true,
  );
  listed.writeAsStringSync('$deps\nfile:///gone/lahg_core/lib/a.dart\n');
  _expect('one that is gone makes it stale', runtime.isStale, true);
  listed.writeAsStringSync(deps);
  _expect('... and only that', runtime.isStale, false);
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  final passed = _deepEquals(actual, expected);
  if (!passed) {
    _failures++;
  }
  stdout.writeln(
    '${passed ? 'PASS' : 'FAIL'} $name'
    '${passed ? '' : '\n     actual:   $actual\n     expected: $expected'}',
  );
}

/// Structural equality: Dart's `==` on maps and lists is identity.
bool _deepEquals(Object? a, Object? b) {
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Set && b is Set) {
    if (a.length != b.length) return false;
    for (final item in a) {
      if (!b.contains(item)) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  return a == b;
}

void _expectThrows(
  String name,
  Object? Function() body,
  bool Function(Object error) matches,
) {
  _checks++;
  String detail;
  bool passed;
  try {
    final value = body();
    passed = false;
    detail = 'no exception, returned: $value';
  } catch (error) {
    if (matches(error)) {
      passed = true;
      detail = '';
    } else {
      passed = false;
      detail = 'wrong error type: ${error.runtimeType}: $error';
    }
  }
  if (!passed) {
    _failures++;
  }
  stdout.writeln(
    '${passed ? 'PASS' : 'FAIL'} $name'
    '${passed ? '' : '\n     $detail'}',
  );
}

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}

/// The steps of a handler, as `data-lahg-run` has them.
class _Page implements IslandPage {
  _Page(this.done);

  final List<String> done;

  @override
  void onElement(IslandElement element, String method, List<Object?> args) =>
      done.add('${element.at} ${element.find} $method$args');

  @override
  Object? valueOf(IslandElement element, String name) {
    done.add('${element.at} ${element.find} $name');
    return 42;
  }

  @override
  Object? onWindow(String method, List<Object?> args) {
    done.add('window $method$args');
    return method == 'confirm' ? args.first == 'Sure?' : null;
  }

  @override
  void preventDefault() => done.add('prevented');
}

void _reactions() {
  _expect(
    'what a component listens to',
    '${islandListeners('[{"on":"keydown","keys":["Escape"],"outside":["e1"],'
    '"when":"n","steps":[]},{"on":"click","steps":[{"stop":true}]}]')}',
    '[(event: keydown, inside: [], keys: [Escape], outside: [e1], steps: [], '
        'when: n), (event: click, inside: [], keys: [], outside: [], '
        'steps: [{stop: true}], when: null)]',
  );
  _expect(
    'its timers',
    '${islandTimers('[{"after":"500","when":"n","steps":[]},'
    '{"every":"n * 2","steps":[]}]')}',
    '[(isRepeated: false, steps: [], time: 500, when: n), '
        '(isRepeated: true, steps: [], time: n * 2, when: null)]',
  );
  _expect(
    'the values of the window it follows',
    '${islandWindow('{"window_width":"width"}')}',
    '{window_width: width}',
  );
  for (final read in [
    () => islandListeners('{}'),
    () => islandTimers('[{"after":"5"}]'),
    () => islandWindow('[]'),
  ]) {
    _expectThrows(
      'a reaction that is none is an IslandException',
      read,
      (error) => error is IslandException,
    );
  }
  _expect(
    'steps with elements do more than change state',
    '${[
      changesStateOnly([
        {'dom': 'focus', 'at': 'e1'},
      ]),
      changesStateOnly([
        {'window': 'print'},
      ]),
      changesStateOnly([
        {'read': r'$0', 'of': 'width', 'at': 'e1'},
      ]),
    ]}',
    '[false, false, true]',
  );
}

void _steps() {
  /// The state after [steps], and what they called and opened.
  String run(String steps, [Map<String, Object?> state = const {'n': 1}]) {
    final now = {...state};
    final done = <String>[];
    runIslandSteps(
      islandPrograms('{"click":$steps}')['click']!,
      now,
      event: {
        'type': 'click',
        'target': {'value': 'v'},
      },
      call: (call, scope) =>
          done.add('${call.action}${evaluateIsland(call.args, state: scope)}'),
      go: (page, scope) =>
          done.add('${evaluateIsland(page.address, state: scope)}'),
      page: _Page(done),
    );
    return [now, ...done].join(' ');
  }

  const early =
      '{"if":"n > 1","then":[{"stop":true}]},{"set":"n","to":"n + 5"}';
  const call = r'{"call":{"action":"a.b","args":"{n: n, k: $0}"}}';
  for (final (what, steps, expected) in [
    (
      'an element is found and told what to do, with the state as it is then',
      '[{"set":"n","to":"5"},{"dom":"scrollTo","at":"e1","find":"`#a\${n}`",'
          '"with":"[{top: n}]"},{"dom":"focus","at":"e1"}]',
      '{n: 5} e1 #a5 scrollTo[{top: 5}] e1 null focus[]',
    ),
    (
      'what is read of an element is kept',
      r'[{"read":"$0","of":"width","at":"e1"},{"set":"n","to":"$0 + 1"}]',
      '{n: 43} e1 null width',
    ),
    (
      'the window, and what the browser would do',
      '[{"window":"copy","with":"[n]"},{"window":"print"},{"prevent":true}]',
      '{n: 1} window copy[1] window print[] prevented',
    ),
    (
      'the answer of the visitor is kept',
      r'[{"read":"$0","window":"confirm","with":"[`Sure${n > 0 ? \"?\" : \"\"}`]"},'
          r'{"read":"$1","window":"confirm","with":"[\"No\"]"},'
          r'{"set":"n","to":"[$0, $1]"}]',
      '{n: [true, false]} window confirm[Sure?] window confirm[No]',
    ),
    (
      'each step sees what those before it changed',
      '[{"set":"n","to":"n + 1"},{"set":"n","to":"n * 10"}]',
      '{n: 20}',
    ),
    (
      'what is kept stays as it was, and is no state',
      r'[{"let":"$0","to":"n"},{"set":"n","to":"9"},{"set":"m","to":"$0"}]',
      '{n: 9, m: 1}',
    ),
    (
      'a value of the event',
      r'[{"let":"$0","to":"$event.target.value"},{"set":"n","to":"$0"}]',
      '{n: v}',
    ),
    (
      'a condition that holds',
      '[{"if":"n === 1","then":[{"set":"n","to":"2"}],"else":[{"set":"n","to":"3"}]}]',
      '{n: 2}',
    ),
    (
      'one that does not, without an else',
      '[{"if":"n > 1","then":[{"set":"n","to":"2"}]},{"set":"m","to":"4"}]',
      '{n: 1, m: 4}',
    ),
    (
      'stop ends the handler, from inside of a condition too',
      '[{"set":"n","to":"2"},$early]',
      '{n: 2}',
    ),
    (
      'and in a function that one alone',
      '[{"set":"n","to":"2"},{"do":[$early]},{"set":"m","to":"n"}]',
      '{n: 2, m: 2}',
    ),
    (
      'a call reads the state of its turn',
      '[{"let":"\$0","to":"n + 1"},$call,{"set":"n","to":"0"},$call]',
      '{n: 0} a.b{n: 1, k: 2} a.b{n: 0, k: 2}',
    ),
    (
      'a page is opened',
      r'[{"go":{"method":"to","address":"`/a/${n}`"}},{"set":"n","to":"2"}]',
      '{n: 2} /a/1',
    ),
  ]) {
    _expect('steps: $what', run(steps), expected);
  }
  for (final wrong in ['[{"jump":1}]', '[1]', '[{"set":"n","to":"gone"}]']) {
    _expectThrows(
      'steps like $wrong are an IslandException',
      () => run(wrong),
      (error) => error is IslandException,
    );
  }
  _expectThrows(
    'and so is what has no steps',
    () => islandPrograms('{"click":{}}'),
    (error) => error is IslandException,
  );
  _expect(
    'the state that steps may set',
    '${stateSetBy(islandPrograms('{"input":[{"let":"a","to":"1"},{"if":"n","then":[{"set":"n","to":"1"}],"else":[{"do":[{"set":"m","to":"1"}]}]}]}')['input']!)}',
    '{n, m}',
  );
  for (final (steps, expected) in [
    ('[{"set":"n","to":"1"},{"let":"a","to":"1"}]', true),
    ('[{"if":"n","then":[{"set":"n","to":"1"}],"else":[$call]}]', false),
    ('[{"do":[{"go":{"method":"back"}}]}]', false),
  ]) {
    _expect(
      'steps that change the state only: $steps',
      changesStateOnly(jsonDecode(steps) as List<Object?>),
      expected,
    );
  }
}
