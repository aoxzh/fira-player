// Isolated persistence for SurfSave private bookmarks, history, and preferences.
// Delegates state/serialization logic to `WebSnifferStoreNotifierBase` while
// remaining strictly scoped to `<appSupportDir>/fira_nsfw_online/surfsave_state.json`.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../downloads/web_sniffer_store.dart';
import 'nsfw_online_store.dart';

typedef SurfSaveBookmark = WebSnifferBookmark;
typedef SurfSaveHistoryEntry = WebSnifferHistoryEntry;
typedef SurfSaveState = WebSnifferState;

class SurfSaveStoreNotifier extends WebSnifferStoreNotifierBase {
  @override
  String get stateFileName => 'surfsave_state.json';

  @override
  Future<File?> resolveStateFile(String fileName) =>
      ref.read(nsfwOnlineStoreProvider).stateFile(fileName);
}

final surfSaveStoreProvider =
    NotifierProvider<SurfSaveStoreNotifier, SurfSaveState>(
      SurfSaveStoreNotifier.new,
    );
