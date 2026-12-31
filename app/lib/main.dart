import 'package:material_ui/material_ui.dart';

import 'src/core/vault_controller.dart';
import 'src/ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = VaultController();
  await controller.initialize();
  runApp(LunaBoxApp(controller: controller));
}
