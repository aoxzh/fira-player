import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/app.dart';
import 'src/features/player/device_memory_profile.dart';
import 'src/features/player/player_engine.dart';
import 'src/features/settings/app_updater.dart' show kFiraAppVersion;
import 'src/features/settings/crash_blackbox.dart';
import 'src/platform/file_drop.dart';
import 'src/platform/fira_deep_link.dart';
import 'src/platform/memory_budget.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  FiraMemoryBudget.configureImageCache();
  unawaited(
    CrashBlackbox.instance
        .beginSession(appVersion: kFiraAppVersion)
        .catchError((_) => CrashExitStatus.normal),
  );
  unawaited(
    FiraDeviceProfileClient.probe()
        .then<void>((profile) {
          if (profile.isAndroid) {
            FiraDeviceProfileClient.applyImageCacheBudget(profile);
          }
        })
        .catchError((Object _) {}),
  );
  FiraFileDropChannel.instance.setInitialLaunchArgs(args);
  FiraDeepLinkListener.instance.setInitialLaunchArgs(args);
  unawaited(FiraPlatformEnv.init());
  runApp(const ProviderScope(child: FiraApp()));
}
