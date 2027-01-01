// Runs test/index.js in a VS Code of its own: node test/run.js [lahg command]
// A window opens for a few seconds.
const { spawnSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

require('./tags');

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'lahg_code_'));
const write = (file, text) => {
  fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
  fs.writeFileSync(path.join(root, file), text);
};
write('user/User/settings.json', JSON.stringify({
  'lahg.path': process.argv[2] ?? '',
  'security.workspace.trust.enabled': false,
  'telemetry.telemetryLevel': 'off',
  'update.mode': 'none',
}));
const server = path.join(__dirname, '../../../packages/lahg_server').replaceAll('\\', '/');
write('app/pubspec.yaml', `name: app
environment:
  sdk: ^3.14.0
dependencies:
  lahg_server:
    path: ${server}
`);
write('app/lib/functions.dart', "void functions(app) {\n  app.rpc('tasks.list', list);\n  app.rpc('tasks.add', add);\n}\n");
write('app/components/card.lah', 'function Card({ title }) {\n  return <b>{title}</b>;\n}\n\nexport default Card;\n');
write('app/views/index.lah', "import Card from '../components/card.lah';\n\nfunction Home() {\nreturn <Card title={missing} />;\n}\n\nexport default Home;\n");

const windows = process.platform === 'win32';
const quote = (text) => (windows ? `"${text}"` : text);
const result = spawnSync(
  'code',
  [
    `--extensionDevelopmentPath=${path.dirname(__dirname)}`,
    `--extensionTestsPath=${__dirname}`,
    `--user-data-dir=${path.join(root, 'user')}`,
    `--extensions-dir=${path.join(root, 'extensions')}`,
    '--skip-welcome',
    '--skip-release-notes',
    '--wait',
    path.join(root, 'app'),
  ].map(quote),
  { shell: windows, stdio: 'inherit', env: { ...process.env, LAHG_TEST_RESULT: path.join(root, 'result') } },
);
let report = 'the tests did not run';
try {
  report = fs.readFileSync(path.join(root, 'result'), 'utf8');
} catch {}
fs.rmSync(root, { recursive: true, force: true, maxRetries: 20, retryDelay: 200 });
console.log(report);
process.exit(report === 'passed' ? 0 : result.status || 1);
