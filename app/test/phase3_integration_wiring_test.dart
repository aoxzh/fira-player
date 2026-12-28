import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_nsfw_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/features/command_palette/command_palette.dart';
import 'package:fira_player/src/features/library/library_batch_bar.dart';
import 'package:fira_player/src/features/library/library_batch_controller.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_unified_drawer.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/shell/glass_sidebar.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Phase3FakeCore extends FiraCoreService with FiraNsfwBridgeHooks {
  final Map<String, String> settings = {};
  final List<FiraMediaItem> mediaItems = const [
    FiraMediaItem(
      id: 101,
      uid: 'movie:101',
      kind: 'movie',
      title: 'Interstellar',
      year: 2014,
      durationMs: 10140000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    ),
    FiraMediaItem(
      id: 102,
      uid: 'movie:102',
      kind: 'movie',
      title: 'Arrival',
      year: 2016,
      durationMs: 6960000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    ),
  ];

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async => mediaItems;

  @override
  Future<FiraNsfwPluginConfig> onGetNsfwPluginConfig() async =>
      const FiraNsfwPluginConfig();

  @override
  Future<FiraNsfwPluginConfig> onSetNsfwPluginEnabled(
    bool enabled, {
    String? disclaimerAcceptedVersion,
  }) async => FiraNsfwPluginConfig(enabled: enabled);
}

Widget _wrapApp(Widget child, {required ProviderContainer container}) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: firaDarkTheme(),
        builder: (context, inner) => UiProfileScope(
          profile: UiProfile.desktop,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      ),
    );

void main() {
  testWidgets(
    'Stage 1: Podcasts & Discover nav destinations gate on official plugins and redirect on disable',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fake = _Phase3FakeCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrapApp(const FiraAppShell(), container: container));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('nav_dest_podcasts')), findsNothing);
      expect(find.byKey(const Key('nav_dest_discover')), findsNothing);

      // Enable Podcasts -> tab appears, navigates, and falls back to Home when disabled
      await container
          .read(officialPodcastsPluginProvider.notifier)
          .setEnabled(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nav_dest_podcasts')), findsOneWidget);

      await tester.tap(find.byKey(const Key('nav_dest_podcasts')));
      await tester.pumpAndSettle();
      var stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stack.index, FiraNavDestination.podcastsIndex);

      await container
          .read(officialPodcastsPluginProvider.notifier)
          .setEnabled(false);
      await tester.pumpAndSettle();
      stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stack.index, FiraNavDestination.homeIndex);

      // Enable Discover -> tab appears, navigates, and falls back to Home when disabled
      await container
          .read(officialDiscoverPluginProvider.notifier)
          .setEnabled(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nav_dest_discover')), findsOneWidget);

      await tester.tap(find.byKey(const Key('nav_dest_discover')));
      await tester.pumpAndSettle();
      stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stack.index, FiraNavDestination.discoverIndex);

      await container
          .read(officialDiscoverPluginProvider.notifier)
          .setEnabled(false);
      await tester.pumpAndSettle();
      stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stack.index, FiraNavDestination.homeIndex);
    },
  );

  testWidgets(
    'Stage 1: VideoDrawerTab exposes Shader Studio CTA when wired and invokes callback',
    (tester) async {
      var openedStudio = false;
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(_Phase3FakeCore())],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: PlayerUnifiedDrawer(
              initialTab: PlayerDrawerTab.video,
              settings: const PlayerEngineSettings(),
              speed: 1.0,
              shaderPreset: FiraShaderPreset.off,
              shaderOnlySub4k: true,
              onSettingsChanged: (_) {},
              onSelectSpeed: (_) {},
              onSetPointA: () {},
              onSetPointB: () {},
              onClearAb: () {},
              onSeriesSkipChanged: (_) {},
              onVideoZoomChanged: (_) {},
              onVideoFitChanged: (_) {},
              onShaderPresetChanged: (_) {},
              onShaderOnlySub4kChanged: (_) {},
              onSelectAudioTrack: (_) {},
              onAudioDelayChanged: (_) {},
              onAudioEnhanceChanged: (_) {},
              onSelectSubtitleTrack: (_) {},
              onSubDelayChanged: (_) {},
              onSubtitleStyleChanged: (_) {},
              onOpenShaderStudio: () => openedStudio = true,
              customShaderCount: 2,
            ),
          ),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      final btn = find.byKey(const Key('drawer_open_shader_studio_btn'));
      expect(btn, findsOneWidget);
      expect(find.text('Shader Studio (2)'), findsOneWidget);
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pumpAndSettle();
      expect(openedStudio, isTrue);
    },
  );

  testWidgets(
    'Stage 2: LibraryPage overflow menu wires F1 Batch Select, F2 Bookmarks Hub, and F4 Local Playlist',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fake = _Phase3FakeCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(body: LibraryPage(onOpenSources: () {})),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LibraryBatchActionBar), findsNothing);
      await tester.tap(find.byKey(const Key('library_tools_overflow_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('library_tool_batch_select')), findsOneWidget);
      expect(find.byKey(const Key('library_tool_bookmarks_hub')), findsOneWidget);
      expect(find.byKey(const Key('library_tool_open_playlist')), findsOneWidget);

      await tester.tap(find.byKey(const Key('library_tool_batch_select')));
      await tester.pumpAndSettle();

      expect(container.read(libraryBatchControllerProvider).active, isTrue);
      expect(find.byType(LibraryBatchActionBar), findsOneWidget);

      // Tap first poster card to select item 101
      await tester.tap(find.text('Interstellar').first);
      await tester.pumpAndSettle();
      expect(
        container.read(libraryBatchControllerProvider).selectedIds,
        contains(101),
      );
    },
  );

  testWidgets(
    'Stage 2: CommandPaletteDialog lists Podcasts, Discover, Video Bookmarks, and Open Local Playlist',
    (tester) async {
      final fake = _Phase3FakeCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      await container
          .read(officialPodcastsPluginProvider.notifier)
          .setEnabled(true);
      await container
          .read(officialDiscoverPluginProvider.notifier)
          .setEnabled(true);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: CommandPaletteDialog(
              onNavigateTab: (_) {},
            ),
          ),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Podcasts'), findsOneWidget);
      expect(find.text('Discover'), findsOneWidget);
      expect(find.text('Video Bookmarks'), findsOneWidget);
      expect(find.text('Open Local Playlist'), findsOneWidget);
    },
  );
}
