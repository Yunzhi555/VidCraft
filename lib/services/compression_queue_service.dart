// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'app_log_service.dart';
import 'batch_conversion_controller.dart';
import 'batch_planner.dart';
import 'conversion_job_builder.dart';
import 'gallery_service.dart';

enum QueueItemStatus { waiting, running, saved, failed, skipped }

/// 由队列在真正执行该条任务时再构建 FFmpeg 参数；返回 null 表示该条无需压缩
///（例如“仅音频”模式下源视频没有音轨），直接记为跳过。
typedef QueueJobFactory = Future<ConversionJob?> Function(String workDir);

typedef AudioQueueSaver = Future<void> Function(String path, String displayName);

/// 解析源视频大小（字节）；路径或 content:// 均可，无法获取返回 null。
typedef SourceSizeResolver = Future<int?> Function(String source);

/// 队列中的一项压缩任务。
class QueueTask {
  final String id;

  /// 源视频展示名称（用于界面标题，区别于输出文件名）。
  final String label;

  /// 附加摘要（如 3840×2160 → 1280×720 · 硬编加速）。
  final String infoSummary;
  final QueueJobFactory jobFactory;
  final String? audioFolder;
  final int durationMs;

  /// 任务完成后可删除的缓存源文件路径（仅批量选择复制到 cache/<uuid>/ 的源副本）。
  final List<String> cacheCleanupPaths;

  /// 源文件路径或 content:// URI，用于压缩完成后比较输出是否反而变大。
  final String? sourcePath;

  QueueItemStatus status;
  double progress;
  double speed;
  int outputSizeBytes;
  bool usedHardware;
  bool usingFallbackSoftware;
  String? errorSummary;
  String savedFileName;

  /// 源文件大小（字节），压缩开始时解析；未知为 null。
  int? sourceSizeBytes;

  /// 保存前记录的实际输出文件大小（字节）。
  int? savedSizeBytes;

  /// 输出文件比源文件还大（压缩后反而变大）。
  bool largerThanSource;

  QueueTask({
    required this.id,
    required this.label,
    required this.jobFactory,
    this.infoSummary = '',
    this.audioFolder,
    this.durationMs = 0,
    this.cacheCleanupPaths = const [],
    this.sourcePath,
  })  : status = QueueItemStatus.waiting,
        progress = 0,
        speed = 0,
        outputSizeBytes = 0,
        usedHardware = false,
        usingFallbackSoftware = false,
        savedFileName = '',
        sourceSizeBytes = null,
        savedSizeBytes = null,
        largerThanSource = false;

  bool get isTerminal =>
      status == QueueItemStatus.saved ||
      status == QueueItemStatus.failed ||
      status == QueueItemStatus.skipped;
}

/// 全局唯一的压缩队列服务（应用内单例）。
///
/// - 任务按加入顺序串行执行；上一条还在压缩时新加入的任务自动进入排队列表。
/// - 离开压缩页面后队列仍在后台继续（前台服务通知保活），回到页面即可看到实时进度。
/// - 每条完成后立即保存到用户设定的视频输出目录（或音频目录）并清理缓存临时文件。
class CompressionQueueService extends ChangeNotifier {
  static final CompressionQueueService instance = CompressionQueueService._();

  CompressionQueueService._({
    BatchPlatform? platform,
    AudioQueueSaver? audioSaver,
    SourceSizeResolver? sourceSizeResolver,
  })  : _platform = platform ?? DefaultBatchPlatform(),
        _audioSaver = audioSaver ?? _defaultAudioSaver,
        _sourceSizeResolver = sourceSizeResolver ?? _defaultSourceSize;

  /// 供测试注入平台与保存回调的构造器。
  @visibleForTesting
  factory CompressionQueueService.forTest({
    required BatchPlatform platform,
    AudioQueueSaver? audioSaver,
    SourceSizeResolver? sourceSizeResolver,
  }) => CompressionQueueService._(
    platform: platform,
    audioSaver: audioSaver,
    sourceSizeResolver: sourceSizeResolver,
  );

