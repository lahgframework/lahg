import 'package:electronic_shop/app.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

/// What the server sends and answers. What happens in the browser is in
/// `browser_test.dart`.
void main() {
  Future<TestServer> shop() => startServer(createApp(port: 0));

  test(
    'every page is there, with its title and no script of its own',
    () async {
      final client = (await shop()).client();
      for (final (path, title) in [
        ('/', 'Voltra — modern electronics, chosen by people who repair them'),
        ('/shop', 'Shop — Voltra'),
        ('/about', 'Our story — Voltra'),
        ('/cart', 'Basket — Voltra'),
        ('/product/aurora-pro', 'Aurora Pro 14 — Voltra'),
      ]) {
        final page = await client.get(path);
        expect(page.status, 200, reason: path);
        expect(page.body, contains('<title>$title</title>'), reason: path);
        expect(page.body, isNot(contains('/js/main.js')), reason: path);
      }
      expect((await client.get('/js/main.js')).status, 404);
    },
  );

  test('an address that leads nowhere gets the page for it', () async {
    final client = (await shop()).client();
    for (final path in ['/nowhere', '/product/nothing', '/product/%3Cb%3E']) {
      final page = await client.get(path);
      expect(page.status, 404, reason: path);
      expect(page.header('content-type'), contains('text/html'), reason: path);
      expect(page.body, contains('This page shorted out'), reason: path);
    }
  });

  test('the shop filters by what the address says', () async {
    final client = (await shop()).client();
    final page = await client.get('/shop?category=audio');
    expect(page.body, contains('Nimbus ANC'));
    expect(page.body, isNot(contains('Flux Pad Controller')));
    expect(
      (await client.get('/shop?q=zzz')).body,
      contains('Nothing matches that yet'),
    );
  });

  test('the field of the search has what was searched for', () async {
    final client = (await shop()).client();
    String field(String html) =>
        RegExp('<input[^>]*name="q"[^>]*>')
            .allMatches(html.substring(html.indexOf('class="filters"')))
            .first[0]!;

    final page = (await client.get('/shop?q=pro&category=laptops')).body;
    expect(field(page), contains('value="pro"'));
    expect(page, isNot(contains('defaultValue')));
    expect(field((await client.get('/shop')).body), isNot(contains('pro"')));
    expect(
      field((await client.get('/shop?q=%22%3E%3Cb%3E')).body),
      contains('value="&quot;&gt;&lt;b&gt;"'),
    );
  });

  test('the theme a visitor chose is in the next page', () async {
    final client = (await shop()).client();
    // Not anywhere in the page: its styles name the themes as well.
    Future<String?> themeOf(String path) async =>
        RegExp('<html[^>]* data-theme="([^"]*)"')
            .firstMatch((await client.get(path)).body)?[1];

    const paths = ['/', '/about', '/nowhere', '/product/nothing'];
    for (final path in paths) {
      expect(await themeOf(path), 'dark', reason: path);
    }

    expect((await client.call('theme.set', {'theme': 'light'})).data, 'light');
    for (final path in paths) {
      expect(await themeOf(path), 'light', reason: path);
    }
    final wrong = await client.call('theme.set', {'theme': '"><script>'});
    expect(wrong.status, 422);
  });

  test('the deal says how much time it has left', () async {
    final client = (await shop()).client();
    final left = (await client.call('deal.left', {})).data! as int;
    expect(left, inInclusiveRange(1, 38 * 3600));
  });

  test('the basket adds up, and the checkout empties it', () async {
    final client = (await shop()).client();
    await client.call('cart.add', {'id': 'nimbus-anc', 'qty': 2});
    final basket = (await client.call('cart.list', {})).data! as Map;
    expect((basket['count'], basket['subtotal']), (2, '498.00'));

    await client.call('cart.promo', {'code': 'neon10'});
    expect(
      ((await client.call('cart.list', {})).data! as Map)['total'],
      '448.20',
    );

    final details = {
      'name': 'Ada Byron',
      'email': 'ada@example.com',
      'address': '1 Harbour Street',
      'city': 'Lagos',
      'postal': '10101',
    };
    final order = await client.call('checkout.place', details);
    expect((order.data! as Map)['order'], startsWith('VLT-'));
    expect((await client.call('checkout.place', details)).status, 409);
  });
}
