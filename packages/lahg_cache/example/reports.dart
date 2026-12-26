import 'package:lahg_cache/lahg_cache.dart';

Future<void> main() async {
  final cache = Cache(MemoryCacheStore());
  Future<int> total(int year) => cache.getOrLoad(
    'total:$year',
    () async {
      print('adding up $year');
      return year * 3;
    },
    ttl: const Duration(minutes: 10),
    tags: {'orders'},
  );

  print(await total(2026)); // adding up 2026, 6078
  print(await total(2026)); // 6078
  await cache.invalidateTag('orders');
  print(await total(2026)); // adding up 2026, 6078
  await cache.close();
}
