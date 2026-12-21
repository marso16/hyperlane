import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'services/device_traits.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await DeviceTraits.load();
  runApp(HyperlaneApp(initialPaths: args));
}
