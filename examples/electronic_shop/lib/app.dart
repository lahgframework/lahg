import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

import 'cart.dart';
import 'catalog.dart';

/// Builds the application: data for the pages, and the server functions the
/// browser calls.
///
/// Every `.lah` file in `views/` is a route; the basket lives in the browser
/// session and is reached through the `cart.*` functions below.
///
/// Tests give a [clientRuntime] of their own.
LahgServer createApp({int port = 8080, String? clientRuntime}) {
  final lahg = LahgServer(
    root: '.',
    port: port,
    views: 'views',
    publicDir: 'public',
    // `lahg dev` and `lahg build` write this file and inject their own path;
    // with it in place a plain `dart run bin/server.dart` is interactive too.
    clientRuntime:
        clientRuntime ?? (File('lahg.js').existsSync() ? 'lahg.js' : null),
    exposeErrors: Platform.environment['LAHG_ENV'] != 'production',
    data: shopData,
    routes: (app) {
      // The basket has to survive navigation, so the shop keeps one session
      // per visitor. Nothing is written until somebody changes the basket.
      app.useSessions(
        SessionManager(store: MemorySessionStore(), secure: false),
      );
      _serverFunctions(app);
    },
  );

  return lahg;
}

/// What every page gets: the catalogue, filtered by the address of the shop.
Map<String, Object?> shopData(
  String page,
  Map<String, String> params,
  Map<String, String> query,
) {
  final term = query['q'] ?? '';
  final category = query['category'] ?? 'all';
  final sort = query['sort'] ?? 'featured';
  final visible = select(q: term, category: category, sort: sort);

  final id = params['id'];
  final product = id == null ? null : productById(id);
  if (id != null && product == null) {
    // A product that does not exist is a 404, with the page of `404.lah`.
    throw NotFoundException('No product with the address "$id".');
  }
  final List<Map<String, Object?>> relatedProducts = product == null
      ? const <Map<String, Object?>>[]
      : related(product);
  final categoryName = product == null
      ? null
      : _categoryName(product['category']! as String);

  return <String, Object?>{
    'all': products,
    'visible': visible,
    'featured': select(sort: 'featured', limit: 8),
    'related': relatedProducts,
    'product': product,
    'categoryName': categoryName,
    'categories': <Map<String, Object?>>[
      for (final entry in categories)
        <String, Object?>{
          ...entry,
          'count': categoryCount(entry['id']! as String),
          'href': shopHref(entry['id']! as String, q: term, sort: sort),
        },
    ],
    'allHref': shopHref('all', q: term, sort: sort),
    'sorts': <Map<String, String>>[
      for (final option in sortOptions)
        {
          'id': option['id']!,
          'label': option['label']!,
          'href': shopHref(category, q: term, sort: option['id']!),
        },
    ],
    'services': services,
    'stats': stats,
    'testimonials': testimonials,
    'deal': dealOfTheWeek(),
    'theme': _theme(LahgContext.current),
    'timeline': timeline,
    'values': values,
    'term': term,
    'activeCategory': category,
    'sort': sort,
    'total': products.length,
    'resultCount': visible.length,
    'resultLabel': visible.length == 1
        ? '1 product'
        : '${visible.length} products',
  };
}

/// The cookie that holds the theme a visitor chose.
const String themeCookie = 'voltra-theme';

/// `light` or `dark`. A visitor can write anything into a cookie, so whatever
/// is not `light` is `dark`.
String _theme(LahgContext? context) =>
    context?.cookie(themeCookie) == 'light' ? 'light' : 'dark';

/// The name of a category, for the crumbs of a product page.
String _categoryName(String id) {
  for (final entry in categories) {
    if (entry['id'] == id) return entry['name']! as String;
  }
  return 'Shop';
}

/// The functions of the browser: the basket, the promo code, the checkout, the
/// newsletter, the theme and the time the deal has left.
void _serverFunctions(Lahg app) {
  app.serverFunction(
    'theme.set',
    access: Access.public,
    input: Field.object({
      'theme': Field.string(oneOf: const {'light', 'dark'}),
    }),
    handler: (context, input) {
      final theme = input['theme']! as String;
      context.setCookie(
        themeCookie,
        theme,
        maxAge: const Duration(days: 365),
        // As the session above: the shop also runs without HTTPS.
        secure: false,
      );
      return theme;
    },
  );

  app.serverFunction(
    'deal.left',
    access: Access.public,
    input: Field.object(const {}),
    handler: (context, input) => dealOfTheWeek()['secondsLeft'],
  );

  app.serverFunction(
    'cart.list',
    access: Access.public,
    input: Field.object(const {}),
    handler: (context, input) => cartView(context),
  );

  app.serverFunction(
    'cart.add',
    access: Access.public,
    input: Field.object({
      'id': Field.string(min: 1, max: 64),
      'qty': Field.integer(min: 1, max: 99).withDefault(1),
    }),
    handler: (context, input) async {
      await addLine(context, input['id']! as String, input['qty']! as int);
      return cartView(context);
    },
  );

  app.serverFunction(
    'cart.set',
    access: Access.public,
    input: Field.object({
      'id': Field.string(min: 1, max: 64),
      'qty': Field.integer(min: 0, max: 99),
    }),
    handler: (context, input) async {
      await setLine(context, input['id']! as String, input['qty']! as int);
      return cartView(context);
    },
  );

  app.serverFunction(
    'cart.remove',
    access: Access.public,
    input: Field.object({'id': Field.string(min: 1, max: 64)}),
    handler: (context, input) async {
      await removeLine(context, input['id']! as String);
      return cartView(context);
    },
  );

  app.serverFunction(
    'cart.clear',
    access: Access.public,
    input: Field.object(const {}),
    handler: (context, input) async {
      await clearCart(context);
      return cartView(context);
    },
  );

  app.serverFunction(
    'cart.promo',
    access: Access.public,
    input: Field.object({'code': Field.string(max: 24, trim: true)}),
    handler: (context, input) => applyPromo(context, input['code']! as String),
  );

  app.serverFunction(
    'checkout.place',
    access: Access.public,
    input: Field.object({
      'name': Field.string(min: 2, max: 80, trim: true),
      'email': Field.email(),
      'address': Field.string(min: 4, max: 120, trim: true),
      'city': Field.string(min: 2, max: 60, trim: true),
      'postal': Field.string(min: 3, max: 16, trim: true),
    }),
    handler: (context, input) => placeOrder(context, input),
  );

  app.serverFunction(
    'shop.subscribe',
    access: Access.public,
    input: Field.object({'email': Field.email()}),
    handler: (context, input) async {
      final email = input['email']! as String;
      await context.session.set('newsletter', email);
      return <String, Object?>{
        'ok': true,
        'email': email,
        'message': 'Welcome in — your first drop arrives on Thursday.',
      };
    },
  );
}
