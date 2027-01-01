// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../services/compression_queue_service.dart';
import '../services/l10n_x.dart';
import '../services/output_size_estimator.dart';
import '../services/preferences_service.dart';
import 'batch_config_screen.dart';

/// 压缩进度与排队列表界面：单文件与批量统一使用。
/// 当前正在压缩的视频名称、编码方式、实时倍速与剩余时间一目了然。
class CompressionQueueScreen extends StatefulWidget {
  final CompressionQueueService? service;

  const CompressionQueueScreen({super.key, this.service});

  @override
  State<CompressionQueueScreen> createState() => _CompressionQueueScreenState();
}

class _CompressionQueueScreenState extends State<CompressionQueueScreen> {
  String? _outputFolderLabel;
  ScaffoldMessengerState? _messenger;

  CompressionQueueService get _queue => widget.service ?? CompressionQueueService.instance;

  @override
  void initState() {
    super.initState();
    _queue.addListener(_onChanged);
    _loadFolder();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
  }

  Future<void> _loadFolder() async {
    final name = await PreferencesService.getCustomOutputFolderName();
    if (!mounted) return;
    setState(() => _outputFolderLabel = name);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _queue.removeListener(_onChanged);
    super.dispose();
  }

  String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _fmtDurationSec(int sec) {
    if (sec < 60) return '${sec}s';
    final m = sec ~/ 60;
    final s = sec % 60;
    return s > 0 ? '${m}m ${s}s' : '${m}m';
  }

