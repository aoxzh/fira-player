// Helpers for MediaDetailPage playback target resolution (auto + manual
// version selection preserving full resolved URI, fileId, profileId, and
// subtitles) and profile parental-rating restriction view.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';

/// Resolves a [FiraPlaybackTarget] for [item], honoring an explicit manually
/// selected [version] via `resolvePlaybackForFile` while NEVER overwriting a
/// resolved URI with a source-relative `version.path`.
Future<FiraPlaybackTarget?> resolveMediaDetailPlaybackTarget({
  required FiraCoreService core,
  required FiraMediaItem item,
  FiraMediaVersion? version,
  int? activeProfileId,
}) async {
  var profileId = activeProfileId;
  if (profileId == null) {
    try {
      profileId = (await core.getActiveProfile()).id;
    } catch (_) {}
  }

  if (version != null && version.fileId > 0) {
    final resolved = await core.resolvePlaybackForFile(
      item.id,
      version.fileId,
      profileId: profileId,
    );
    if (resolved != null) {
      return resolved.copyWith(
        profileId: resolved.profileId ?? profileId,
        fileId: resolved.fileId ?? version.fileId,
      );
    }
    if (!version.isLocal && version.sourceId > 0 && version.path.isNotEmpty) {
      final remote = await core.resolveRemoteFilePlayback(
        version.sourceId,
        version.path,
      );
      if (remote != null) {
        final base = await core.resolvePlayback(item.id, profileId: profileId);
        return FiraPlaybackTarget(
          itemId: item.id,
          itemUid: item.uid,
          title: base?.title ?? item.title,
          subtitle: version.versionLabel,
          uri: remote.uri,
          viaProxy: remote.viaProxy,
          container: version.container.isNotEmpty
              ? version.container
              : remote.container,
          sizeBytes: version.sizeBytes > 0
              ? version.sizeBytes
              : remote.sizeBytes,
          resumePositionMs: base?.resumePositionMs ?? 0,
          durationMs: version.durationMs > 0
              ? version.durationMs
              : (base?.durationMs ?? item.durationMs),
          externalSubtitles: remote.externalSubtitles.isNotEmpty
              ? remote.externalSubtitles
              : (base?.externalSubtitles ?? const []),
          profileId: profileId,
          fileId: version.fileId,
          dolbyVisionProfile:
              version.dvProfile ??
              remote.dolbyVisionProfile ??
              base?.dolbyVisionProfile,
          dolbyVisionCompatId:
              version.dvCompatId ??
              remote.dolbyVisionCompatId ??
              base?.dolbyVisionCompatId,
        );
      }
    }
  }

  final base = await core.resolvePlayback(item.id, profileId: profileId);
  if (base == null) return null;
  return base.copyWith(profileId: base.profileId ?? profileId);
}

/// Returns `true` if [error] indicates the active family profile is blocked
/// from accessing the requested media detail by content-rating rules.
bool isProfileRestrictedDetailError(Object? error) {
  if (error == null) return false;
  final errText = '$error'.toLowerCase();
  return errText.contains('permission_denied') ||
      errText.contains('restricted for profile');
}

/// Restricted-content placeholder shown when a Kids/rating-limited profile
/// attempts to open a blocked item's detail page.
class MediaDetailProfileRestrictedView extends StatelessWidget {
  const MediaDetailProfileRestrictedView({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final gutter = FiraAdaptiveInfo.of(context).horizontalGutter;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FiraPageHeader(
              leading: IconButton(
                key: const Key('media_detail_restricted_back_btn'),
                tooltip: l10n.playerBack,
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              title: l10n.mediaProfileRestrictedTitle,
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.sm,
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(FiraSpacing.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 48,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(height: FiraSpacing.md),
                      Text(
                        l10n.mediaProfileRestrictedBody,
                        key: const Key('media_detail_profile_restricted'),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
