// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Keeps native desktop window captions (Windows DWM dark mode / Linux GTK)
// aligned with app brightness & locale, and syncs playback state to the
// Windows Taskbar thumbnail toolbar (`ITaskbarList3`) via
// `dev.fira.player/window`.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../shared/locale_text.dart';
import 'media_session_bridge.dart';

/// Shared MethodChannel name for native desktop window caption and taskbar APIs.
const String kWindowCaptionChannelName = 'dev.fira.player/window';

/// Builds localized taskbar thumbnail tooltips and Jump List labels across
/// English, Simplified Chinese, Traditional Chinese, and Japanese.
Map<String, String> buildWindowsTaskbarLabels(Locale? locale) =>
    <String, String>{
      'previous': FiraLocaleText.resolve(
        locale,
        en: 'Previous',
        zhHans: '上一集',
        zhHant: '上一集',
        ja: '前へ',
      ),
      'play': FiraLocaleText.resolve(
        locale,
        en: 'Play',
        zhHans: '播放',
        zhHant: '播放',
        ja: '再生',
      ),
      'pause': FiraLocaleText.resolve(
        locale,
        en: 'Pause',
        zhHans: '暂停',
        zhHant: '暫停',
        ja: '一時停止',
      ),
      'next': FiraLocaleText.resolve(
        locale,
        en: 'Next',
        zhHans: '下一集',
        zhHant: '下一集',
        ja: '次へ',
      ),
      'jumpPlayPause': FiraLocaleText.resolve(
        locale,
        en: 'Play / Pause',
        zhHans: '播放 / 暂停',
        zhHant: '播放 / 暫停',
        ja: '再生 / 一時停止',
      ),
      'jumpNext': FiraLocaleText.resolve(
        locale,
        en: 'Next',
        zhHans: '下一集',
        zhHant: '下一集',
        ja: '次へ',
      ),
      'jumpPrevious': FiraLocaleText.resolve(
        locale,
        en: 'Previous',
        zhHans: '上一集',
        zhHant: '上一集',
        ja: '前へ',
      ),
    };

/// Synchronizes native window brightness, title, and Windows taskbar labels.
class WindowCaptionSync extends StatefulWidget {
  const WindowCaptionSync({
    super.key,
    required this.child,
    this.channelOverride,
    this.platformOverride,
    this.isWebOverride,
  });

  final Widget child;

  static const MethodChannel defaultChannel = MethodChannel(
    kWindowCaptionChannelName,
  );

  @visibleForTesting
  final MethodChannel? channelOverride;

  @visibleForTesting
  final TargetPlatform? platformOverride;

  @visibleForTesting
  final bool? isWebOverride;

  @override
  State<WindowCaptionSync> createState() => _WindowCaptionSyncState();
}

class _WindowCaptionSyncState extends State<WindowCaptionSync> {
  Brightness? _sentBrightness;
  String? _sentTitle;
  String? _sentLabelsSignature;