  static Future<int?> _defaultSourceSize(String source) async {
    try {
      if (!source.startsWith('content://')) {
        final file = File(source);
        if (await file.exists()) return await file.length();
      }
    } catch (_) {}
    try {
      return await GalleryService.getSourceSize(source);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _defaultAudioSaver(String path, String displayName) async {
    await GalleryService.saveAudio(path, displayName: displayName);
  }

  final BatchPlatform _platform;
  final AudioQueueSaver _audioSaver;
  final SourceSizeResolver _sourceSizeResolver;

  final List<QueueTask> _tasks = <QueueTask>[];
  List<QueueTask> get tasks => List.unmodifiable(_tasks);

  bool _processing = false;
  bool _cancelAllRequested = false;
  bool _skipCurrentRequested = false;
  String? _activeTaskId;
  int _seq = 0;

  bool get isProcessing => _processing;
  QueueTask? get activeTask {
    final id = _activeTaskId;
    if (id == null) return null;
    for (final t in _tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  int get savedCount => _tasks.where((t) => t.status == QueueItemStatus.saved).length;
  int get failedCount => _tasks.where((t) => t.status == QueueItemStatus.failed).length;
  int get waitingCount => _tasks.where((t) => t.status == QueueItemStatus.waiting).length;
  int get finishedCount => _tasks.where((t) => t.isTerminal).length;

  double get overallProgress {
    if (_tasks.isEmpty) return 0;
    final totalDur = _tasks.fold<int>(0, (s, t) => s + (t.durationMs > 0 ? t.durationMs : 1));
    var done = 0.0;
    for (final t in _tasks) {
      final w = (t.durationMs > 0 ? t.durationMs : 1).toDouble();
      if (t.isTerminal) {
        done += w;
      } else if (t.status == QueueItemStatus.running) {
        done += w * t.progress.clamp(0.0, 1.0);
      }
    }
    return totalDur == 0 ? 0 : (done / totalDur).clamp(0.0, 1.0);
  }

  String nextTaskId() => '${DateTime.now().millisecondsSinceEpoch}_${_seq++}';

  /// 把一批任务加入队列；如果已有任务在跑，它们自动排在后面等待。
  Future<void> enqueueAll(Iterable<QueueTask> newTasks) async {
    final list = newTasks.toList();
    if (list.isEmpty) return;
    final hadActive = _processing;
    _tasks.addAll(list);
    AppLogService.log(
      '队列',
      '${hadActive ? '已有任务执行中，新任务进入排队列表' : '启动队列'}：新增 ${list.length} 项，当前队列共 ${_tasks.length} 项',
    );
    notifyListeners();
    if (!_processing) {
      unawaited(_runLoop());
    }
  }

  /// 取消当前正在压缩的一条，自动继续下一条。
  void skipCurrent() {
    if (_activeTaskId == null) return;
    _skipCurrentRequested = true;
    AppLogService.warn('队列', '用户取消当前任务（${_activeTaskId ?? ''}）');
    unawaited(_platform.cancel());
  }

  /// 取消整个队列：正在跑的停止，排队中的标记为跳过。已完成的不受影响。
  void cancelAll() {
    if (!_processing && _tasks.every((t) => t.isTerminal)) return;
    _cancelAllRequested = true;
    for (final t in _tasks) {
      if (t.status == QueueItemStatus.waiting) t.status = QueueItemStatus.skipped;
    }
    notifyListeners();
    unawaited(_platform.cancel());
    unawaited(_platform.stopNotification());
  }

  /// 移除一个还在排队中的任务。
  bool removeWaiting(String id) {
    final idx = _tasks.indexWhere((t) => t.id == id);
    if (idx < 0 || _tasks[idx].status != QueueItemStatus.waiting) return false;
    _tasks.removeAt(idx);
    notifyListeners();
    return true;
  }

  /// 失败/跳过的任务重新排入队列末尾。
  Future<void> retryTask(String id) async {
    final idx = _tasks.indexWhere((t) => t.id == id);
    if (idx < 0) return;
    final old = _tasks[idx];
    if (old.status == QueueItemStatus.running || old.status == QueueItemStatus.waiting) return;
    final fresh = QueueTask(
      id: nextTaskId(),
      label: old.label,
      infoSummary: old.infoSummary,
      jobFactory: old.jobFactory,
      audioFolder: old.audioFolder,
      durationMs: old.durationMs,
      cacheCleanupPaths: old.cacheCleanupPaths,
      sourcePath: old.sourcePath,
    );
    _tasks.removeAt(idx);
    _tasks.add(fresh);
    notifyListeners();
    if (!_processing) unawaited(_runLoop());
  }

  void clearFinished() {
    _tasks.removeWhere((t) => t.isTerminal);
    notifyListeners();
  }

  Future<void> _runLoop() async {
    _processing = true;
    _cancelAllRequested = false;
    _notify();
    String? baseDir;
    try {
      baseDir = await _platform.prepareCacheDir();
    } catch (_) {
      try {
        final tmp = await getTemporaryDirectory();
        baseDir = '${tmp.path}/conversions';
      } catch (_) {}
    }
    await _platform.startNotification('压缩队列');

    try {
      while (true) {
        if (_cancelAllRequested) {
          for (final t in _tasks) {
            if (t.status == QueueItemStatus.waiting) t.status = QueueItemStatus.skipped;
          }
          break;
        }
        final idx = _tasks.indexWhere((t) => t.status == QueueItemStatus.waiting);
        if (idx < 0) break;
        final task = _tasks[idx];
        _activeTaskId = task.id;
        _skipCurrentRequested = false;
        task.status = QueueItemStatus.running;
        task.progress = 0;
        task.speed = 0;
        task.outputSizeBytes = 0;
        _notify();

        final result = await _runOne(task, baseDir);
        task.status = result;
        _activeTaskId = null;
        _notify();
      }
    } finally {
      final wasCancelled = _cancelAllRequested;
      _activeTaskId = null;
      _processing = false;
      _cancelAllRequested = false;
      if (_platform.isInBackground && !wasCancelled && savedCount > 0) {
        await _platform.finishNotification('压缩完成');
      } else {
        await _platform.stopNotification();
      }
      _notify();
      // 收尾期间新加入的任务继续处理。
      if (_tasks.any((t) => t.status == QueueItemStatus.waiting)) {
        unawaited(_runLoop());
      } else if (!wasCancelled) {
        // 整批压缩结束：自动清理 conversions 缓存目录里的临时输出与残留，
        // 并删除批量选择时复制进 cache/<uuid>/ 的源视频副本，
        // 用户不需要再手动去设置里点「清理缓存」。
        await _cleanupConversionsCache();
        await _cleanupSourceCaches();
      }
    }
  }

  /// 清理转换缓存目录中的临时输出与残留任务目录。
  Future<void> _cleanupConversionsCache() async {
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory('${tmp.path}/conversions');
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        try {
          if (entity is Directory) {
            await entity.delete(recursive: true);
          } else {
            await entity.delete();
          }
        } catch (_) {}
      }
      AppLogService.log('队列', '批次完成，已自动清理转换缓存');
    } catch (_) {}
  }

  /// 删除批量任务对应的源缓存副本（cache/<uuid>/ 整个目录），
  /// 只清理在临时目录下、非 conversions 目录的子目录，避免误删。
  Future<void> _cleanupSourceCaches() async {
    try {
      final tmp = await getTemporaryDirectory();
      final root = tmp.path;
      var freed = 0;
      for (final task in _tasks) {
        if (task.status != QueueItemStatus.saved) continue;
        for (final path in task.cacheCleanupPaths) {
          try {
            final file = File(path);
            final dir = file.parent;
            if (dir.parent.path != root) continue;
            if (dir.path.endsWith('/conversions')) continue;
            if (!await dir.exists()) continue;
            await for (final e in dir.list(recursive: true, followLinks: false)) {
              if (e is File) {
                try { freed += await e.length(); } catch (_) {}
              }
            }
            await dir.delete(recursive: true);
          } catch (_) {}
        }
      }
      if (freed > 0) {
        AppLogService.log('队列', '批次完成，已自动清理源视频缓存 ${(freed / 1048576).toStringAsFixed(1)} MB');
      }
    } catch (_) {}
  }

  Future<QueueItemStatus> _runOne(QueueTask task, String? baseDir) async {
    final watch = Stopwatch()..start();
    String? jobDir;
    String? outputPath;
    try {
      final effectiveBase = baseDir ?? Directory.systemTemp.path;
      jobDir = '$effectiveBase/queue_${task.id}';
      await Directory(jobDir).create(recursive: true);
      final job = await task.jobFactory(jobDir);
      if (job == null) {
        AppLogService.log('队列', '${task.label}：无可处理音轨/内容，已跳过');
        return QueueItemStatus.skipped;
      }
      outputPath = job.outputPath;
      task.outputSizeBytes = 0;
      task.usedHardware = job.fallbackCommand != null &&
          job.command.contains('_mediacodec');

      // 压缩前解析源文件大小，完成后用于判断输出是否反而变大。
      if (task.sourceSizeBytes == null &&
          task.sourcePath != null &&
          task.sourcePath!.isNotEmpty) {
        try {
          final size = await _sourceSizeResolver(task.sourcePath!);
          if (size != null && size > 0) task.sourceSizeBytes = size;
        } catch (_) {}
      }

      AppLogService.log(
        '队列',
        '开始任务：${task.label}\n命令: ${job.command}',
      );
      await _platform.startNotification(task.label);
      var result = await _runFfmpeg(task, job.command, job.totalDurationMs);

      if (result.outcome == FfmpegOutcome.failed &&
          job.fallbackCommand != null &&
          !_skipCurrentRequested &&
          !_cancelAllRequested) {
        task.usingFallbackSoftware = true;
        _notify();
        AppLogService.warn(
          '队列',
          '${task.label} 硬件编码失败，回退软件编码重试。\n失败原因摘要:\n${AppLogService.tailOf(result.log, 4000)}',
        );
        await _deleteFile(job.outputPath);
        task.progress = 0;
        task.speed = 0;
        task.outputSizeBytes = 0;
        _notify();
        result = await _runFfmpeg(task, job.fallbackCommand!, job.totalDurationMs);
      }

      final elapsed = watch.elapsedMilliseconds / 1000.0;
      if (result.outcome == FfmpegOutcome.cancelled || _skipCurrentRequested || _cancelAllRequested) {
        await _deleteFile(job.outputPath);
        return QueueItemStatus.skipped;
      }
      if (result.outcome == FfmpegOutcome.failed) {
        task.errorSummary = AppLogService.tailOf(result.log, 1500);
        AppLogService.error(
          '队列',
          '${task.label} 失败:\n${AppLogService.tailOf(result.log, 12000)}',
        );
        await _deleteFile(job.outputPath);
        return QueueItemStatus.failed;
      }

      task.progress = 1.0;
      task.savedFileName = job.defaultFileName;
      // 记录实际输出大小；若比源文件还大（压缩后反而变大），标记出来。
      var outputBytes = task.outputSizeBytes;
      try {
        final outFile = File(job.outputPath);
        if (await outFile.exists()) outputBytes = await outFile.length();
      } catch (_) {}
      task.savedSizeBytes = outputBytes;
      final srcBytes = task.sourceSizeBytes;
      task.largerThanSource =
          srcBytes != null && srcBytes > 0 && outputBytes > srcBytes;
      _notify();
      try {
        if (job.isAudioOutput) {
          if (task.audioFolder != null && task.audioFolder!.isNotEmpty) {
            await _platform.saveToFolder(
              folder: task.audioFolder!,
              path: job.outputPath,
              displayName: job.defaultFileName,
              mimeType: BatchPlanner.audioMimeType(job.defaultFileName),
            );
          } else {
            await _audioSaver(job.outputPath, job.defaultFileName);
          }
        } else {
          await _platform.saveVideo(job.outputPath, displayName: job.defaultFileName);
        }
      } catch (e) {
        task.errorSummary = '保存失败：$e';
        AppLogService.error('队列', '${task.label} 保存输出文件失败：$e');
        return QueueItemStatus.failed;
      }

      AppLogService.log(
        '队列',
        '${task.label} 完成：用时 ${elapsed.toStringAsFixed(1)}s，'
            '编码器=${task.usingFallbackSoftware ? '软件回退' : (task.usedHardware ? '硬件' : '软件')}，'
            '文件=${job.defaultFileName}，'
            '大小=${_mb(outputBytes)}'
            '${srcBytes != null && srcBytes > 0 ? '（原 ${_mb(srcBytes)}${task.largerThanSource ? '，比原文件大' : ''}）' : ''}',
      );
      // 已保存到目标目录，删除缓存临时文件避免占满存储。
      await _deleteFile(job.outputPath);
      return QueueItemStatus.saved;
    } catch (e) {
      task.errorSummary = '$e';
      AppLogService.error('队列', '${task.label} 异常：$e');
      if (outputPath != null) await _deleteFile(outputPath);
      return QueueItemStatus.failed;
    } finally {
      if (jobDir != null) {
        try {
          await Directory(jobDir).delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  static String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

  Future<FfmpegRunResult> _runFfmpeg(QueueTask task, String command, double totalDurationMs) {
    return _platform.run(command, (timeMs, speed, sizeBytes) {
      if (_cancelAllRequested || _skipCurrentRequested) return;
      if (timeMs > 0 && totalDurationMs > 0) {
        final p = (timeMs / totalDurationMs).clamp(0.0, 1.0);
        if (p > task.progress) task.progress = p;
      }
      task.speed = speed;
      task.outputSizeBytes = sizeBytes;
      _notify();
      final percent = (task.progress * 100).round();
      unawaited(
        _platform.updateNotification(
          percent,
          '压缩中 $percent%${speed > 0 ? ' · ${speed.toStringAsFixed(1)}x' : ''}',
          task.label,
        ),
      );
    }).then((result) {
      if (result.outcome == FfmpegOutcome.success) {
        task.progress = 1.0;
      }
      return result;
    });
  }

  void _notify() {
    notifyListeners();
  }

  Future<void> _deleteFile(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
