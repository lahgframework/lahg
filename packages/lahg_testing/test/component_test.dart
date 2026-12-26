import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _form = r'''
import './look.css';
function Field({ id, label }) {
  return <p><label htmlFor={id}>{label}</label> <input id={id} /></p>;
}
function Page({ user }) {
  const [open, setOpen] = useState(false);
  return (
    <main>
      <h1>Hello {user}</h1>
      <Field id="email" label="Email" />
      <button aria-label="Close dialog" onClick={() => setOpen(!open)}>x</button>
      <button>Save <span aria-hidden="true">*</span></button>
      <label><input type="checkbox" /> Remember me</label>
      <a href="/">Home</a>
    </main>
  );
}
export default Page;
''';

List<String> _problems(String body) =>
    accessibilityProblems(parseDocument('<body>$body'));

void main() {
  test('renders a component and finds things in it', () {
    final root = projectWith({'look.css': 'h1 { color: teal }'});
    final view = renderComponent(_form, props: {'user': 'Ada'}, root: root);
    expect(view.find('h1').text, 'Hello Ada');
    expect(view.text, startsWith('Hello Ada Email'));
    expect(view.css, contains('teal'));
    expect(view.field('Email').id, 'email');
    expect(view.field('Remember me').attributes['type'], 'checkbox');
    expect(view.role('button', name: 'Close dialog').text, 'x');
    expect(view.role('button', name: 'Save'), isNotNull);
    expect(view.role('link', name: 'Home').attributes['href'], '/');
    expect(view.all('label'), hasLength(2));
    expect(view, isAccessible);
  });

  test('does not look into templates', () {
    final view = Rendered('<p>a</p><template><p>b</p></template>');
    expect(view.find('p').text, 'a');
    expect(view.text, 'a');
  });

  test('renders a file', () {
    final root = projectWith({
      'views/a.lah':
          'function A({ n }) { return <i>{n + 1}</i>; }\n'
          'export default A;',
    });
    expect(renderFile('views/a.lah', root: root, props: {'n': 1}).text, '2');
  });

  test('says what it looked for, and in what', () {
    final view = Rendered('<p>one</p><p>two</p>');
    for (final (look, message) in [
      (() => view.find('b'), 'no element instead of one'),
      (() => view.find('p'), '2 elements instead of one'),
      (() => view.role('button', name: 'Go'), 'the role button and the name'),
      (() => view.field('Email'), 'labelled "Email"'),
    ]) {
      expect(
        look,
        throwsA(
          isA<TestFailure>().having(
            (e) => e.message,
            'message',
            allOf(contains(message), contains('<p>one</p>')),
          ),
        ),
      );
    }
  });

  test('a warning of the compiler fails, unless it is expected', () {
    const source = '''
function Page() {
  const [n, setN] = useState(0);
  return <button onClick={() => { for (const a of [1]) { setN(a); } }}>{n}</button>;
}
export default Page;''';
    expect(() => renderComponent(source), throwsA(isA<TestFailure>()));
    final view = renderComponent(source, allowWarnings: true);
    expect(view.warnings, isNotEmpty);
  });

  test('accessible names', () {
    String name(String html) =>
        accessibleName(parseDocument('<body>$html').querySelector('[data-x]')!);
    for (final (html, expected) in [
      ('<button data-x> Save\n now </button>', 'Save now'),
      ('<button data-x><img src=a alt="Search"></button>', 'Search'),
      ('<button data-x title="Close"></button>', 'Close'),
      ('<button data-x aria-label="Close">x</button>', 'Close'),
      (
        '<b id=a>One</b><b id=b>Two</b><i data-x aria-labelledby="a b">', //
        'One Two',
      ),
      ('<label for=f>Name</label><input id=f data-x>', 'Name'),
      ('<label>Name <input data-x></label>', 'Name'),
      ('<label>Color <select data-x><option>Red</select></label>', 'Color'),
      ('<input data-x placeholder="Name">', ''),
      ('<input data-x type=submit value=Go>', 'Go'),
      ('<fieldset data-x><legend>Size</legend></fieldset>', 'Size'),
      ('<dialog data-x><p>Sure?</p></dialog>', ''),
    ]) {
      expect(name(html), expected, reason: html);
    }
  });

  group('accessibility problems', () {
    for (final (html, problem) in [
      ('<input>', 'textbox without an accessible name'),
      ('<input placeholder="Email">', 'textbox without an accessible name'),
      ('<button><svg></svg></button>', 'button without an accessible name'),
      ('<a href="/"></a>', 'link without an accessible name'),
      ('<img src="a.png">', 'image without alt'),
      ('<dialog open><p>Sure?</p></dialog>', 'dialog without'),
      ('<b id="a"></b><b id="a"></b>', 'the id "a" is used twice'),
      ('<label for="nope">Email</label>', 'for names "nope"'),
      ('<p aria-describedby="nope"></p>', 'aria-describedby names "nope"'),
      ('<div role="button">Go</div>', 'button that cannot be focused'),
      ('<p aria-hidden="true"><button>Go</button></p>', 'focusable, but'),
    ]) {
      test(html, () => expect(_problems(html), [contains(problem)]));
    }

    test('none where there are none', () {
      for (final html in [
        '<img src="a.png" alt="">',
        '<input type="hidden" name="a">',
        '<p hidden><input></p>',
        '<div role="button" tabindex="0">Go</div>',
        '<button disabled>Go</button>',
        '<a role="link" aria-disabled="true">Go</a>',
        '<b id="a"></b><template><b id="a"></b><img></template>',
        '<dialog aria-labelledby="t"><h2 id="t">Sure?</h2></dialog>',
        '<p aria-hidden="true"><button tabindex="-1">Go</button></p>',
      ]) {
        expect(_problems(html), isEmpty, reason: html);
      }
    });

    test('the matcher shows them', () {
      expect(
        () => expect(Rendered('<input>'), isAccessible),
        throwsA(
          isA<TestFailure>().having(
            (e) => e.message,
            'message',
            contains('textbox without an accessible name: <input>'),
          ),
        ),
      );
    });
  });
}