  MethodChannel get _channel =>
      widget.channelOverride ?? WindowCaptionSync.defaultChannel;
  TargetPlatform get _platform =>
      widget.platformOverride ?? defaultTargetPlatform;
  bool get _isWeb => widget.isWebOverride ?? kIsWeb;
  bool get _isWindows => !_isWeb && _platform == TargetPlatform.windows;
  bool get _isMacOS => !_isWeb && _platform == TargetPlatform.macOS;
  bool get _isLinux => !_isWeb && _platform == TargetPlatform.linux;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isWindows && !_isMacOS && !_isLinux) return;

    final locale = Localizations.maybeLocaleOf(context);
    final title = FiraLocaleText.resolve(
      locale,
      en: 'Fira Player',
      zhHans: '焰狮影院',
      zhHant: '焰獅影院',
      ja: 'Fira Player',
    );
    if (title != _sentTitle) {
      _sentTitle = title;
      _channel
          .invokeMethod<void>('setWindowTitle', title)
          .catchError((Object _) {});
    }

    if (!_isWindows && !_isLinux) return;

    final brightness = Theme.of(context).brightness;
    if (brightness != _sentBrightness) {
      _sentBrightness = brightness;
      _channel
          .invokeMethod<void>('setDarkCaption', brightness == Brightness.dark)
          .catchError((Object _) {});
    }

    if (!_isWindows) return;

    final labels = buildWindowsTaskbarLabels(locale);
    final signature = labels.values.join('|');
    if (signature != _sentLabelsSignature) {
      _sentLabelsSignature = signature;
      _channel
          .invokeMethod<void>('setTaskbarLabels', labels)
          .catchError((Object _) {});
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Synchronizes live playback state from [FiraMediaSessionBridge.isPlayingVN]
/// to the Windows Taskbar thumbnail toolbar and routes `taskbarAction` clicks
/// back into [FiraMediaSessionBridge.dispatchLocalAction].
class WindowsTaskbarSync extends StatefulWidget {
  const WindowsTaskbarSync({
    super.key,
    required this.child,
    this.channelOverride,
    this.platformOverride,
    this.isWebOverride,
    this.mediaBridgeOverride,
  });

  final Widget child;

  @visibleForTesting
  final MethodChannel? channelOverride;

  @visibleForTesting
  final TargetPlatform? platformOverride;

  @visibleForTesting
  final bool? isWebOverride;

  @visibleForTesting
  final FiraMediaSessionBridge? mediaBridgeOverride;

  @override
  State<WindowsTaskbarSync> createState() => _WindowsTaskbarSyncState();
}

class _WindowsTaskbarSyncState extends State<WindowsTaskbarSync> {
  static Object? _activeHandlerToken;

  final Object _handlerToken = Object();
  bool? _sentPlaying;
  bool _listening = false;

  MethodChannel get _channel =>
      widget.channelOverride ?? WindowCaptionSync.defaultChannel;
  FiraMediaSessionBridge get _mediaBridge =>
      widget.mediaBridgeOverride ?? FiraMediaSessionBridge.instance;
  bool get _isWindows =>
      !(widget.isWebOverride ?? kIsWeb) &&
      (widget.platformOverride ?? defaultTargetPlatform) ==
          TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    _attachIfNeeded();
  }

  @override
  void didUpdateWidget(covariant WindowsTaskbarSync oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaBridgeOverride != widget.mediaBridgeOverride &&
        _listening) {
      (oldWidget.mediaBridgeOverride ?? FiraMediaSessionBridge.instance)
          .isPlayingVN
          .removeListener(_onPlayingChanged);
      _listening = false;
      _sentPlaying = null;
    }
    _attachIfNeeded();
  }

  void _attachIfNeeded() {
    if (!_isWindows) return;
    _activeHandlerToken = _handlerToken;
    _channel.setMethodCallHandler(_onWindowCall);
    if (!_listening) {
      _listening = true;
      _mediaBridge.isPlayingVN.addListener(_onPlayingChanged);
      _pushPlayingState(_mediaBridge.isPlayingVN.value);
    }
  }

  void _onPlayingChanged() {
    _pushPlayingState(_mediaBridge.isPlayingVN.value);
  }

  void _pushPlayingState(bool playing) {
    if (!_isWindows || playing == _sentPlaying) return;
    _sentPlaying = playing;
    _channel
        .invokeMethod<void>('updateTaskbarTransport', playing)
        .catchError((Object _) {});
  }

  Future<dynamic> _onWindowCall(MethodCall call) async {
    if (call.method != 'taskbarAction') return null;
    final action = call.arguments as String?;
    if (action == null || action.isEmpty) return null;
    _mediaBridge.dispatchLocalAction(action);
    return null;
  }

  @override
  void dispose() {
    if (_listening) {
      _mediaBridge.isPlayingVN.removeListener(_onPlayingChanged);
      _listening = false;
    }
    if (_isWindows && identical(_activeHandlerToken, _handlerToken)) {
      _activeHandlerToken = null;
      _channel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
