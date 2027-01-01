// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/material.dart';

import '../services/app_log_service.dart';
import '../services/completion_feedback.dart';
import '../services/conversion_service_manager.dart';
import '../services/gallery_service.dart';
import '../services/l10n_x.dart';
import '../services/video_source.dart';
import '../widgets/studio_ui.dart';

enum ExtractItemState { waiting, running, saving, saved, failed, skipped }

/// 一条待提取任务：每次运行前解析新的输入路径（content URI 会生成新的 saf 参数），
/// 并用 参数列表直接执行，彻底避开命令字符串引号解析问题。
class ExtractJobItem {
  final String label;
  final String source;
  final String outputFileName;
  final String cachePath;
  final double totalDurationMs;
  final bool isAudio;
  final String? trashUri;
  final List<String> Function(String inputArg, bool software) buildArgs;
  final bool canHardwareFallback;

  const ExtractJobItem({
    required this.label,
    required this.source,
    required this.outputFileName,
    required this.cachePath,
    required this.totalDurationMs,
    required this.isAudio,
    required this.buildArgs,
    this.trashUri,
    this.canHardwareFallback = false,
  });
}

/// 统一的提取进度与结果页（单文件与批量共用）。
class ExtractRunScreen extends StatefulWidget {
  final List<ExtractJobItem> jobs;

  const ExtractRunScreen({super.key, required this.jobs});

  @override
  State<ExtractRunScreen> createState() => _ExtractRunScreenState();
}

class _ExtractRunScreenState extends State<ExtractRunScreen> {
  late final List<ExtractItemState> _states =
      List.filled(widget.jobs.length, ExtractItemState.waiting);

  final List<String?> _savedLocations = [];
  final List<String?> _errorHints = [];

  int _currentIndex = -1;
  double _itemProgress = 0;
  double _speed = 0;
  bool _running = true;
  bool _cancelledAll = false;
  bool _skipCurrent = false;
  bool _serviceActive = false;

  int get _savedCount =>
      _states.where((s) => s == ExtractItemState.saved).length;
  int get _failedCount =>
      _states.where((s) => s == ExtractItemState.failed).length;

  double get _overallProgress {
    if (widget.jobs.isEmpty) return 0;
    var done = 0.0;
    for (var i = 0; i < _states.length; i++) {
      if (_states[i] == ExtractItemState.running) {
        done += _itemProgress;
      } else if (_states[i] != ExtractItemState.waiting) {
        done += 1;
      }
    }
    return (done / widget.jobs.length).clamp(0.0, 1.0);
  }

  @override
  void initState() {
    super.initState();
    _savedLocations.length = widget.jobs.length;
    _errorHints.length = widget.jobs.length;
    unawaited(_runAll());
  }

