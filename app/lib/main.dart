import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'src/app.dart';
import 'src/features/player/bluray_runtime.dart';
import 'src/features/player/player_engine.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Inject JAVA_HOME / LIBBLURAY_CP / BD-J cache paths BEFORE libmpv loads so
  // libbluray immediately inherits a ready HDMV & BD-J environment.
  final libmpvOverride = BlurayRuntimeManager.instance.bootstrapBeforeMediaKit();
  MediaKit.ensureInitialized(libmpv: libmpvOverride);
  unawaited(FiraPlatformEnv.init());
  runApp(const ProviderScope(child: FiraApp()));
}