  Future<void> _confirmStopAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(ctx, '停止全部任务？', 'Stop all tasks?')),
        content: Text(tr(ctx, '正在压缩的和排队中的任务都会停止，已完成保存的文件不受影响。', 'Current and queued tasks will stop. Saved files are kept.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(ctx, '继续压缩', 'Keep Running'))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Theme.of(ctx).colorScheme.error),
            child: Text(tr(ctx, '停止全部', 'Stop All')),
          ),
        ],
      ),
    );
    if (ok == true) _queue.cancelAll();
  }

  Future<void> _openAddBatch() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BatchConfigScreen(
          initialVideos: const [],
          queueService: _queue,
          fromQueue: true,
        ),
      ),
    );
    await _loadFolder();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = _queue.activeTask;
    final tasks = _queue.tasks;
    final hasActive = active != null;

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _queue.isProcessing) {
          _messenger?.showSnackBar(
            SnackBar(content: Text(tr(context, '压缩任务继续在后台运行，可在通知栏查看进度', 'Tasks continue in background; check the notification for progress'))),
          );
        }
      },
      child: Scaffold(
        key: const ValueKey('compression_queue_screen'),
        appBar: AppBar(
          title: Text(tr(context, '压缩进度', 'Compression')),
          actions: [
            if (_queue.tasks.any((t) => t.isTerminal))
              IconButton(
                tooltip: tr(context, '清除已结束记录', 'Clear finished'),
                icon: const Icon(Icons.cleaning_services_outlined),
                onPressed: _queue.isProcessing
                    ? null
                    : () => setState(() => _queue.clearFinished()),
              ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                children: [
                  if (hasActive) _buildActiveCard(context, active) else _buildIdleOrSummaryCard(context),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _queue.waitingCount > 0
                              ? tr(context, '任务队列（${_queue.waitingCount} 个排队中）', 'Queue (${_queue.waitingCount} waiting)')
                              : tr(context, '任务列表（共 ${tasks.length} 项）', 'Tasks (${tasks.length})'),
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (tasks.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(tr(context, '暂无任务', 'No tasks'), style: theme.textTheme.bodyMedium),
                    )
                  else
                    for (var i = 0; i < tasks.length; i++) _buildTaskTile(context, tasks[i], i),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('queue_add_more'),
                            onPressed: _openAddBatch,
                            icon: const Icon(Icons.add_to_queue),
                            label: Text(tr(context, '添加视频到队列', 'Add Videos')),
                          ),
                        ),
                        if (hasActive) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.tonalIcon(
                              key: const ValueKey('queue_skip_current'),
                              onPressed: _queue.skipCurrent,
                              icon: const Icon(Icons.skip_next),
                              label: Text(tr(context, '跳过当前', 'Skip Current')),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (hasActive) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const ValueKey('queue_stop_all'),
                        onPressed: _confirmStopAll,
                        icon: const Icon(Icons.stop_circle_outlined, color: Colors.redAccent),
                        label: Text(tr(context, '取消全部任务', 'Cancel All Tasks'), style: const TextStyle(color: Colors.redAccent)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveCard(BuildContext context, QueueTask task) {
    final theme = Theme.of(context);
    final pct = (task.progress * 100).clamp(0.0, 100.0);
    int? remainSec;
    if (task.speed > 0 && task.progress > 0 && task.progress < 1.0 && task.durationMs > 0) {
      remainSec = ((task.durationMs / 1000.0) * (1.0 - task.progress) / task.speed).round();
    }
    final projected = OutputSizeEstimator.projectedFinalBytes(
      currentBytes: task.outputSizeBytes,
      progress: task.progress,
    );

    final codecLabel = task.usingFallbackSoftware
        ? tr(context, '软件编码（硬编失败后回退）', 'Software (fallback)')
        : task.usedHardware
            ? tr(context, 'MediaCodec 硬件加速', 'MediaCodec Hardware')
            : tr(context, '软件编码', 'Software Encoder');

    return Card(
      key: const ValueKey('queue_active_card'),
      clipBehavior: Clip.antiAlias,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              theme.colorScheme.primary,
              theme.colorScheme.primary.withValues(alpha: 0.78),
              const Color(0xFF2F8C8A),
            ],
          ),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Icon(Icons.movie_rounded, color: Colors.white, size: 28),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr(context, '正在压缩', 'Compressing'),
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        task.label,
                        key: const ValueKey('queue_active_name'),
                        style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800, height: 1.25),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (task.infoSummary.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          task.infoSummary,
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 12.5),
                          maxLines: 2,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${pct.toStringAsFixed(0)}%',
                  style: const TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w900, height: 1),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(task.usedHardware && !task.usingFallbackSoftware ? Icons.bolt : Icons.memory, size: 15, color: Colors.white),
                      const SizedBox(width: 4),
                      Text(codecLabel, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: task.progress.clamp(0.0, 1.0),
                minHeight: 10,
                backgroundColor: Colors.white.withValues(alpha: 0.25),
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _pill(Icons.speed, task.speed > 0 ? '${task.speed.toStringAsFixed(2)}×' : '--'),
                _pill(Icons.timer_outlined, remainSec != null ? '~${_fmtDurationSec(remainSec)}' : tr(context, '估算中…', 'Estimating…')),
                _pill(
                  Icons.sd_card_outlined,
                  projected != null && projected > task.outputSizeBytes
                      ? '${_fmtBytes(task.outputSizeBytes)} / ~${_fmtBytes(projected)}'
                      : _fmtBytes(task.outputSizeBytes),
                ),
              ],
            ),
            if (_outputFolderLabel != null) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  const Icon(Icons.folder_outlined, size: 15, color: Colors.white70),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      tr(context, '输出到：$_outputFolderLabel', 'Output: $_outputFolderLabel'),
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _pill(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 5),
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _buildIdleOrSummaryCard(BuildContext context) {
    final theme = Theme.of(context);
    final total = _queue.tasks.length;
    final allDone = total > 0 && _queue.finishedCount == total;
    final largerCount = _queue.tasks
        .where((t) => t.status == QueueItemStatus.saved && t.largerThanSource)
        .length;
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(
              allDone ? Icons.task_alt : Icons.inbox_outlined,
              size: 48,
              color: allDone ? Colors.green : theme.colorScheme.outline,
            ),
            const SizedBox(height: 12),
            Text(
              allDone
                  ? tr(context, '本批任务已全部处理完成', 'All tasks finished')
                  : tr(context, '当前没有正在压缩的任务', 'No task is running right now'),
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            if (total > 0) ...[
              const SizedBox(height: 8),
              Text(
                tr(
                  context,
                  '已保存 ${_queue.savedCount} 个 · 失败 ${_queue.failedCount} 个 · 共 $total 个',
                  'Saved ${_queue.savedCount} · Failed ${_queue.failedCount} · Total $total',
                ),
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (largerCount > 0) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('queue_summary_larger_hint'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.redAccent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.cancel_rounded, size: 17, color: Colors.redAccent),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        tr(
                          context,
                          '其中 $largerCount 个压缩后比原文件更大（已用红叉标出）',
                          '$largerCount file(s) larger than source (marked with red X)',
                        ),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.redAccent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTaskTile(BuildContext context, QueueTask task, int index) {
    final theme = Theme.of(context);
    // 已保存但输出比源文件大：用醒目的红叉标记，避免误以为是成功的压缩结果。
    final larger = task.status == QueueItemStatus.saved && task.largerThanSource;
    final (label, color, icon) = larger
        ? (tr(context, '比原文件大', 'Larger'), Colors.redAccent, Icons.cancel_rounded)
        : switch (task.status) {
            QueueItemStatus.waiting => (tr(context, '排队中', 'Waiting'), theme.colorScheme.outline, Icons.schedule),
            QueueItemStatus.running => ('${(task.progress * 100).toStringAsFixed(0)}%', theme.colorScheme.primary, Icons.play_circle_fill),
            QueueItemStatus.saved => (tr(context, '已保存', 'Saved'), Colors.green, Icons.check_circle),
            QueueItemStatus.failed => (tr(context, '失败', 'Failed'), theme.colorScheme.error, Icons.error_outline),
            QueueItemStatus.skipped => (tr(context, '已跳过', 'Skipped'), theme.colorScheme.outline, Icons.remove_circle_outline),
          };
    final srcBytes = task.sourceSizeBytes;
    final outBytes = task.savedSizeBytes ??
        (task.outputSizeBytes > 0 ? task.outputSizeBytes : null);
    final String? sizeLine = task.status == QueueItemStatus.saved &&
            srcBytes != null &&
            srcBytes > 0 &&
            outBytes != null
        ? (larger
            ? tr(
                context,
                '已保存 · 原 ${_fmtBytes(srcBytes)} → 输出 ${_fmtBytes(outBytes)}（比原文件大）',
                'Saved · ${_fmtBytes(srcBytes)} → ${_fmtBytes(outBytes)} (larger than source)',
              )
            : tr(
                context,
                '已保存 · 原 ${_fmtBytes(srcBytes)} → 输出 ${_fmtBytes(outBytes)}',
                'Saved · ${_fmtBytes(srcBytes)} → ${_fmtBytes(outBytes)}',
              ))
        : null;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: larger
          ? Colors.redAccent.withValues(alpha: 0.08)
          : task.status == QueueItemStatus.running
              ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
              : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ListTile(
        dense: true,
        leading: CircleAvatar(
          radius: 15,
          backgroundColor: color.withValues(alpha: 0.14),
          child: Text('${index + 1}', style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.bold)),
        ),
        title: Text(task.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: (task.infoSummary.isEmpty && sizeLine == null)
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (task.infoSummary.isNotEmpty)
                    Text(
                      task.infoSummary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  if (sizeLine != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        sizeLine,
                        key: larger ? ValueKey('queue_task_larger_${task.id}') : null,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: larger ? FontWeight.w700 : FontWeight.w500,
                          color: larger ? Colors.redAccent : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              key: larger ? ValueKey('queue_task_larger_icon_${task.id}') : null,
              size: larger ? 18 : 15,
              color: color,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: larger ? 12.5 : 12,
                fontWeight: larger ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
            if (task.status == QueueItemStatus.waiting)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: tr(context, '移出队列', 'Remove from queue'),
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => _queue.removeWaiting(task.id),
              ),
            if (task.status == QueueItemStatus.failed || task.status == QueueItemStatus.skipped)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: tr(context, '重新加入队列', 'Retry'),
                icon: const Icon(Icons.refresh, size: 18),
                onPressed: () => _queue.retryTask(task.id),
              ),
          ],
        ),
      ),
    );
  }
}
