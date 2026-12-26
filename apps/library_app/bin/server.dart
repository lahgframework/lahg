import 'dart:io';

import 'package:lahg_library_app/app.dart';

Future<void> main() async {
  await createApp(environment: Platform.environment).start();
}
