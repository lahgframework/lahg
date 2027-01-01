/// The catalogue and the marketing content of the shop.
///
/// Everything a `.lah` page shows is prepared here: `.lah` modules cannot
/// import Dart, so they receive these values as props through the data
/// provider in `app.dart`.
library;

/// Formats a price with a thousands separator: `money(1299.5)` → `1,299.50`.
String money(num value) {
  final cents = (value * 100).round();
  final digits = (cents ~/ 100).toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  buffer.write('.');
  buffer.write((cents % 100).toString().padLeft(2, '0'));
  return buffer.toString();
}

/// One product. Prices are numbers so pages can do arithmetic with them;
/// `priceLabel` and `oldPriceLabel` are ready to print.
Map<String, Object?> _product({
  required String id,
  required String name,
  required String brand,
  required String category,
  required num price,
  num? oldPrice,
  required double rating,
  required int reviews,
  String? badge,
  required String image,
  required String tagline,
  required String description,
  required List<String> features,
  required List<Map<String, String>> specs,
  required int stock,
  bool featured = false,
  List<String> colors = const ['Graphite', 'Neon', 'Silver'],
}) => <String, Object?>{
  'id': id,
  'name': name,
  'brand': brand,
  'category': category,
  'price': price,
  'priceLabel': money(price),
  'oldPrice': oldPrice,
  'oldPriceLabel': oldPrice == null ? null : money(oldPrice),
  'rating': rating,
  'ratingLabel': rating.toStringAsFixed(1),
  'reviews': reviews,
  'badge': badge,
  'image': image,
  'tagline': tagline,
  'description': description,
  'features': features,
  'specs': specs,
  'stock': stock,
  'featured': featured,
  'colors': colors,
  'discount': oldPrice == null ? 0 : ((1 - price / oldPrice) * 100).round(),
};

