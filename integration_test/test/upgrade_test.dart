/// An application of LAHG 1.x, with everything that 2.0 took away: refused
/// with the places, changed by `lahg migrate`, then developed, built, started
/// and used in a real browser.
library;

import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import 'command.dart';

const Map<String, String> _files = {
  'views/index.html': '''
<!DOCTYPE html>
<html lang="id">
<head><title>Toko</title></head>
<body class="shop">
  <!-- the shop -->
  <div id="root" module="../components/app.jsx"></div>
</body>
</html>
''',
  'views/about.html': '<h1>Tentang</h1><a href="/">Toko</a>',
  'views/404.html': '<h1>Tidak ada</h1>',
  'views/new.lah': '''
import Counter from '../components/counter.jsx';

export default () => <main><title>New</title><Counter start={5} /></main>;
''',
  'components/app.jsx': '''
import './app.css';
import Counter from './counter.jsx';

function App() {
  return <main className="app"><h1>Toko</h1><Counter start={1} /></main>;
}

export default App;
''',
  'components/counter.jsx': '''
function Counter({ start }) {
  const [n, setN] = useState(start);
  return <button id="add" onClick={() => setN(n + 1)}>{n}</button>;
}

export default Counter;
''',
  'components/app.css': '.app { color: rgb(1, 2, 3); }',
  'public/old.js': 'go();',
  'lib/app.dart': '''
import 'package:lahg_server/lahg_server.dart';

LahgServer createApp({int port = 8080}) => LahgServer(
  root: '.',
  port: port,
  views: 'views',
  publicDir: 'public',
  routes: (lahg) => lahg.get('/tentang', file: 'views/about.html'),
);
''',
};

void main() {
  final chromePath = findBrowser();
  late Directory folder;
  setUpAll(() => folder = Directory.systemTemp.createTempSync('lahg_upgrade_'));
  tearDownAll(() => deleteFolder(folder));

  test(
    'an application of 1.x is refused, migrated and runs',
    () async {
      Future<String> run(
        Directory at,
        List<String> arguments,
        int expected,
      ) async {
        final command = Command(at, arguments);
        final output = () => command.output.join('\n');
        expect(
          await command.exitCode,
          expected,
          reason: '$arguments\n${output()}',
        );
        return output();
      }

      await run(folder, ['create', 'shop'], ExitCode.success);
      final project = Directory('${folder.path}/shop');
      File('${project.path}/views/index.lah').deleteSync();
      _files.forEach(
        (path, text) => File('${project.path}/$path')
          ..createSync(recursive: true)
          ..writeAsStringSync(text),
      );

      // Refused, and nothing half done is left.
      for (final command in ['analyze', 'build']) {
        final output = await run(project, [command], ExitCode.compilation);
        expect('LAHG2004'.allMatches(output).length, greaterThan(5));
        for (final place in [
          'views/index.html', 'views/about.html', 'views/404.html', //
          'views/new.lah:1:21', 'components/app.jsx', 'public/old.js',
        ]) {
          expect(output, contains('at $place'), reason: command);
        }
        expect(output, contains('run "lahg migrate"'));
      }
      expect(File('${project.path}/build/lahg.json').existsSync(), isFalse);

      // The script is left to do by hand.
      final migrated = await run(project, ['migrate'], ExitCode.failure);
      expect(migrated, contains('public/old.js'));
      expect(migrated, contains('1 places to look at'));
      await run(project, ['build'], ExitCode.compilation);
      File('${project.path}/public/old.js').deleteSync();
      await run(project, ['migrate', '--check'], ExitCode.success);
      await run(project, ['analyze', '--strict'], ExitCode.success);

      final chrome = await Browser.launch(chromePath!);
      addTearDown(chrome.close);

      /// What the application was and has to be.
      Future<void> use(String url) async {
        await chrome.open('$url/');
        expect(
          await chrome.eval(
            '[document.documentElement.lang, document.title, '
            'document.body.className, '
            'getComputedStyle(document.querySelector(".app")).color].join("|")',
          ),
          'id|Toko|shop|rgb(1, 2, 3)',
        );
        await chrome.click('#add');
        await chrome.until("document.querySelector('#add').textContent == '2'");
        await chrome.open('$url/new');
        await chrome.click('#add');
        await chrome.until("document.querySelector('#add').textContent == '6'");
        for (final path in ['/about', '/tentang']) {
          await chrome.open('$url$path');
          expect(await chrome.text('h1'), 'Tentang', reason: path);
        }
        final client = HttpClient();
        try {
          for (final path in [
            '/about.html', '/index.html', '/app', '/components/app.jsx', //
            '/components/app.lah', '/old.js',
          ]) {
            final request = await client.getUrl(Uri.parse('$url$path'));
            request.headers.set(HttpHeaders.acceptHeader, 'text/html');
            final answer = await request.close();
            final body = await answer.transform(systemEncoding.decoder).join();
            expect(answer.statusCode, 404, reason: path);
            expect(body, contains('Tidak ada'), reason: path);
          }
        } finally {
          client.close(force: true);
        }
      }

      final dev = Command(project, ['dev', '--port', '0']);
      addTearDown(dev.interrupt);
      final url = addressIn(await dev.says('serving shop at'));
      await use(url);

      // One that comes back is reported at once, and again it goes.
      final known = dev.output.length;
      final old = File('${project.path}/views/old.html')
        ..writeAsStringSync('<p>old</p>');
      await dev.says('views/old.html', start: known);
      old.deleteSync();
      expect(await dev.interrupt(), ExitCode.success);

      await run(project, ['build', '--strict'], ExitCode.success);
      final start = Command(project, ['start', '--port', '0']);
      addTearDown(start.interrupt);
      await use(addressIn(await start.says('http://')));
      expect(chrome.errors, isEmpty);
      expect(await start.interrupt(), ExitCode.success);
    },
    skip: chromePath == null ? 'needs Chrome' : false,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
