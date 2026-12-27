// node test/tags.js
const assert = require('assert');
const { openedBy } = require('../lib/tags');

const opened = {
  '<p>': 'p',
  '<Card title="a">': 'Card',
  '<Menu.Item>': 'Menu.Item',
  '<>': '',
  'return <main>': 'main',
  '<ul>{items.map((item) => <li>': 'li',
  '<button onClick={() => setN(n + 1)}>': 'button',
  '<p title="a > b" class={a > b ? "x" : \'}\'}>': 'p',
  '<Card\n  title="a"\n  style={{ color: \'red\' }}\n>': 'Card',
  '<p>Hello <b>': 'b',
  "<p>It isn't <b>": 'b',
  '<p>{name}, <b>': 'b',
  '{open && <p>': 'p',
  '{a < b && <p>': 'p',
};
const nothing = [
  '<br>', '<input value={a}>', '<Card />', '<Card title="a"/>', '</p>', '</>',
  '<button onClick={() =>', '(item) =>', 'a >', 'if (a <b && c >', 'i <n; i >',
  'x => a <b && c >', "const text = '<b>", 'const text = "<b>', '<p title="<b>', '',
];
for (const [text, name] of Object.entries(opened)) assert.strictEqual(openedBy(text), name, text);
for (const text of nothing) assert.strictEqual(openedBy(text), null, text);
// A long file without a tag is no reason to wait.
const long = 'a < b; '.repeat(600) + '>';
const begin = process.hrtime.bigint();
openedBy(long);
assert(process.hrtime.bigint() - begin < 100_000_000n, 'too slow');
console.log('tags: passed');