/// Every product of the shop.
final List<Map<String, Object?>> products = <Map<String, Object?>>[
  _product(
    id: 'aurora-pro',
    name: 'Aurora Pro 14',
    brand: 'AURORA',
    category: 'computing',
    price: 1299,
    oldPrice: 1499,
    rating: 4.8,
    reviews: 412,
    badge: 'bestseller',
    image: '/images/laptop.svg',
    featured: true,
    tagline: 'Studio power, feather weight',
    description:
        'The Aurora Pro 14 pairs a 14-inch 3.2K mini-LED panel with an 18-hour '
        'battery and a fanless aluminium chassis. It renders, compiles and '
        'edits without ever breaking a sweat — or making a sound.',
    features: <String>[
      '14" 3.2K mini-LED, 120 Hz, 1600 nits',
      '18-hour battery, 0.9 s cold start',
      'Fanless unibody, 1.14 kg of recycled alloy',
      'Three Thunderbolt 5 ports and HDMI 2.1',
    ],
    specs: <Map<String, String>>[
      {'label': 'Display', 'value': '14.2" 3200×2000 mini-LED'},
      {'label': 'Chip', 'value': 'Aurora M3 Pro, 12 cores'},
      {'label': 'Memory', 'value': '18 GB unified'},
      {'label': 'Storage', 'value': '1 TB NVMe SSD'},
      {'label': 'Weight', 'value': '1.14 kg'},
    ],
    stock: 24,
  ),
  _product(
    id: 'nimbus-anc',
    name: 'Nimbus ANC',
    brand: 'NOVA',
    category: 'audio',
    price: 249,
    oldPrice: 299,
    rating: 4.9,
    reviews: 1284,
    badge: 'bestseller',
    image: '/images/headphones.svg',
    featured: true,
    tagline: 'Silence, tuned to you',
    description:
        'Adaptive noise cancelling reads the room 40,000 times a second and '
        'shapes a quiet bubble around your head. Forty hours of playback, '
        'five minutes of charging for four hours of music.',
    features: <String>[
      'Adaptive ANC with transparency mode',
      '40 hours of playback, 5-minute quick charge',
      'Spatial audio with head tracking',
      'Memory-foam cushions, 268 g',
    ],
    specs: <Map<String, String>>[
      {'label': 'Driver', 'value': '40 mm bio-cellulose'},
      {'label': 'Battery', 'value': '40 h (ANC on)'},
      {'label': 'Codecs', 'value': 'LDAC, aptX Adaptive, AAC'},
      {'label': 'Weight', 'value': '268 g'},
      {'label': 'Charging', 'value': 'USB-C, 5 min = 4 h'},
    ],
    stock: 61,
  ),
  _product(
    id: 'pulse-x',
    name: 'Pulse X 5G',
    brand: 'PULSE',
    category: 'mobile',
    price: 899,
    oldPrice: 999,
    rating: 4.7,
    reviews: 863,
    badge: 'sale',
    image: '/images/phone.svg',
    featured: true,
    tagline: 'A camera that happens to call',
    description:
        'A 1-inch main sensor, a 5× periscope and computational night mode '
        'that keeps the colour of the streetlights. The 6.7-inch display '
        'folds nothing and bends nothing — it simply goes to 2600 nits.',
    features: <String>[
      '1" 50 MP main sensor, f/1.6',
      '5× optical periscope, 48 MP',
      '6.7" LTPO AMOLED, 1–120 Hz',
      'Two-day battery, 80 W wired charging',
    ],
    specs: <Map<String, String>>[
      {'label': 'Display', 'value': '6.7" 2800×1260 AMOLED'},
      {'label': 'Chip', 'value': 'Pulse P9 octa-core'},
      {'label': 'Camera', 'value': '50 + 48 + 12 MP'},
      {'label': 'Battery', 'value': '5200 mAh'},
      {'label': 'Weight', 'value': '199 g'},
    ],
    stock: 38,
  ),
  _product(
    id: 'orbit-ultra',
    name: 'Orbit Ultra Watch',
    brand: 'ORBIT',
    category: 'wearables',
    price: 399,
    rating: 4.6,
    reviews: 517,
    badge: 'new',
    image: '/images/watch.svg',
    featured: true,
    tagline: 'Your body, in high resolution',
    description:
        'Dual-band GPS, a blood-oxygen sensor and a sapphire crystal that '
        'shrugs off granite. Sixteen days of battery, and a dive mode that '
        'goes to 100 metres.',
    features: <String>[
      'Dual-band GPS with route back-tracking',
      '16-day battery, 60-minute full charge',
      'Sapphire crystal, titanium case',
      'Water resistant to 100 m',
    ],
    specs: <Map<String, String>>[
      {'label': 'Display', 'value': '1.9" AMOLED, 3000 nits'},
      {'label': 'Case', 'value': '49 mm titanium'},
      {'label': 'Battery', 'value': '16 days typical'},
      {'label': 'Sensors', 'value': 'HR, SpO₂, ECG, temp'},
      {'label': 'Weight', 'value': '61 g'},
    ],
    stock: 47,
  ),
  _product(
    id: 'vortex-87',
    name: 'Vortex 87 Keyboard',
    brand: 'VORTEX',
    category: 'gaming',
    price: 149,
    oldPrice: 179,
    rating: 4.8,
    reviews: 736,
    image: '/images/keyboard.svg',
    featured: true,
    tagline: 'Linear, loud and lit',
    description:
        'A gasket-mounted aluminium deck with 8,000 Hz polling, hot-swap '
        'switches and per-key lighting that ripples when you type. Sound '
        'dampening in three layers, so the office forgives you.',
    features: <String>[
      '8,000 Hz polling, 0.2 ms latency',
      'Hot-swap linear switches, 45 g',
      'Tri-mode: 2.4 GHz, Bluetooth, USB-C',
      'Three-layer sound dampening',
    ],
    specs: <Map<String, String>>[
      {'label': 'Layout', 'value': '87 keys, ANSI'},
      {'label': 'Switches', 'value': 'Linear 45 g, hot-swap'},
      {'label': 'Battery', 'value': '90 h (lights off)'},
      {'label': 'Frame', 'value': 'CNC aluminium'},
      {'label': 'Weight', 'value': '1.02 kg'},
    ],
    stock: 88,
  ),
  _product(
    id: 'lumen-x1',
    name: 'Lumen X1 Camera',
    brand: 'LUMEN',
    category: 'photography',
    price: 1199,
    rating: 4.9,
    reviews: 298,
    badge: 'new',
    image: '/images/camera.svg',
    featured: true,
    tagline: 'See in the dark',
    description:
        'A 45 MP back-illuminated sensor with 8 stops of in-body stabilisation '
        'and blackout-free shooting at 30 frames per second. The Lumen X1 '
        'keeps the colour of a scene long after the light has left it.',
    features: <String>[
      '45 MP full-frame, 8 stops IBIS',
      '30 fps blackout-free burst',
      '6K 60p internal, 10-bit 4:2:2',
      'Weather-sealed magnesium body',
    ],
    specs: <Map<String, String>>[
      {'label': 'Sensor', 'value': '45 MP full-frame'},
      {'label': 'ISO', 'value': '64–51,200 (native)'},
      {'label': 'Video', 'value': '6K 60p, 4K 120p'},
      {'label': 'Mount', 'value': 'Lumen L-mount'},
      {'label': 'Weight', 'value': '680 g'},
    ],
    stock: 12,
  ),
  _product(
    id: 'boom-orb',
    name: 'Boom Orb Speaker',
    brand: 'BOOM',
    category: 'audio',
    price: 129,
    oldPrice: 159,
    rating: 4.5,
    reviews: 642,
    badge: 'sale',
    image: '/images/speaker.svg',
    featured: true,
    tagline: 'A room full of bass',
    description:
        'A passive radiator doubles the low end of a cylinder you can hold in '
        'one hand. Pair two for true stereo, take it to the pool — it floats.',
    features: <String>[
      'IP67: waterproof, dustproof, floats',
      '24-hour playtime, USB-C power bank',
      'Pair two for true stereo',
      'Light ring that moves with the beat',
    ],
    specs: <Map<String, String>>[
      {'label': 'Output', 'value': '2 × 15 W'},
      {'label': 'Battery', 'value': '24 hours'},
      {'label': 'Rating', 'value': 'IP67'},
      {'label': 'Connect', 'value': 'Bluetooth 5.4, 30 m'},
      {'label': 'Weight', 'value': '640 g'},
    ],
    stock: 130,
  ),
  _product(
    id: 'flux-pad',
    name: 'Flux Pad Controller',
    brand: 'FLUX',
    category: 'gaming',
    price: 69,
    rating: 4.4,
    reviews: 913,
    image: '/images/controller.svg',
    featured: false,
    tagline: 'Zero drift, all grip',
    description:
        'Hall-effect sticks that never develop drift, trigger stops for '
        'instant fire and a grip texture borrowed from racing wheels. Pairs '
        'with everything in the room.',
    features: <String>[
      'Hall-effect sticks, no drift',
      'Adjustable trigger stops',
      '30-hour battery, USB-C',
      'PC, console, tablet and phone',
    ],
    specs: <Map<String, String>>[
      {'label': 'Sticks', 'value': 'Hall-effect, 1000 Hz'},
      {'label': 'Battery', 'value': '30 hours'},
      {'label': 'Rumble', 'value': 'Dual asymmetric'},
      {'label': 'Connect', 'value': '2.4 GHz, BT 5.3, USB-C'},
      {'label': 'Weight', 'value': '268 g'},
    ],
    stock: 74,
  ),
  _product(
    id: 'echo-buds',
    name: 'Echo Buds Pro',
    brand: 'ECHO',
    category: 'audio',
    price: 179,
    oldPrice: 199,
    rating: 4.6,
    reviews: 1102,
    image: '/images/earbuds.svg',
    featured: false,
    tagline: 'Small silence, big sound',
    description:
        'Six microphones, a vent that kills pressure and drivers tuned by the '
        'same people who master records. Thirty hours with the case, and a '
        'fit test that finds the right tip for you.',
    features: <String>[
      'Hybrid ANC with vent pressure relief',
      '30 hours with the case',
      'Multipoint: two devices at once',
      'Wireless charging and fit test',
    ],
    specs: <Map<String, String>>[
      {'label': 'Driver', 'value': '11 mm dynamic'},
      {'label': 'Battery', 'value': '8 h + 22 h case'},
      {'label': 'Rating', 'value': 'IPX4'},
      {'label': 'Connect', 'value': 'Bluetooth 5.4'},
      {'label': 'Weight', 'value': '5.4 g per bud'},
    ],
    stock: 96,
  ),
  _product(
    id: 'vision-curve',
    name: 'Vision Curve 34',
    brand: 'VISION',
    category: 'computing',
    price: 549,
    oldPrice: 649,
    rating: 4.7,
    reviews: 385,
    badge: 'sale',
    image: '/images/monitor.svg',
    featured: false,
    tagline: 'More world per glance',
    description:
        'A 34-inch ultrawide at 175 Hz with a curve that keeps the edges in '
        'focus. One cable carries picture, power and a 90 W charge to your '
        'laptop.',
    features: <String>[
      '34" 3440×1440, 175 Hz, 1 ms',
      '99% sRGB, factory calibrated',
      '90 W USB-C single-cable dock',
      'Height, tilt and swivel stand',
    ],
    specs: <Map<String, String>>[
      {'label': 'Panel', 'value': '34" VA, 1000R curve'},
      {'label': 'Resolution', 'value': '3440 × 1440'},
      {'label': 'Refresh', 'value': '175 Hz, Adaptive-Sync'},
      {'label': 'Ports', 'value': 'USB-C 90 W, HDMI 2.1, DP'},
      {'label': 'Weight', 'value': '6.4 kg'},
    ],
    stock: 19,
  ),
];

