/// Elements, events, the window and timers of components, from the page to the
/// browser.
@Timeout(Duration(minutes: 2))
library;

import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _elements = r'''
function Row({ item, onRemove }, cycle) {
  const field = cycle.element();
  return (
    <li>
      <input ref={field} className="name" value={item.name} />
      <button className="edit" onClick={() => field.focus()}>Edit</button>
      <button className="remove" onClick={() => onRemove(item.id)}>Remove</button>
    </li>
  );
}

function Page(props, cycle) {
  const list = cycle.element();
  const extra = cycle.element();
  const menu = cycle.element();
  const button = cycle.element();
  const isOpen = cycle.state(false);
  const log = cycle.state('');
  const { width } = cycle.window;
  const items = cycle.state([{ id: 1, name: 'Tea' }, { id: 2, name: 'Milk' }]);

  cycle.on('keydown', () => { log.value = 'saved'; }, { key: 'Ctrl+S' });
  cycle.on('click', () => { log.value = 'outside'; }, { outside: [menu, button] });

  const keys = (e) => {
    if (e.key === 'ArrowDown') { e.preventDefault(); list.focusNext('.name'); }
    if (e.key === 'ArrowUp') { e.preventDefault(); list.focusPrevious('.name'); }
  };
  return (
    <main>
      <title>Elements</title>
      <h1>Elements</h1>
      <ul ref={list} onKeyDown={keys} onChange={() => { log.value = 'changed'; }}>
        {items.value.map((item) => <Row key={item.id} item={item}
          onRemove={(id) => { items.value = items.value.slice(1); log.value = `removed ${id}`; }} />)}
      </ul>
      <button id="add" onClick={() => {
        items.value = [...items.value, { id: 3, name: 'New' }];
        list.find('li:last-child .name').select();
      }}>Add</button>
      <button id="show" onClick={() => { isOpen.value = true; extra.focus(); }}>Show</button>
      {isOpen.value && <input id="extra" ref={extra} onFocus={() => { log.value = 'focused'; }} />}
      <button id="open" ref={button} onClick={() => {
        menu.togglePopover();
        menu.placeBy(button, 'bottom-start');
        log.value = menu.isOpen ? `${menu.left === button.left}` : 'closed';
      }}>Menu</button>
      <div id="menu" ref={menu} popover="manual" onMouseEnter={() => { log.value += '+'; }}><b id="inner">in it</b></div>
      <p id="log">{log.value}</p>
      <p id="width">{width}</p>
      <p id="wide">{width > 600 ? 'wide' : 'narrow'}</p>
      <button id="title" onClick={() => cycle.window.setTitle(`Now ${log.value}`)}>Title</button>
    </main>
  );
}
export default Page;
''';

const _questions = r'''
function Page(props, cycle) {
  const items = cycle.state(['Tea', 'Milk']);
  const isDirty = cycle.state(false);
  const log = cycle.state('');
  const remove = (item, index) => {
    if (!cycle.window.confirm(`Delete ${item}?`)) return;
    items.value = [...items.value.slice(0, index), ...items.value.slice(index + 1)];
  };
  const leave = () => {
    if (isDirty.value && !cycle.window.confirm('Leave?')) return;
    log.value += 'left ';
  };
  return (
    <main>
      <ul>{items.value.map((item, index) => <li key={item}><button className="remove" onClick={() => remove(item, index)}>{item}</button></li>)}</ul>
      <button id="touch" onClick={() => isDirty.value = true}>touch</button>
      <button id="leave" onClick={leave}>leave</button>
      <button id="keep" onClick={() => { const isSure = cycle.window.confirm('Keep?'); log.value += isSure ? 'yes ' : 'no '; }}>keep</button>
      <p id="log">{log.value}</p>
    </main>
  );
}
export default Page;
''';

const _timers = r'''
function Toast({ message, onClose }, cycle) {
  cycle.after(300, onClose, { when: message });
  return <p id="toast">{message}</p>;
}

function Page(props, cycle) {
  const message = cycle.state(null);
  const count = cycle.state(0);
  const isRunning = cycle.state(false);
  const started = cycle.state(0);
  cycle.every(40, () => count.value++, { when: isRunning.value });
  cycle.after(0, () => { started.value++; });
  return (
    <main>
      <title>Timers</title>
      <h1>Timers</h1>
      <Toast message={message.value} onClose={() => message.set(null)} />
      <button id="say" onClick={() => message.set('Saved')}>Say</button>
      <button id="run" onClick={() => isRunning.set(!isRunning.value)}>Run</button>
      <p id="count">{count.value}</p>
      <p id="started">{started.value}</p>
    </main>
  );
}
export default Page;
''';

