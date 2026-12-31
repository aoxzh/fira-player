// 播放器内实时弹幕面板：Rust 哈希/标题自动匹配（弹弹play + 本地/VFS 侧车，ENR-07）、
// 手动关键词检索、本地 XML/JSON 导入与透明度/区域/速度调节。

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_player_bridge_ext.dart';
import '../../theme/theme.dart';
import 'danmaku_engine.dart';

/// 将 Rust `fetchDanmakuForItem` 返回的弹幕列表转换为渲染引擎 [DanmakuItem]（应用偏移并按时间升序排列）。
List<DanmakuItem> convertFiraDanmakuComments(
  List<FiraDanmakuComment> comments, {
  double shiftSec = 0.0,
}) {
  final out = <DanmakuItem>[];
  for (final c in comments) {
    final text = c.text.trim();
    if (text.isEmpty) continue;
    final t = c.timeSec + shiftSec;
    if (!t.isFinite || t < 0) continue;
    final mode = switch (c.mode.trim().toLowerCase()) {
      'top' => DanmakuMode.top,
      'bottom' => DanmakuMode.bottom,
      _ => DanmakuMode.rolling,
    };
    final rgb = c.colorRgb;
    final color = Color.fromARGB(
      255,
      (rgb >> 16) & 0xFF,
      (rgb >> 8) & 0xFF,
      rgb & 0xFF,
    );
    out.add(DanmakuItem(timeSec: t, text: text, mode: mode, color: color));
  }
  out.sort((a, b) => a.timeSec.compareTo(b.timeSec));
  return out;
}

class PlayerDanmakuSheet extends StatefulWidget {
  const PlayerDanmakuSheet({
    super.key,
    required this.initialQuery,
    required this.loadedCount,
    required this.config,
    required this.onConfigChanged,
    required this.onItemsLoaded,
    this.core,
    this.itemId = 0,
  });

  final String initialQuery;
  final int loadedCount;
  final DanmakuConfig config;
  final ValueChanged<DanmakuConfig> onConfigChanged;
  final ValueChanged<List<DanmakuItem>> onItemsLoaded;
  final FiraCoreService? core;
  final int itemId;

  @override
  State<PlayerDanmakuSheet> createState() => _PlayerDanmakuSheetState();
}

class _PlayerDanmakuSheetState extends State<PlayerDanmakuSheet> {
  late DanmakuConfig _cfg;
  late TextEditingController _searchCtrl;
  bool _searching = false;
  List<DandanEpisodeHit> _hits = const [];
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _cfg = widget.config;
    _searchCtrl = TextEditingController(text: widget.initialQuery);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _update(DanmakuConfig next) {
    setState(() => _cfg = next);
    widget.onConfigChanged(next);
  }