/// The categories, with the image and the icon they are shown with.
final List<Map<String, Object?>> categories = <Map<String, Object?>>[
  {
    'id': 'audio',
    'name': 'Audio',
    'blurb': 'Headphones, earbuds and speakers that disappear into the music.',
    'image': '/images/headphones.svg',
    'icon': 'wave',
  },
  {
    'id': 'computing',
    'name': 'Computing',
    'blurb': 'Laptops and displays built for work that never stops.',
    'image': '/images/laptop.svg',
    'icon': 'chip',
  },
  {
    'id': 'mobile',
    'name': 'Mobile',
    'blurb': 'Phones with cameras worth carrying a tripod for.',
    'image': '/images/phone.svg',
    'icon': 'signal',
  },
  {
    'id': 'wearables',
    'name': 'Wearables',
    'blurb': 'Watches and sensors that keep the score of your day.',
    'image': '/images/watch.svg',
    'icon': 'pulse',
  },
  {
    'id': 'gaming',
    'name': 'Gaming',
    'blurb': 'Controllers and keyboards with latency you cannot feel.',
    'image': '/images/controller.svg',
    'icon': 'dpad',
  },
  {
    'id': 'photography',
    'name': 'Photography',
    'blurb': 'Cameras that hold on to the light a little longer.',
    'image': '/images/camera.svg',
    'icon': 'aperture',
  },
];

