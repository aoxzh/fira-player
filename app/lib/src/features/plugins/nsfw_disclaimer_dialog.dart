// Long, scrollable 6-clause 18+ Legal & Compliance Disclaimer required before
// enabling the default-OFF Official NSFW Metadata & Private Vault plugin.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_official_plugins_provider.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

/// Displays the mandatory 18+ compliance disclaimer dialog.
///
/// Returns `true` ONLY when the user checks the confirmation box and explicitly
/// taps "Enable Official Plugin"; otherwise returns `false`.
Future<bool> showNsfwDisclaimerDialog(BuildContext context) async {
  final accepted = await showFiraAdaptiveDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const NsfwDisclaimerDialog(),
  );
  return accepted == true;
}

class _DisclaimerClause {
  const _DisclaimerClause({required this.title, required this.body});

  final String title;
  final String body;
}

/// Hinge-safe Obsidian Cinema dialog containing the full 6-clause 18+ legal and
/// privacy compliance disclaimer with a mandatory confirmation checkbox.
class NsfwDisclaimerDialog extends StatefulWidget {
  const NsfwDisclaimerDialog({super.key});

  @override
  State<NsfwDisclaimerDialog> createState() => _NsfwDisclaimerDialogState();
}

class _NsfwDisclaimerDialogState extends State<NsfwDisclaimerDialog> {
  final ScrollController _scrollController = ScrollController();
  bool _accepted = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  List<_DisclaimerClause> _clauses(bool zh) {
    if (zh) {
      return const [
        _DisclaimerClause(
          title: '1. 年龄要求（18+ / 法定成年）',
          body:
              '您确认自己已年满 18 周岁，并已达到您所在国家、地区或司法管辖区规定的法定成年年龄，依法有权查阅成人向媒体元数据及管理个人私有影音文件。本插件严禁未成年人启用；若当前设备由家庭成员或他人共用，请务必配置私密库 PIN 锁并谨慎启用。',
        ),
        _DisclaimerClause(
          title: '2. 纯净本地与个人片库工具（零内置内容）',
          body:
              'Fira Player 是一款纯粹的本地与 NAS 影音播放器。本应用及本官方插件均不内置、不托管、不分发、也不索引任何成人音视频媒体、在线播放地址、磁力/种子搜索站或预置第三方成人刮削站点。即使不启用任何在线元数据查询，您本地或 NAS 目录中自备的 .nfo 文件与封面图片仍可完全离线读取与展示。',
        ),
        _DisclaimerClause(
          title: '3. 用户自身法律与合规责任',
          body:
              '您对个人本地硬盘、NAS 或私有服务器中存储的所有媒体文件的合法来源、持有权限与使用行为承担全部法律及监管合规责任。对于您自行填写的 TMDB API 密钥或自定义 MetaTube / MHTI 兼容后端服务，您亦须自行确保其符合当地法律法规及目标服务的条款要求。',
        ),
        _DisclaimerClause(
          title: '4. 第三方元数据服务与零遥测隐私保护',
          body:
              '仅当您明确开启 TMDB R18（include_adult=true）或配置自定义 MetaTube / MHTI 兼容元数据接口时，Fira Player 才会将从本地文件名解析出的发行番号或标题直接发送至您指定的服务器。Fira Player 不运行任何中心中转服务器，不收集、不上传也不记录您的片库目录、观影日志或个人身份遥测数据。',
        ),
        _DisclaimerClause(
          title: '5. 本地隐私隔离与私密库安全边界',
          body:
              '标记为 NSFW 的影片及私密媒体源将与常规首页、片库、全局搜索、继续观看、智能合集及观影统计严格隔离。私密库每次启动默认处于锁定状态，并在应用切入后台或隐藏时自动重新上锁，同时支持可选加盐 SHA-256 PIN 密码锁与缩略图隐私模糊模式。但设备的物理安全、系统截屏权限、屏幕共享与系统级备份仍由您自行负责保护。',
        ),
        _DisclaimerClause(
          title: '6. 可随时撤销的自愿启用与商店合规声明',
          body:
              '本官方插件默认严格关闭，且在 App Store 等应用商店分发渠道中永久隐藏。您随时可以在“插件与规则”页面关闭本插件：关闭后将立即停用在线 NSFW 元数据查询与番号/里番解析规则，并立即锁定且隐藏私密库 UI 入口，而不会删除您本地或 NAS 中的任何原始视频文件。',
        ),
      ];
    }

    return const [
      _DisclaimerClause(
        title: '1. Age Requirement (18+ / Legal Majority)',
        body:
            'You confirm that you are at least 18 years old and have reached the age of legal majority in your country, state, or jurisdiction, and that you are legally permitted to access adult-oriented media metadata and manage your own personal media files. This plugin is strictly not intended for minors. On shared or family devices, you should configure a Vault PIN lock before enabling.',
      ),
      _DisclaimerClause(
        title: '2. Pure Local & Personal Library Tool (Zero Bundled Content)',
        body:
            'Fira Player is a pure local and NAS cinema media player. Neither Fira Player nor this official plugin bundles, hosts, streams, or indexes any adult media files, streaming URLs, torrent or magnet indexers, or pre-configured third-party adult scraping websites. Your own local or NAS .nfo sidecar files and local cover artwork continue to work cleanly offline without any online scraping.',
      ),
      _DisclaimerClause(
        title: '3. User Legal & Regulatory Responsibility',
        body:
            'You bear sole legal and regulatory responsibility for the legality, ownership, storage, and use of all media files stored on your local drives, NAS, or personal servers. You are likewise solely responsible for any TMDB API keys or external self-hosted or third-party MetaTube/MHTI-compatible metadata endpoints you choose to configure, and for complying with all applicable laws and third-party terms.',
      ),
      _DisclaimerClause(
        title: '4. Third-Party Metadata Services & Zero-Telemetry Privacy',
        body:
            'Only when you explicitly enable TMDB R18 (include_adult=true) or configure a custom MetaTube/MHTI-compatible metadata backend URL will Fira Player transmit parsed release codes or titles directly from your device to the server you selected. Fira Player operates no central proxy for metadata queries and collects zero telemetry, viewing history, library inventories, or usage logs.',
      ),
      _DisclaimerClause(
        title: '5. Local Privacy & Discreet Vault Isolation',
        body:
            'Items marked NSFW and sources flagged as private are strictly isolated from standard Home, Library, Search, Continue Watching, Smart Collections, and Viewing Stats views. The Private Vault starts locked on every app launch, automatically re-locks whenever the app is paused or hidden in the background, and supports an optional salted SHA-256 Vault PIN and Discreet Thumbnail Blur. Physical device security, OS-level backups, screenshots, and screen sharing remain your responsibility.',
      ),
      _DisclaimerClause(
        title: '6. Reversible Opt-In & Store Distribution Compliance',
        body:
            'This official plugin is strictly disabled by default and permanently hidden in App Store distribution builds. Your opt-in is fully reversible at any time from the Plugins Hub: disabling it immediately deactivates online NSFW lookups and filename parsing, locks the session, and hides all Private Vault UI entry points without deleting any of your local or NAS files.',
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final clauses = _clauses(zh);

    return FiraAdaptiveDialog(
      key: const Key('nsfw_disclaimer_dialog'),
      maxWidth: 580,
      padding: const EdgeInsets.all(FiraSpacing.lg),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            Icons.verified_user_outlined,
            size: 22,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(
              zh
                  ? '18+ 成人内容与合规免责声明'
                  : '18+ Adult Metadata & Compliance Disclaimer',
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.xs),
          const FiraMetaTag(label: '18+ · $kOfficialNsfwDisclaimerVersion'),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            zh
                ? '启用官方 NSFW 元数据与私密库插件（Peach-Mitao + MHTI）前，请完整阅读以下 6 项条款并勾选确认。'
                : 'Please read all 6 terms below carefully before opting into the Official NSFW Metadata & Private Vault plugin (Peach-Mitao + MHTI).',
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 340),
              child: FiraSurfaceCard(
                padding: EdgeInsets.zero,
                child: Scrollbar(
                  controller: _scrollController,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    key: const Key('nsfw_disclaimer_scroll_view'),
                    controller: _scrollController,
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < clauses.length; i++) ...[
                          if (i > 0) ...[
                            const SizedBox(height: FiraSpacing.md),
                            Divider(height: 1, color: colors.hairlineBorder),
                            const SizedBox(height: FiraSpacing.md),
                          ],
                          Text(
                            clauses[i].title,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface,
                            ),
                          ),
                          const SizedBox(height: FiraSpacing.xs),
                          Text(
                            clauses[i].body,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          FiraSurfaceCard(
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.sm,
              vertical: FiraSpacing.xs,
            ),
            onTap: () => setState(() => _accepted = !_accepted),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Checkbox(
                  key: const Key('nsfw_disclaimer_accept_checkbox'),
                  value: _accepted,
                  onChanged: (v) => setState(() => _accepted = v ?? false),
                ),
                const SizedBox(width: FiraSpacing.xs),
                Expanded(
                  child: Text(
                    zh
                        ? '我确认本人已年满 18 周岁，并已完整阅读、理解并同意上述全部条款'
                        : 'I confirm I am 18+ and have read, understood, and agree to all terms above',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w500,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('nsfw_disclaimer_cancel_btn'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton(
          key: const Key('nsfw_disclaimer_confirm_btn'),
          onPressed: _accepted ? () => Navigator.of(context).pop(true) : null,
          child: Text(zh ? '启用官方插件' : 'Enable Official Plugin'),
        ),
      ],
    );
  }
}