void main() {
  test(
    'in the browser',
    skip: findBrowser() == null ? 'needs Chrome' : null,
    () async {
      final server = await serveFiles({
        'views/index.lah': _elements,
        'views/timers.lah': _timers,
        'views/questions.lah': _questions,
      }, clientRuntime: await buildClientRuntime());
      final browser = await openBrowser();
      await browser.open('${server.uri('/')}');

      Future<void> shows(String id, String text) => browser.until(
        'document.getElementById("$id").textContent === ${'"$text"'}',
      );
      Future<Object?> focused() => browser.eval(
        'document.activeElement.value ?? document.activeElement.id',
      );
      Future<void> click(String selector, [int index = 0]) => browser.eval(
        'document.querySelectorAll("$selector")[$index].click()',
      );
      Future<Object?> press(String key, [String init = '']) => browser.eval('''
document.activeElement.dispatchEvent(new KeyboardEvent('keydown',
  { key: '$key', bubbles: true, cancelable: true, $init }))''');

      // The window, as it is and not as the server took it.
      final width = await browser.eval('innerWidth');
      await shows('width', '$width');
      await shows('wide', (width! as num) > 600 ? 'wide' : 'narrow');

      // Each row has its own element.
      await click('.edit', 1);
      expect(await focused(), 'Milk');
      await click('.edit');
      expect(await focused(), 'Tea');

      // Keys, which the browser leaves alone then.
      expect(await press('ArrowDown'), false);
      expect(await focused(), 'Milk');
      expect(await press('ArrowDown'), false);
      expect(await focused(), 'Tea', reason: 'around');
      expect(await press('ArrowUp'), false);
      expect(await focused(), 'Milk');
      expect(await press('a'), true);

      // An element that is only there after the state changed.
      await click('#add');
      expect(await focused(), 'New');
      expect(
        await browser.eval('document.activeElement.selectionEnd'),
        3,
        reason: 'selected',
      );
      await click('.edit', 2);
      expect(await focused(), 'New', reason: 'of a row the browser made');
      await click('#show');
      expect(await browser.eval('document.activeElement.id'), 'extra');
      await shows('log', 'outside');

      // A key with another one; inside a row the change reaches the list.
      await press('s', 'ctrlKey: true');
      await shows('log', 'saved');
      await browser.eval('''
document.querySelector('.name')
  .dispatchEvent(new Event('change', { bubbles: true }))''');
      await shows('log', 'changed');

      // A popover next to its button. The click on it is not outside.
      await click('#open');
      await shows('log', 'true');
      await browser.eval(
        '''
document.getElementById('menu').dispatchEvent(new MouseEvent('mouseenter'));
document.getElementById('inner').dispatchEvent(new MouseEvent('mouseenter'))''',
      );
      await shows('log', 'true+');
      await click('#inner');
      await browser.eval('new Promise((done) => setTimeout(done, 50))');
      await shows('log', 'true+');
      await click('#open');
      await shows('log', 'closed');
      await click('h1');
      await shows('log', 'outside');

      await click('#title');
      await browser.until('document.title === "Now outside"');

      // Timers.
      await browser.open('${server.uri('/timers')}');
      await shows('started', '1');
      await shows('count', '0');
      await click('#say');
      await shows('toast', 'Saved');
      await shows('toast', '');
      await click('#say');
      await shows('toast', 'Saved');
      await shows('toast', '');

      await click('#run');
      await browser.until(
        'Number(document.getElementById("count").textContent) > 3',
      );
      await click('#run');
      await browser.eval('new Promise((done) => setTimeout(done, 20))');
      final stopped = await browser.eval(
        'document.getElementById("count").textContent',
      );
      await browser.eval('new Promise((done) => setTimeout(done, 150))');
      await shows('count', '$stopped');
      await shows('started', '1');

      // Questions, each asked only when its answer matters.
      await browser.open('${server.uri('/questions')}');
      await browser.eval(
        '''
window.asked = [];
window.confirm = (text) => { window.asked.push(text); return window.answer; }''',
      );
      Future<void> answers(bool answer) =>
          browser.eval('window.answer = $answer');
      Future<Object?> asked() =>
          browser.eval('window.asked.splice(0).join("|")');
      Future<Object?> items() => browser.eval(
        "[...document.querySelectorAll('.remove')].map((b) => b.textContent)"
        ".join('|')",
      );
      await answers(false);
      await click('.remove', 1);
      expect(await asked(), 'Delete Milk?');
      expect(await items(), 'Tea|Milk');
      await click('#leave');
      expect(await asked(), '');
      await shows('log', 'left ');
      await click('#touch');
      await click('#leave');
      expect(await asked(), 'Leave?');
      await click('#keep');
      await shows('log', 'left no ');
      await answers(true);
      await click('#leave');
      await click('#keep');
      await shows('log', 'left no left yes ');
      expect(await asked(), 'Keep?|Leave?|Keep?');
      await click('.remove');
      expect(await asked(), 'Delete Tea?');
      await browser.until("document.querySelectorAll('.remove').length === 1");
      expect(await items(), 'Milk');
      expect(browser.messages, isEmpty);
    },
  );

  test(
    'an element says when it comes into view, and when it leaves it',
    skip: findBrowser() == null ? 'needs Chrome' : null,
    () async {
      final server = await serveFiles({
        'views/index.lah': r'''
function Box({ name, onSeen }, cycle) {
  const isIn = cycle.state(false);
  return (
    <div id={name} style={{ height: 100 }}
      onEnterView={() => { isIn.value = true; onSeen(name); }}
      onLeaveView={() => isIn.value = false}>
      {isIn.value ? 'in' : 'out'}
    </div>
  );
}

function Page(props, cycle) {
  const log = cycle.state('');
  const extra = cycle.state([]);
  const wanted = cycle.state(true);
  const once = cycle.state(0);
  const add = (name) => { log.value += name + ' '; };
  return (
    <main>
      <title>View</title>
      <p id="log" style={{ position: 'fixed' }}>{log.value}</p>
      <p id="once" style={{ position: 'fixed', top: 40 }}>{once.value}</p>
      <button id="add" style={{ position: 'fixed', top: 80 }} onClick={() => extra.value = [...extra.value, 'extra']}>Add</button>
      <Box name="top" onSeen={add} />
      <div style={{ height: 3000 }} />
      <Box name="far" onSeen={add} />
      <section style={{ height: 10 }} onEnterView={() => { if (wanted.value) { once.value++; wanted.value = false; } }} />
      {extra.value.map((name) => <Box key={name} name={name} onSeen={add} />)}
    </main>
  );
}
export default Page;
''',
      }, clientRuntime: await buildClientRuntime());
      final browser = await openBrowser();
      await browser.open('${server.uri('/')}');
      Future<void> shows(String id, String text) => browser.until(
        'document.getElementById("$id")?.textContent.trim() === "$text"',
      );
      Future<void> scrollTo(String y) => browser.eval('scrollTo(0, $y)');

      // Those in view hear it as soon as the page is there, and no others.
      await shows('top', 'in');
      await shows('log', 'top');
      expect(await browser.text('#far'), 'out');

      await scrollTo('document.body.scrollHeight');
      await shows('far', 'in');
      await shows('top', 'out');
      await shows('log', 'top far');
      await shows('once', '1');

      await scrollTo('0');
      await shows('top', 'in');
      await shows('far', 'out');
      await scrollTo('document.body.scrollHeight');
      await shows('log', 'top far top far');
      await shows('once', '1');

      // One that the browser makes is watched as well.
      await browser.click('#add');
      await browser.eval('scrollTo(0, document.body.scrollHeight)');
      await shows('extra', 'in');
      expect(browser.messages, isEmpty);
      expect(browser.errors, isEmpty);
    },
  );

  test(
    'a handler sees the window as it is when it runs',
    skip: findBrowser() == null ? 'needs Chrome' : null,
    () async {
      final server = await serveFiles({
        'views/index.lah': r'''
function Inner({ y }, cycle) {
  const seen = cycle.state('-');
  return <button id="inner" onClick={() => seen.value = `${y}`}>{seen.value}</button>;
}

function Page(props, cycle) {
  const y = cycle.state(-1);
  const clicked = cycle.state(-1);
  const views = cycle.state('');
  const last = cycle.state(-1);
  cycle.on('scroll', () => { y.value = cycle.window.scrollY; });
  cycle.on('visibilitychange', () => { views.value += cycle.window.isVisible ? 'seen ' : 'away '; });
  cycle.after(1, () => last.value = cycle.window.scrollY, { when: clicked.value });
  return (
    <main style={{ height: 5000 }}>
      <title>Window</title>
      <p id="y">{y.value}</p>
      <p id="views">{views.value}</p>
      <p id="last">{last.value}</p>
      <button id="ask" onClick={() => clicked.value = cycle.window.scrollY}>{clicked.value}</button>
      <Inner y={cycle.window.scrollY} />
    </main>
  );
}
export default Page;
''',
      }, clientRuntime: await buildClientRuntime());
      final browser = await openBrowser();
      await browser.open('${server.uri('/')}');
      Future<void> shows(String id, String text) => browser.until(
        'document.getElementById("$id").textContent === "$text"',
      );

      // One jump is one event: there is no later one that would correct it.
      for (final y in [700, 90, 0]) {
        await browser.eval('scrollTo(0, $y)');
        await shows('y', '$y');
      }

      // Before the browser has told anybody that it scrolled. The timer that the
      // first click starts runs after the last line.
      await browser.eval('''
scrollTo(0, 300);
document.getElementById('ask').click();
document.getElementById('inner').click();
scrollTo(0, 400);''');
      await shows('ask', '300');
      await shows('inner', '300');
      await shows('last', '400');

      for (final state in ['hidden', 'visible']) {
        await browser.eval('''
Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => '$state' });
document.dispatchEvent(new Event('visibilitychange'));''');
      }
      await shows('views', 'away seen ');
      expect(browser.messages, isEmpty);
    },
  );
}