/// Filtered and sorted products for the address of the shop page.
///
/// * `q` — case-insensitive match over name, brand and tagline,
/// * `category` — one of the category ids, or `all`,
/// * `sort` — `featured`, `price-asc`, `price-desc`, `rating` or `newest`,
/// * `limit` — at most this many products, `0` for all.
List<Map<String, Object?>> select({
  String q = '',
  String category = 'all',
  String sort = 'featured',
  int limit = 0,
}) {
  final needle = q.trim().toLowerCase();
  final chosen = <Map<String, Object?>>[
    for (final product in products)
      if ((category == 'all' || product['category'] == category) &&
          (needle.isEmpty ||
              _contains(product['name']! as String, needle) ||
              _contains(product['brand']! as String, needle) ||
              _contains(product['tagline']! as String, needle) ||
              _contains(product['category']! as String, needle)))
        product,
  ];

  // No `sort` in Dart's list API is used on purpose: this stays a stable,
  // hand-written order so the result never depends on the platform.
  final ordered = <Map<String, Object?>>[...chosen];
  if (sort == 'price-asc') {
    _insertionSort(
      ordered,
      (a, b) => (a['price']! as num).compareTo(b['price']! as num),
    );
  } else if (sort == 'price-desc') {
    _insertionSort(
      ordered,
      (a, b) => (b['price']! as num).compareTo(a['price']! as num),
    );
  } else if (sort == 'rating') {
    _insertionSort(
      ordered,
      (a, b) => (b['rating']! as num).compareTo(a['rating']! as num),
    );
  } else if (sort == 'newest') {
    _insertionSort(
      ordered,
      (a, b) => (b['reviews']! as num).compareTo(a['reviews']! as num),
    );
  } else {
    _insertionSort(ordered, (a, b) {
      final byFeatured = _flag(b) - _flag(a);
      if (byFeatured != 0) return byFeatured;
      return (b['reviews']! as num).compareTo(a['reviews']! as num);
    });
  }

  if (limit > 0 && ordered.length > limit) {
    return ordered.sublist(0, limit);
  }
  return ordered;
}

