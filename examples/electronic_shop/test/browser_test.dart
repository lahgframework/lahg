import 'package:electronic_shop/app.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

/// What happens in the pages, in a headless Chrome.
void main() {
  if (findBrowser() == null) {
    test('the pages in a browser', () {}, skip: 'needs Chrome');
    return;
  }

  late TestServer server;
  late Browser browser;

  setUpAll(() async => runtime = await buildClientRuntime());

  setUp(() async {
    server = await startServer(createApp(port: 0, clientRuntime: runtime));
    browser = await openBrowser();
  });

  Future<void> open(String path) => browser.open('${server.uri(path)}');
  Future<Object?> read(String js) => browser.eval(js);
  Future<void> scrollTo(String y) =>
      browser.eval('window.scrollTo({top: $y, behavior: "instant"})');
  Future<void> bring(String selector) => browser.eval(
    'document.querySelector("$selector")'
    '.scrollIntoView({block: "center", behavior: "instant"})',
  );

  test('pages come to life without problems', () async {
    for (final path in [
      '/',
      '/shop',
      '/product/aurora-pro',
      '/about',
      '/cart',
    ]) {
      await open(path);
      // The bar follows the page to its end only when all of it came to life.
      await scrollTo('document.documentElement.scrollHeight');
      await browser.until(
        'document.querySelector(".progress-bar").style.transform !== "scaleX(0)"',
      );
      expect(browser.messages, isEmpty, reason: path);
    }
    expect(browser.errors, isEmpty);
  });

  test('the theme changes at once, and the next page has it', () async {
    await open('/');
    const theme = 'document.documentElement.dataset.theme';
    expect(await read(theme), 'dark');
    await browser.click('[aria-label="Switch to light theme"]');
    await browser.until('$theme === "light"');
    await browser.until(
      '!!document.querySelector(\'[aria-label="Switch to dark theme"]\')',
    );
    await open('/shop');
    expect(await read(theme), 'light');
    await browser.click('[aria-label="Switch to dark theme"]');
    await browser.until('$theme === "dark"');
  });

  test('scrolling moves the bar, the header, the picture and the way back', () async {
    await open('/');
    const bar =
        'document.querySelector(".progress-bar").getBoundingClientRect().width / document.documentElement.clientWidth';
    const picture = 'document.querySelector(".hero-bg").style.transform';
    expect(
      await read('document.querySelector(".site-header.scrolled")'),
      isNull,
    );
    final before = await read(picture);

    await scrollTo('300');
    await browser.until('!!document.querySelector(".site-header.scrolled")');
    await browser.until('$picture !== ${_quoted(before)}');
    expect(await read('document.querySelector(".back-top.show")'), isNull);

    await scrollTo('document.documentElement.scrollHeight');
    await browser.until('$bar > 0.99');
    await browser.until('!!document.querySelector(".back-top.show")');
    await browser.click('.back-top');
    await browser.until('window.scrollY === 0 && $bar < 0.01');
  });

  test('the numbers count up to what the server said', () async {
    await open('/');
    const first = 'document.querySelector(".stat-num").textContent.trim()';
    expect(await read(first), '128,000+');
    await bring('.stat-num');
    await browser.until('$first !== "128,000+"');
    await browser.until('$first === "128,000+"');
  });

  test('the countdown runs', () async {
    await open('/');
    const time =
        'document.querySelector(".countdown").textContent.replace(/\\s+/g, "")';
    final start = await read(time);
    expect(start, matches(r'^0[01]Days\d\dHours\d\dMinutes\d\dSeconds$'));
    await browser.until('$time !== ${_quoted(start)}');
  });

  test('the quotes go on and back, all the way round', () async {
    await open('/');
    await bring('.quote-nav');
    const shown =
        '[...document.querySelectorAll(".quote-slide")].findIndex((s) => s.classList.contains("on"))';
    final count =
        await read('document.querySelectorAll(".quote-slide").length') as num;
    expect(await read(shown), 0);
    await browser.click('[aria-label="Previous quote"]');
    await browser.until('$shown === ${count - 1}');
    await browser.click('[aria-label="Next quote"]');
    await browser.until('$shown === 0');
    await browser.click('[aria-label="Quote 2"]');
    await browser.until('$shown === 1');
    expect(
      await read(
        'document.querySelectorAll(".quote-slide.on, .dot.on").length',
      ),
      2,
    );
  });

  test('a heart is kept on the next page, and a message says so', () async {
    await open('/');
    await bring('.p-card .wish');
    await browser.click('.p-card .wish');
    await browser.until('!!document.querySelector(".toast")');
    expect(await browser.text('.toast'), 'Saved to your wishlist');
    expect(await read('location.pathname'), '/');
    await browser.until('!document.querySelector(".toast")');

    final name = await browser.text('.p-card .p-name');
    await open('/shop');
    await browser.until(
      '[...document.querySelectorAll(".p-card")].some((c) => '
      'c.querySelector(".wish.on") && c.querySelector(".p-name").textContent.trim() === ${_quoted(name)})',
    );
    await open('/');
    await browser.until('!!document.querySelector(".wish.on")');
    await bring('.wish.on');
    await browser.click('.wish.on');
    await browser.until('!document.querySelector(".wish.on")');
    expect(await browser.text('.toast'), 'Removed from your wishlist');
  });

  test('a card leans towards the mouse, and back', () async {
    await open('/');
    await bring('.p-card .p-name');
    const card = 'document.querySelector(".p-card").style.transform';
    await browser.hover('.p-card .p-name');
    await browser.until('$card.includes("rotateX")');
    await browser.hover('.site-header .brand');
    await browser.until('$card === "none"');
  });

  test('a product has three views and three tabs', () async {
    await open('/product/aurora-pro');
    for (final (label, view) in [
      ('Detail', 'close'),
      ('In use', 'back'),
      ('Front', 'front'),
    ]) {
      await browser.click('[aria-label="$label view"]');
      await browser.until('!!document.querySelector(".gal-main.view-$view")');
      expect(await read('document.querySelectorAll(".thumb.on").length'), 1);
    }

    const open_ =
        '[...document.querySelectorAll(".tab-panel")].filter((p) => !p.hidden).map((p) => p.querySelector("h2").textContent).join()';
    expect(await read(open_), 'Why it is on the shelf');
    await bring('.tabs');
    await browser.click('.tab:nth-child(2)');
    await browser.until('$open_ === "Specification"');
    await browser.click('.tab:nth-child(3)');
    await browser.until('$open_ === "What owners say"');
    await browser.click('.tab:nth-child(1)');
    await browser.until('$open_ === "Why it is on the shelf"');
  });

  test('a product goes into the basket and out again', () async {
    await open('/product/aurora-pro');
    await browser.click('[aria-label="One more"]');
    await browser.click('.buy-row .btn-primary');
    await browser.until(
      'document.querySelector(".cart-count")?.textContent.trim() === "2"',
    );
    await open('/cart');
    await browser.until('!!document.querySelector(".cart-lines .line")');
    expect(await browser.text('.line-total'), r'$2,598.00');
    await browser.click('.line .remove-btn');
    await browser.until(
      'document.body.textContent.includes("Nothing in here yet")',
    );
    await browser.until('!document.querySelector(".cart-count")');
  });

  test('the menu of small windows opens and closes', () async {
    await open('/');
    const button = 'document.querySelector(".menu-btn")';
    for (final isOpen in [true, false]) {
      // It is not visible at this width, so it cannot be clicked like the rest.
      await browser.eval('$button.click()');
      await browser.until(
        '!!document.querySelector(".mobile-panel.open") === $isOpen',
      );
      expect(await read('$button.getAttribute("aria-expanded")'), '$isOpen');
    }
  });

  test('the header fits into every window, and the menu can be reached', () async {
    await open('/nowhere');
    for (final width in [320, 390, 768, 980, 981, 1280]) {
      // A frame is a window of its own width.
      await browser.eval('''
        document.body.innerHTML =
          '<iframe src="/" style="width: ${width}px; height: 800px; border: 0"></iframe>'
      ''');
      const page = 'document.querySelector("iframe").contentDocument';
      await browser.until(
        '$page.readyState === "complete" && !!$page.querySelector(".site-header")',
      );
      Future<Object?> shown(String selector) => read('''
        [...$page.querySelectorAll('$selector')].filter((e) => {
          const box = e.getBoundingClientRect();
          return box.width > 0 && box.left >= 0 && box.right <= $width;
        }).length
      ''');
      final isSmall = width <= 980;
      expect(await shown('.menu-btn'), isSmall ? 1 : 0, reason: '$width');
      expect(
        await shown('.header-inner .search'),
        isSmall ? 0 : 1,
        reason: '$width',
      );
      expect(
        await shown('.header-inner .nav'),
        isSmall ? 0 : 1,
        reason: '$width',
      );
      expect(
        await shown('.header-actions .icon-btn'),
        isSmall ? 3 : 2,
        reason: '$width',
      );

      if (!isSmall) continue;
      await browser.until('''(() => {
        const open = $page.querySelector(".mobile-panel.open");
        if (!open) $page.querySelector(".menu-btn").click();
        return !!open;
      })()''');
      expect(await shown('.mobile-panel .search'), 1, reason: '$width');
      expect(await shown('.mobile-panel .nav-link'), 4, reason: '$width');
    }
  });
}

late String runtime;

String _quoted(Object? text) => "'${'$text'.replaceAll("'", r"\'")}'";
