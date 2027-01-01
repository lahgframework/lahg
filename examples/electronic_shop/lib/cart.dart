/// The basket: what a visitor carries from page to page.
///
/// It lives in the browser session (`lahg.useSessions`), so it survives
/// navigation and is different for every visitor. Only writing creates a
/// session — a look at the shop costs no cookie.
library;

import 'dart:math';

import 'package:lahg_server/lahg_server.dart';

import 'catalog.dart';

/// The session key of the basket.
const String cartKey = 'cart';

/// The session key of the promo code.
const String promoKey = 'promo';

/// Free shipping from this subtotal.
const num freeShippingFrom = 99;

/// Shipping below [freeShippingFrom].
const num shippingCost = 9.99;

/// The promo codes the shop accepts, and what they give.
const Map<String, num> promos = {'NEON10': 10, 'FIRST5': 5};

/// The lines of the basket as `{id, qty}`, without what the shop cannot sell.
List<Map<String, Object?>> linesOf(LahgContext context) {
  final stored = context.session[cartKey];
  final lines = <Map<String, Object?>>[];
  if (stored is! List<Object?>) return lines;
  for (final entry in stored) {
    if (entry is! Map<Object?, Object?>) continue;
    final id = entry['id'];
    final qty = entry['qty'];
    if (id is! String || productById(id) == null) continue;
    final quantity = qty is num ? qty.toInt() : 1;
    if (quantity < 1 || quantity > 99) continue;
    lines.add({'id': id, 'qty': quantity});
  }
  return lines;
}

/// Writes the lines back; an empty basket is removed rather than stored.
Future<void> saveLines(LahgContext context, List<Map<String, Object?>> lines) {
  if (lines.isEmpty) return context.session.set(cartKey, null);
  final json = <Map<String, Object?>>[
    for (final line in lines) {'id': line['id'], 'qty': line['qty']},
  ];
  return context.session.set(cartKey, json);
}

/// The view of the basket a page renders: items with their product, and the
/// money at the bottom.
Map<String, Object?> cartView(LahgContext context) {
  final items = <Map<String, Object?>>[];
  var count = 0;
  var subtotal = 0.0;
  var saved = 0.0;

  for (final line in linesOf(context)) {
    final product = productById(line['id']! as String)!;
    final qty = line['qty']! as int;
    final price = product['price']! as num;
    final oldPrice = product['oldPrice'];
    count += qty;
    subtotal += price * qty;
    if (oldPrice is num) saved += (oldPrice - price) * qty;
    items.add(<String, Object?>{
      'id': product['id'],
      'name': product['name'],
      'brand': product['brand'],
      'image': product['image'],
      'tagline': product['tagline'],
      'price': price,
      'priceLabel': money(price),
      'oldPriceLabel': product['oldPriceLabel'],
      'stock': product['stock'],
      'qty': qty,
      'lineTotal': money(price * qty),
      'lineValue': price * qty,
      'max': product['stock'],
    });
  }

  final promo = context.session[promoKey];
  final percent = promo is String ? promos[promo] ?? 0 : 0;
  final discount = subtotal * percent / 100;
  final afterDiscount = subtotal - discount;
  final shipping = count == 0 || afterDiscount >= freeShippingFrom
      ? 0.0
      : shippingCost;
  final total = afterDiscount + shipping;
  final missing = afterDiscount >= freeShippingFrom || count == 0
      ? 0.0
      : freeShippingFrom - afterDiscount;

  return <String, Object?>{
    'items': items,
    'count': count,
    'isEmpty': count == 0,
    'subtotal': money(subtotal),
    'subtotalValue': subtotal,
    'discount': money(discount),
    'discountValue': discount,
    'percent': percent,
    'shipping': money(shipping),
    'shippingValue': shipping,
    'total': money(total),
    'saved': money(saved),
    'freeShippingLeft': money(missing),
    'freeShippingProgress': (afterDiscount / freeShippingFrom * 100)
        .clamp(0, 100)
        .round(),
    'promo': promo is String && promo.isNotEmpty ? promo : null,
    'hasPromo': promo is String && promo.isNotEmpty,
  };
}

/// Adds [qty] of [id], or raises the quantity it already has.
Future<void> addLine(LahgContext context, String id, int qty) async {
  if (productById(id) == null) return;
  final lines = linesOf(context);
  var found = false;
  for (final line in lines) {
    if (line['id'] == id) {
      final next = (line['qty']! as int) + qty;
      line['qty'] = next > 99 ? 99 : next;
      found = true;
      break;
    }
  }
  if (!found) lines.add({'id': id, 'qty': qty > 99 ? 99 : qty});
  await saveLines(context, lines);
}

/// Sets the quantity of [id]; zero takes the line out.
Future<void> setLine(LahgContext context, String id, int qty) async {
  final lines = linesOf(context);
  final next = <Map<String, Object?>>[];
  for (final line in lines) {
    if (line['id'] != id) {
      next.add(line);
    } else if (qty > 0) {
      next.add({'id': id, 'qty': qty > 99 ? 99 : qty});
    }
  }
  await saveLines(context, next);
}

/// Takes one line out.
Future<void> removeLine(LahgContext context, String id) =>
    setLine(context, id, 0);

/// Empties the basket.
Future<void> clearCart(LahgContext context) => saveLines(context, const []);

/// Applies a promo code; an empty or unknown one takes it away.
///
/// Returns `{ok, message, promo}`.
Future<Map<String, Object?>> applyPromo(
  LahgContext context,
  String code,
) async {
  final wanted = code.trim().toUpperCase();
  if (wanted.isEmpty || promos[wanted] == null) {
    await context.session.set(promoKey, null);
    return <String, Object?>{
      'ok': false,
      'promo': null,
      'message': wanted.isEmpty
          ? 'Promo removed.'
          : 'That code is not one of ours.',
    };
  }
  await context.session.set(promoKey, wanted);
  return <String, Object?>{
    'ok': true,
    'promo': wanted,
    'message': '${promos[wanted]}% off, applied to your basket.',
  };
}

final Random _random = Random.secure();

/// Checks the basket out: empties it and answers the order.
Future<Map<String, Object?>> placeOrder(
  LahgContext context,
  Map<String, Object?> details,
) async {
  final view = cartView(context);
  final count = view['count']! as int;
  if (count == 0) {
    throw ApiException(
      status: 409,
      code: 'empty_basket',
      message: 'Your basket is empty.',
    );
  }
  final order = 'VLT-${100000 + _random.nextInt(900000)}';
  final total = view['total']!;
  await clearCart(context);
  return <String, Object?>{
    'order': order,
    'total': total,
    'count': count,
    'name': details['name'],
    'email': details['email'],
    'eta': 'arrives in 2 days',
  };
}