  Future<void> _runAll() async {
    unawaited(ConversionServiceManager.requestNotificationPermission());
    await ConversionServiceManager.startService(widget.jobs.first.label);
    _serviceActive = true;

    try {
      for (var i = 0; i < widget.jobs.length; i++) {
        if (_cancelledAll) {
          for (var j = i; j < _states.length; j++) {
            if (_states[j] == ExtractItemState.waiting) {
              _states[j] = ExtractItemState.skipped;
            }
          }
          break;
        }
        if (!mounted) {
          _cancelledAll = true;
          break;
        }
        setState(() {
          _currentIndex = i;
          _itemProgress = 0;
          _speed = 0;
          _states[i] = ExtractItemState.running;
        });

        final item = widget.jobs[i];
        final outputFile = File(item.cachePath);
        try {
          if (await outputFile.exists()) await outputFile.delete();
        } catch (_) {}

        // 第一次尝试（默认含硬件加速），失败且允许硬编回退时换软件参数重试一次。
        var ok = await _executeOne(item, false);
        if (!ok && !_cancelledAll && !_skipCurrent && item.canHardwareFallback) {
          try {
            if (await outputFile.exists()) await outputFile.delete();
          } catch (_) {}
          if (mounted) setState(() => _itemProgress = 0);
          ok = await _executeOne(item, true);
        }
        final skipped = _skipCurrent;
        _skipCurrent = false;

        if (_cancelledAll || skipped) {
          try {
            if (await outputFile.exists()) await outputFile.delete();
          } catch (_) {}
          if (mounted) {
            setState(() => _states[i] = ExtractItemState.skipped);
          }
          continue;
        }

        if (ok) {
          if (mounted) setState(() => _states[i] = ExtractItemState.saving);
          try {
            String? loc;
            if (item.isAudio) {
              loc = await GalleryService.saveAudio(
                item.cachePath,
                displayName: item.outputFileName,
              );
            } else {
              loc = await GalleryService.saveVideoWithLocation(
                item.cachePath,
                displayName: item.outputFileName,
              );
            }
            // 保存成功后删除 cache 中的中间产物，释放存储空间。
            try {
              if (await outputFile.exists()) await outputFile.delete();
            } catch (_) {}
            if (mounted) {
              setState(() {
                _savedLocations[i] = loc;
                _states[i] = ExtractItemState.saved;
              });
            }
          } catch (e) {
            if (mounted) {
              setState(() {
                _states[i] = ExtractItemState.failed;
                _errorHints[i] = '$e';
              });
            }
          }
        } else {
          if (mounted) {
            setState(() => _states[i] = ExtractItemState.failed);
          }
        }
      }
    } finally {
      FFmpegKitConfig.enableStatisticsCallback(null);
      final anySaved = _states.any((s) => s == ExtractItemState.saved);
      if (anySaved && !_cancelledAll) {
        unawaited(CompletionFeedback.trigger());
        if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
          await ConversionServiceManager.showCompletion(
            mounted
              ? tr(context, '已完成 $_savedCount 个文件', '$_savedCount file(s) completed')
              : 'VidCraft',
          );
        } else {
          await ConversionServiceManager.stopService();
        }
      } else {
        await ConversionServiceManager.stopService();
      }
      _serviceActive = false;
      if (mounted) setState(() => _running = false);
    }
  }

  Future<bool> _executeOne(ExtractJobItem item, bool software) async {
    final completer = Completer<bool>();
    try {
      // 每次运行单独解析一次 saf: 参数（FFmpeg 关闭文件后会释放 saf 引用）。
      final inputArg = await VideoSource.ffmpegPath(item.source);
      final args = item.buildArgs(inputArg, software);
      final watch = Stopwatch()..start();
      var maxSpeed = 0.0;
      AppLogService.log(
        '提取',
        '${item.label}（software=$software）\n参数: ${args.join(' ')}',
      );

      var finished = false;
      await FFmpegKit.executeWithArgumentsAsync(
        args,
        (session) async {
          finished = true;
          final rc = await session.getReturnCode();
          final ok = ReturnCode.isSuccess(rc);
          final sec = watch.elapsedMilliseconds / 1000.0;
          if (ok) {
            AppLogService.log(
              '提取',
              '${item.label} 完成，用时 ${sec.toStringAsFixed(1)}s，最高倍速 ${maxSpeed.toStringAsFixed(2)}x',
            );
          } else {
            String log = '';
            try {
              log = await session.getLogsAsString();
            } catch (_) {}
            AppLogService.error(
              '提取',
              '${item.label} 失败 rc=$rc（software=$software）:\n${AppLogService.tailOf(log, 8000)}',
            );
          }
          if (!completer.isCompleted) {
            completer.complete(ok);
          }
        },
        null,
        (stats) {
          if (finished) return;
          final timeMs = stats.getTime();
          final p = (timeMs > 0 && item.totalDurationMs > 0)
              ? (timeMs / item.totalDurationMs).clamp(0.0, 1.0)
              : _itemProgress;
          final speed = stats.getSpeed();
          if (speed > maxSpeed) maxSpeed = speed;
          if (mounted) {
            setState(() {
              if (p > _itemProgress) _itemProgress = p;
              _speed = speed;
            });
          }
          final speedText = speed > 0 ? '${speed.toStringAsFixed(1)}x' : '';
          unawaited(
            ConversionServiceManager.updateProgress(
              (_itemProgress * 100).round(),
              speedText,
              title: item.label,
            ),
          );
        },
      );
      final result = await completer.future;
      return result;
    } catch (e) {
      debugPrint('Extract FFmpeg error: $e');
      if (!completer.isCompleted) completer.complete(false);
      return false;
    }
  }

  Future<void> _onSkipCurrent() async {
    if (!_running || _cancelledAll) return;
    _skipCurrent = true;
    try {
      await FFmpegKit.cancel();
    } catch (_) {}
  }

  Future<void> _onCancelAll() async {
    if (!_running || _cancelledAll) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(context, '取消全部任务？', 'Cancel all tasks?')),
        content: Text(
          tr(context, '正在执行的提取会停止，已完成并保存的文件会保留。', 'The current extraction will stop. Already saved files are kept.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr(context, '继续', 'Continue')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(context, '取消全部', 'Cancel All')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    _cancelledAll = true;
    _skipCurrent = false;
    try {
      await FFmpegKit.cancel();
    } catch (_) {}
  }

  Future<void> _openResult(int index) async {
    final item = widget.jobs[index];
    final loc = _savedLocations[index];
    if (loc != null) {
      final ok = await GalleryService.openSavedFile(
        loc,
        item.isAudio ? 'audio/*' : 'video/*',
      );
      if (ok) return;
    }
    if (item.isAudio) {
      await GalleryService.viewSavedAudio(item.outputFileName);
    } else {
      await GalleryService.viewSavedVideo(item.outputFileName);
    }
  }

  Future<void> _trashSavedOriginals() async {
    final uris = <String>[
      for (var i = 0; i < widget.jobs.length; i++)
        if (_states[i] == ExtractItemState.saved && widget.jobs[i].trashUri != null)
          widget.jobs[i].trashUri!,
    ];
    if (uris.isEmpty) return;
    try {
      final ok = await GalleryService.trashOriginals(uris);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? tr(context, '已将原片移入系统回收站（30 天可恢复）', 'Moved originals to system trash')
                : tr(context, '未移动原片', 'No originals moved'),
          ),
        ),
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    FFmpegKitConfig.enableStatisticsCallback(null);
    if (_serviceActive || _running) {
      unawaited(ConversionServiceManager.stopService());
      unawaited(FFmpegKit.cancel().catchError((_) {}));
    }
    super.dispose();
  }

  static String _fmtMs(double ms) {
    final s = (ms / 1000).round();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSavedTrash = widget.jobs.any((j) => j.trashUri != null);

    return PopScope(
      canPop: !_running,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onCancelAll();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: _running
              ? IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: _onCancelAll,
                )
              : IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.of(context).pop(_savedCount > 0),
                ),
          title: Text(
            _running
                ? tr(context, '正在提取…', 'Extracting…')
                : _cancelledAll
                    ? tr(context, '已取消任务', 'Tasks cancelled')
                    : tr(context, '提取完成', 'Extraction Complete'),
          ),
        ),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: StudioCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '${(_overallProgress * 100).toStringAsFixed(0)}%',
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _running
                                  ? '${_currentIndex + 1} / ${widget.jobs.length} · ${_speed > 0 ? '${_speed.toStringAsFixed(1)}x · ' : ''}${_fmtMs(widget.jobs[_currentIndex].totalDurationMs * _itemProgress)}'
                                  : tr(context, '成功保存 $_savedCount 个，失败 $_failedCount 个', '$_savedCount saved, $_failedCount failed'),
                              style: theme.textTheme.bodyLarge,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      LinearProgressIndicator(
                        value: _overallProgress,
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: widget.jobs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final item = widget.jobs[index];
                    final st = _states[index];
                    return StudioCard(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      child: Row(
                        children: [
                          _statusIcon(st),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.outputFileName,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _statusLabel(context, st, index),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: st == ExtractItemState.failed
                                        ? theme.colorScheme.error
                                        : theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (st == ExtractItemState.saved)
                            IconButton(
                              icon: const Icon(Icons.play_circle_outline),
                              tooltip: tr(context, '打开', 'Open'),
                              onPressed: () => _openResult(index),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: _running
                    ? Row(
                        children: [
                          if (widget.jobs.length > 1) ...[
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _onSkipCurrent,
                                icon: const Icon(Icons.skip_next),
                                label: Text(tr(context, '跳过当前', 'Skip')),
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _onCancelAll,
                              style: FilledButton.styleFrom(
                                backgroundColor: theme.colorScheme.errorContainer,
                                foregroundColor: theme.colorScheme.onErrorContainer,
                              ),
                              icon: const Icon(Icons.stop_circle_outlined),
                              label: Text(tr(context, '全部取消', 'Cancel All')),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          if (_savedCount > 0 && hasSavedTrash)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: _trashSavedOriginals,
                                  icon: const Icon(Icons.delete_outline),
                                  label: Text(tr(context, '将已提取的原片放入回收站', 'Move Originals to Trash')),
                                ),
                              ),
                            ),
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: FilledButton(
                              onPressed: () => Navigator.of(context).pop(_savedCount > 0),
                              child: Text(tr(context, '完成', 'Done'), style: const TextStyle(fontSize: 17)),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusIcon(ExtractItemState st) {
    switch (st) {
      case ExtractItemState.waiting:
        return const Icon(Icons.schedule, color: Colors.grey);
      case ExtractItemState.running:
        return const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5));
      case ExtractItemState.saving:
        return const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5));
      case ExtractItemState.saved:
        return const Icon(Icons.check_circle, color: Color(0xFF2E9E6B));
      case ExtractItemState.failed:
        return const Icon(Icons.error, color: Colors.red);
      case ExtractItemState.skipped:
        return const Icon(Icons.skip_next, color: Colors.grey);
    }
  }

  String _statusLabel(BuildContext context, ExtractItemState st, int index) {
    switch (st) {
      case ExtractItemState.waiting:
        return tr(context, '等待中', 'Waiting');
      case ExtractItemState.running:
        return '${(_itemProgress * 100).clamp(0, 100).toStringAsFixed(0)}%';
      case ExtractItemState.saving:
        return tr(context, '正在写入保存位置…', 'Saving…');
      case ExtractItemState.saved:
        return tr(context, '已自动保存', 'Saved automatically');
      case ExtractItemState.failed:
        return _errorHints[index] ?? tr(context, '失败或源文件无音轨', 'Failed');
      case ExtractItemState.skipped:
        return tr(context, '已跳过', 'Skipped');
    }
  }
}
