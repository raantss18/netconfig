import 'package:netconfig/app/app.dart';
import 'package:netconfig/bootstrap.dart';
import 'package:netconfig/core/store.dart';

Future<void> main() async {
  await bootstrap(() async => App(store: await Store.open()));
}
