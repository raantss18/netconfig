import 'package:netconfig/app/app.dart';
import 'package:netconfig/bootstrap.dart';
import 'package:netconfig/core/store.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  await bootstrap(
    () async =>
        App(store: await Store.open(), cacheDir: await getTemporaryDirectory()),
  );
}
