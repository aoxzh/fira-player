import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/app.dart';
import 'src/features/player/player_engine.dart';
import 'src/platform/memory_budget.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FiraMemoryBudget.configureImageCache();
  unawaited(FiraPlatformEnv.init());
  runApp(const ProviderScope(child: FiraApp()));
}
