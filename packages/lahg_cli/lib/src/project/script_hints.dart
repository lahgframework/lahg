/// Saying what a script of an application does, and how LAH does the same.
library;

/// What a script does in one way, and what LAH has instead.
typedef ScriptHint = ({List<int> lines, String found, String instead});

/// The events of `cycle.on`: whatever happens to the window or the document.
final _global = RegExp(
  r'''\b(?:window|document|self)\s*\.\s*addEventListener\(\s*['"`](\w+)''',
);
final _ofElement = RegExp(r'''\baddEventListener\(\s*['"`](\w+)''');
final _preference = RegExp('prefers-(color-scheme|reduced-motion)');

/// What to look for besides events, with what it is called and what does the
/// same.
final _kinds = <(RegExp, String, String)>[
  (
    RegExp(r'\bIntersectionObserver\b'),
    'IntersectionObserver',
    'onEnterView and onLeaveView on the element, or animation-timeline in CSS',
  ),
  (RegExp(r'\bsetInterval\('), 'setInterval', 'cycle.every(1000, …)'),
  (RegExp(r'\bsetTimeout\('), 'setTimeout', 'cycle.after(1000, …)'),
  (
    RegExp(r'\brequestAnimationFrame\('),
    'requestAnimationFrame',
    'state and a transition in CSS, or cycle.every(40, …)',
  ),
  (
    RegExp(r'\b(?:local|session)Storage\b'),
    'localStorage',
    "cycle.state('', { share: 'name', keep: true }) for the tab, or a cookie "
        'of a server function for longer',
  ),
  (
    RegExp(r'\bdocument\s*\.\s*cookie\b'),
    'document.cookie',
    'a server function with context.setCookie, and context.cookie in the data '
        'of the page',
  ),
  (
    RegExp(r'\b(?:fetch\(|XMLHttpRequest\b)'),
    'fetch',
    'cycle.query to show something, cycle.action to change something',
  ),
  (
    RegExp(r'\b(?:querySelector(?:All)?|getElements?By\w+)\('),
    'querySelector',
    'state that the markup shows, or cycle.element() as the ref of the element',
  ),
  (
    RegExp(
      r'\.(?:classList|innerHTML|outerHTML|textContent|innerText|style)\b'
      r'|\b(?:createElement|appendChild|insertAdjacentHTML|setAttribute)\(',
    ),
    'changes to elements',
    'state in the markup, such as className={isOpen.value ? '
        "'open' : ''}",
  ),
  (
    RegExp(r'\b(?:window\s*\.\s*|document\s*\.\s*)?(?:location|history)\s*\.'),
    'location',
    'cycle.navigator',
  ),
  (
    RegExp(r'\bnavigator\s*\.\s*clipboard\b'),
    'navigator.clipboard',
    'cycle.window.copy(text)',
  ),
  (
    RegExp(r'\bscroll(?:To|By)\('),
    'scrollTo',
    'cycle.window.scrollTo({ top: 0, smooth: true })',
  ),
];

/// What the [script] of an application does, in the order of its lines. Only
/// what is recognized is there: a script may do more.
List<ScriptHint> scriptHints(String script) {
  final found = <(String, String), List<int>>{};
  void add(int line, String what, String instead) {
    final lines = found[(what, instead)] ??= [];
    if (lines.lastOrNull != line) lines.add(line);
  }

  var line = 0;
  for (final text in _withoutComments(script).split('\n')) {
    line++;
    final ofPage = {for (final match in _global.allMatches(text)) match[1]!};
    for (final event in ofPage) {
      add(line, 'the event $event of the page', _ofPage(event));
    }
    for (final match in _ofElement.allMatches(text)) {
      if (ofPage.contains(match[1])) continue;
      add(line, 'the event ${match[1]} of an element', _handler(match[1]!));
    }
    if (text.contains('matchMedia')) {
      final asked = _preference.firstMatch(text)?[1];
      add(line, 'matchMedia', switch (asked) {
        'color-scheme' => 'cycle.window.prefersDark',
        'reduced-motion' => 'cycle.window.prefersReducedMotion',
        _ => '@media in CSS, or cycle.window.width',
      });
    }
    for (final (pattern, what, instead) in _kinds) {
      if (pattern.hasMatch(text)) add(line, what, instead);
    }
  }
  return [
    for (final MapEntry(key: (what, instead), value: lines) in found.entries)
      (lines: lines, found: what, instead: instead),
  ]..sort((a, b) => a.lines.first.compareTo(b.lines.first));
}

/// Events that a script often hears from the whole page, though one element is
/// meant.
const _delegated = {'click', 'submit', 'input', 'change'};

String _ofPage(String event) => _delegated.contains(event)
    ? "${_handler(event)} on the element, or cycle.on('$event', …)"
    : "cycle.on('$event', …)";

/// `mouseenter` → `onMouseEnter={…}`.
String _handler(String event) {
  final name = event.replaceFirstMapped(
    RegExp('^(mouse|pointer|key|touch|drag|focus|context|dbl)([a-z])'),
    (match) => '${match[1]}${match[2]!.toUpperCase()}',
  );
  return 'on${name[0].toUpperCase()}${name.substring(1)}={…}';
}

/// [script] with its comments empty, on as many lines.
String _withoutComments(String script) => script
    .replaceAllMapped(
      RegExp(r'/\*.*?\*/', dotAll: true),
      (match) => '\n' * '\n'.allMatches(match[0]!).length,
    )
    .replaceAll(RegExp(r'(?<=^|\s)//.*', multiLine: true), '');