int _flag(Map<String, Object?> product) => product['featured'] == true ? 1 : 0;

bool _contains(String haystack, String needle) =>
    haystack.toLowerCase().contains(needle);

void _insertionSort(
  List<Map<String, Object?>> list,
  int Function(Map<String, Object?> a, Map<String, Object?> b) compare,
) {
  for (var i = 1; i < list.length; i++) {
    final item = list[i];
    var j = i - 1;
    while (j >= 0 && compare(list[j], item) > 0) {
      list[j + 1] = list[j];
      j--;
    }
    list[j + 1] = item;
  }
}

/// The product with this id, or `null`.
Map<String, Object?>? productById(String id) {
  for (final product in products) {
    if (product['id'] == id) return product;
  }
  return null;
}

/// How many products a category has.
int categoryCount(String id) {
  var count = 0;
  for (final product in products) {
    if (product['category'] == id) count++;
  }
  return count;
}

/// The sort orders of the shop page, in the order they are offered.
final List<Map<String, String>> sortOptions = <Map<String, String>>[
  {'id': 'featured', 'label': 'Featured'},
  {'id': 'price-asc', 'label': 'Price: low to high'},
  {'id': 'price-desc', 'label': 'Price: high to low'},
  {'id': 'rating', 'label': 'Best rated'},
  {'id': 'newest', 'label': 'Most reviewed'},
];

/// The address of the shop with these filters, everything else kept.
String shopHref(String category, {String q = '', String sort = 'featured'}) {
  final parts = <String>[];
  if (q.trim().isNotEmpty) parts.add('q=${Uri.encodeQueryComponent(q.trim())}');
  parts.add('category=${Uri.encodeQueryComponent(category)}');
  if (sort != 'featured') parts.add('sort=${Uri.encodeQueryComponent(sort)}');
  return '/shop?${parts.join('&')}';
}

/// Products of the same category, for the bottom of a product page.
List<Map<String, Object?>> related(
  Map<String, Object?> product, {
  int limit = 4,
}) {
  final same = <Map<String, Object?>>[];
  for (final other in products) {
    if (other['id'] != product['id'] &&
        other['category'] == product['category']) {
      same.add(other);
    }
  }
  for (final other in products) {
    if (same.length >= limit) break;
    if (other['id'] != product['id'] &&
        other['category'] != product['category'] &&
        other['featured'] == true) {
      same.add(other);
    }
  }
  return same;
}