  Future<void> _pickLocalFile() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['xml', 'json'],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null) return;
    try {
      final items = await loadDanmakuFromFile(path);
      widget.onItemsLoaded(items);
      if (mounted) {
        setState(() => _statusMsg = 'Loaded ${items.length} comments');
      }
    } catch (e) {
      if (mounted) setState(() => _statusMsg = '$e');
    }
  }

  Future<void> _autoMatchViaCore() async {
    final core = widget.core;
    if (core == null || widget.itemId <= 0 || _searching) return;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() {
      _searching = true;
      _statusMsg = zh
          ? '正在计算文件哈希并自动匹配弹幕…'
          : 'Auto-matching danmaku by file hash & title…';
    });
    try {
      final res = await core.fetchDanmakuForItem(
        itemId: widget.itemId,
        allowOnline: true,
      );
      if (!mounted) return;
      if (res == null || res.comments.isEmpty) {
        setState(() {
          _searching = false;
          _statusMsg = zh
              ? '自动匹配未命中，可尝试下方关键词手动检索或配置弹弹play 凭据'
              : 'No hash/sidecar match found. Try manual title search below.';
        });
        return;
      }
      final items = convertFiraDanmakuComments(
        res.comments,
        shiftSec: res.shiftSec,
      );
      widget.onItemsLoaded(items);
      final epPart = res.matchedEpisodeId != null
          ? ' (#${res.matchedEpisodeId})'
          : '';
      setState(() {
        _searching = false;
        _statusMsg = zh
            ? '已自动加载 ${items.length} 条弹幕 · 来源 ${res.source}$epPart'
            : 'Auto-matched ${items.length} comments via ${res.source}$epPart';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _statusMsg = '$e';
      });
    }
  }

  Future<void> _searchOnline() async {
    final q = _searchCtrl.text.trim();
    if (q.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _statusMsg = null;
    });
    final hits = await DandanplayClient.searchEpisodes(q);
    if (!mounted) return;
    setState(() {
      _searching = false;
      _hits = hits;
      if (hits.isEmpty) _statusMsg = 'No online matches';
    });
  }

  Future<void> _loadEpisodeComments(DandanEpisodeHit hit) async {
    setState(() => _searching = true);
    final items = await DandanplayClient.fetchComments(hit.episodeId);
    if (!mounted) return;
    widget.onItemsLoaded(items);
    setState(() {
      _searching = false;
      _statusMsg = '${hit.animeTitle} · ${items.length}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.sm,
          FiraSpacing.lg,
          FiraSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: FiraSpacing.md),
                decoration: BoxDecoration(
                  color: colors.outline.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(FiraRadius.pill),
                ),
              ),
            ),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(FiraSpacing.sm),
                  decoration: BoxDecoration(
                    color: colors.cinemaCyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(FiraRadius.sm),
                  ),
                  child: Icon(
                    Icons.subtitles_outlined,
                    size: 18,
                    color: colors.cinemaCyan,
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    zh
                        ? '弹幕图层 (${widget.loadedCount} 条)'
                        : 'Danmaku (${widget.loadedCount})',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Switch(
                  value: _cfg.enabled,
                  onChanged: (v) => _update(_cfg.copyWith(enabled: v)),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
            if (widget.core != null && widget.itemId > 0) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('danmaku_auto_match_btn'),
                  onPressed: _searching
                      ? null
                      : () => unawaited(_autoMatchViaCore()),
                  icon: _searching
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_awesome_rounded, size: 18),
                  label: Text(
                    zh
                        ? '智能匹配弹幕（本地侧车 / 弹弹play 文件哈希）'
                        : 'Auto-Match Danmaku (Sidecar / Hash)',
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
            ],
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: zh ? '搜索弹弹play 番剧弹幕…' : 'Search Dandanplay…',
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => unawaited(_searchOnline()),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FilledButton.tonalIcon(
                  onPressed: _searching
                      ? null
                      : () => unawaited(_searchOnline()),
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: Text(zh ? '检索' : 'Search'),
                ),
                const SizedBox(width: FiraSpacing.xs),
                OutlinedButton.icon(
                  onPressed: () => unawaited(_pickLocalFile()),
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: Text(zh ? '本地 XML' : 'Local'),
                ),
              ],
            ),
            AnimatedSwitcher(
              duration: disableAnimations ? Duration.zero : FiraDurations.fast,
              child: _statusMsg == null
                  ? const SizedBox.shrink(key: ValueKey('danmaku_status_empty'))
                  : Padding(
                      key: ValueKey('danmaku_status_${_statusMsg!}'),
                      padding: const EdgeInsets.only(top: FiraSpacing.xs + 2),
                      child: Text(
                        _statusMsg!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.cinemaCyan,
                        ),
                      ),
                    ),
            ),
            if (_hits.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.sm),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 168),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _hits.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: FiraSpacing.xs),
                  itemBuilder: (_, idx) {
                    final hit = _hits[idx];
                    return Material(
                      color: colors.surfaceVariant.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(FiraRadius.sm),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        dense: true,
                        title: Text(
                          hit.animeTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          hit.episodeTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.download_rounded, size: 18),
                        onTap: () => unawaited(_loadEpisodeComments(hit)),
                      ),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: FiraSpacing.md),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                FilterChip(
                  label: Text(zh ? '滚动弹幕' : 'Rolling'),
                  selected: _cfg.showRolling,
                  onSelected: (v) => _update(_cfg.copyWith(showRolling: v)),
                ),
                FilterChip(
                  label: Text(zh ? '顶部弹幕' : 'Top'),
                  selected: _cfg.showTop,
                  onSelected: (v) => _update(_cfg.copyWith(showTop: v)),
                ),
                FilterChip(
                  label: Text(zh ? '底部弹幕' : 'Bottom'),
                  selected: _cfg.showBottom,
                  onSelected: (v) => _update(_cfg.copyWith(showBottom: v)),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),
            _SliderSettingRow(
              label: zh ? '不透明度' : 'Opacity',
              valueLabel: '${(_cfg.opacity * 100).round()}%',
              value: _cfg.opacity,
              min: 0.2,
              max: 1.0,
              onChanged: (v) => _update(_cfg.copyWith(opacity: v)),
            ),
            _SliderSettingRow(
              label: zh ? '显示区域' : 'Screen Area',
              valueLabel: '${(_cfg.areaFraction * 100).round()}%',
              value: _cfg.areaFraction,
              min: 0.25,
              max: 1.0,
              onChanged: (v) => _update(_cfg.copyWith(areaFraction: v)),
            ),
            _SliderSettingRow(
              label: zh ? '字号倍率' : 'Font Scale',
              valueLabel: '${_cfg.fontScale.toStringAsFixed(1)}×',
              value: _cfg.fontScale,
              min: 0.7,
              max: 1.5,
              onChanged: (v) => _update(_cfg.copyWith(fontScale: v)),
            ),
          ],
        ),
      ),
    );
  }
}

class _SliderSettingRow extends StatelessWidget {
  const _SliderSettingRow({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 78, child: Text(label)),
        Expanded(
          child: FiraSlider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(valueLabel, textAlign: TextAlign.end),
        ),
      ],
    );
  }
}
