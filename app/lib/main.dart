import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/app.dart';
import 'src/features/player/player_engine.dart';
import 'src/platform/file_drop.dart';
import 'src/platform/memory_budget.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  FiraMemoryBudget.configureImageCache();
  FiraFileDropChannel.instance.setInitialLaunchArgs(args);
  unawaited(FiraPlatformEnv.init());
  runApp(const ProviderScope(child: FiraApp()));
}