/// What the shop promises on every order.
final List<Map<String, Object?>> services = <Map<String, Object?>>[
  {
    'icon': 'truck',
    'title': 'Free two-day delivery',
    'text': 'On every order over \$99, tracked from our door to yours.',
  },
  {
    'icon': 'shield',
    'title': '30-day returns',
    'text': 'Change your mind? Send it back, no questions, no restocking fee.',
  },
  {
    'icon': 'warranty',
    'title': '3-year warranty',
    'text': 'Every device is covered, extended to five years at checkout.',
  },
  {
    'icon': 'headset',
    'title': 'Humans on support',
    'text': 'Engineers, not scripts, answering in under two minutes.',
  },
];

/// The numbers on the parallax band.
final List<Map<String, Object?>> stats = <Map<String, Object?>>[
  {
    'value': 128000,
    'valueLabel': '128,000',
    'label': 'Devices delivered',
    'suffix': '+',
  },
  {'value': 98, 'valueLabel': '98', 'label': 'Would buy again', 'suffix': '%'},
  {'value': 42, 'valueLabel': '42', 'label': 'Countries served', 'suffix': ''},
  {
    'value': 2,
    'valueLabel': '2',
    'label': 'Minute avg. reply',
    'suffix': ' min',
  },
];

/// What customers say.
final List<Map<String, Object?>> testimonials = <Map<String, Object?>>[
  {
    'quote':
        'The headphones arrived a day early and the packaging was gone in '
        'ten seconds. Two years later they still sound like the first play.',
    'name': 'Mira Okonkwo',
    'role': 'Sound designer, Lagos',
    'initials': 'MO',
    'rating': 5,
  },
  {
    'quote':
        'I bought a laptop for one project and kept it for four. Support '
        'answered at 1 a.m. with an actual engineer on the line.',
    'name': 'Tomas Réka',
    'role': 'Architect, Budapest',
    'initials': 'TR',
    'rating': 5,
  },
  {
    'quote':
        'The comparison pages are honest about what a device cannot do. That '
        'is rarer than it should be, and it is why I keep coming back.',
    'name': 'Aiko Tanabe',
    'role': 'Photographer, Osaka',
    'initials': 'AT',
    'rating': 5,
  },
];

/// The countdown of the deal, computed on the server.
Map<String, Object?> dealOfTheWeek() {
  final now = DateTime.now();
  final end = DateTime(
    now.year,
    now.month,
    now.day,
  ).add(const Duration(days: 1, hours: 14));
  final remaining = end.difference(now);
  return <String, Object?>{
    'product': productById('nimbus-anc'),
    'endsAt': end.toUtc().toIso8601String(),
    'remainingHours': remaining.inHours,
    'secondsLeft': remaining.inSeconds,
    'taken': 44,
    'stock': 61,
    'takenPercent': (44 * 100 / 61).round(),
  };
}

/// Milestones of the story page.
final List<Map<String, Object?>> timeline = <Map<String, Object?>>[
  {
    'year': '2016',
    'title': 'A bench in a garage',
    'text':
        'Two engineers repairing the laptops of their neighbours, and '
        'refusing to sell anything they had not used themselves.',
  },
  {
    'year': '2019',
    'title': 'The first store',
    'text':
        'A dark room in the old harbour district, a wall of headphones '
        'and a sign that only lit up when somebody walked in.',
  },
  {
    'year': '2022',
    'title': 'Repair, not replace',
    'text':
        'Every product we sell got a spare-parts page and a repair guide. '
        'Returns dropped by a third the same year.',
  },
  {
    'year': '2026',
    'title': 'Forty-two countries',
    'text':
        'Still one warehouse, still engineers on support, still the '
        'belief that a device should outlive its warranty.',
  },
];

/// Values shown on the story page.
final List<Map<String, Object?>> values = <Map<String, Object?>>[
  {
    'icon': 'spark',
    'title': 'Chosen, not stocked',
    'text': 'A product earns its page by being better than the one before it.',
  },
  {
    'icon': 'tools',
    'title': 'Repairable by design',
    'text': 'Screwdrivers instead of glue, spare parts instead of silence.',
  },
  {
    'icon': 'leaf',
    'title': 'Less packaging',
    'text': 'Moulded pulp, no plastics, one printed sheet per order.',
  },
];
