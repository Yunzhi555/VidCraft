// Copyright (C) 2026 Androho Software info@androho.com
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../models/batch_video.dart';
import '../models/expert_settings.dart';
import 'app_log_service.dart';
import 'batch_planner.dart';
import 'conversion_job_builder.dart';
import 'conversion_service_manager.dart';
import 'ffmpeg_log.dart';
import 'gallery_service.dart';
import 'video_source.dart';

/// [noAudio]: bei „Nur Audio“ übersprungen, weil das Video keine Tonspur hat.
enum BatchItemStatus { waiting, running, saved, failed, skipped, noAudio }

enum FfmpegOutcome { success, cancelled, failed }

class FfmpegRunResult {
  final FfmpegOutcome outcome;
  final String log;

  const FfmpegRunResult(this.outcome, [this.log = '']);
}

/// Alles, was die Warteschlange von Plattform und FFmpegKit braucht. Eigene
/// Schnittstelle, damit sich die Ablauflogik ohne Gerät testen lässt.
abstract class BatchPlatform {
  /// Leerer Arbeitsordner für die Ausgaben.
  Future<String> prepareCacheDir();
  Future<String> inputArgument(String source);

  /// Führt einen Befehl aus. [onStats] erhält Zeit (ms), Tempo und Größe.
  Future<FfmpegRunResult> run(
    String command,
    void Function(int timeMs, double speed, int sizeBytes) onStats,
  );
  Future<void> cancel();
  Future<void> saveVideo(String path, {String? displayName});
  Future<void> saveToFolder({
    required String folder,
    required String path,
    required String displayName,
    required String mimeType,
  });
  Future<void> deleteDirectory(String path);
  void reportFailure(String reason, String log);
  bool get isInBackground;

  Future<void> startNotification(String title);
  Future<void> updateNotification(int percent, String text, String title);

  /// Ende des Batches im Hintergrund: Eine „Fertig“-Meldung bleibt stehen.
  Future<void> finishNotification(String title);

  /// Ende im Vordergrund oder nach Abbruch: Meldung weg.
  Future<void> stopNotification();
}

/// Konvertiert eine Liste von Videos nacheinander mit denselben
/// Einstellungen und speichert jedes direkt nach dem Fertigwerden.
///
/// Lebt außerhalb des Widgets, das ihn anzeigt: Der Lauf darf nicht davon
/// abhängen, ob der Screen gerade gebaut ist.
///
/// * Nacheinander, nicht parallel: x264/x265 nutzen schon alle Kerne,
///   parallele Läufe kosten nur Speicher und Wärme.
/// * Jeder Auftrag bekommt einen eigenen Befehl aus seinen eigenen Metadaten
///   (`ConversionJobBuilder`), die Expert-Maße werden pro Video aufgelöst.
/// * Speichern sofort, unabhängig von Auto-Save: Sonst stünden alle fertigen
///   Videos im Cache, und der Speicher reichte ggf. nur für die Hälfte.
///   Videos gehen in die Galerie, Audio in [audioFolder].
/// * Ein Fehler betrifft nur sein Video, der Batch läuft weiter. Der
///   Hardware-Encoder fällt pro Video einmal auf libx265 zurück.
class BatchConversionController extends ChangeNotifier {
  final List<BatchVideo> videos;
  final bool expertMode;
  final ExpertSettings expert;
  final NormalConversionSettings normal;
  final String convertedPrefix;

  /// Baum-URI für Audio-Ausgaben (`GalleryService.pickOutputFolder`).
  final String? audioFolder;
  final bool stripMetadata;
  final bool hardwareAcceleration;
  final String speedPreset;
  final String? namingStrategy;
  final String customSuffix;
  final BatchPlatform _platform;

  late final List<BatchItemStatus> statuses = List.filled(
    videos.length,
    BatchItemStatus.waiting,
  );

  BatchConversionController({
    required this.videos,
    required this.expertMode,
    required this.expert,
    required this.normal,
    required this.convertedPrefix,
    this.audioFolder,
    this.stripMetadata = true,
    this.hardwareAcceleration = false,
    this.speedPreset = 'medium',
    this.namingStrategy,
    this.customSuffix = '_custom',
    BatchPlatform? platform,
  }) : _platform = platform ?? DefaultBatchPlatform();

  int _currentIndex = -1;
  double _currentProgress = 0;
  double _speed = 0;
  bool _started = false;
  bool _finished = false;
  bool _cancelled = false;
  bool _skipRequested = false;
  bool _disposed = false;

  /// Index des laufenden Videos, -1 vor dem Start.
  int get currentIndex => _currentIndex;
  double get currentProgress => _currentProgress;
  double get speed => _speed;
  bool get isFinished => _finished;
  bool get isCancelled => _cancelled;

  /// Nur Audio: Dann gibt es nichts in der Galerie zu öffnen.
  bool get producesAudio => BatchPlanner.producesAudio(
    expertMode: expertMode,
    expert: expert,
    normal: normal,
  );

  int get savedCount => _count(BatchItemStatus.saved);
  int get failedCount => _count(BatchItemStatus.failed);

  int _count(BatchItemStatus status) =>
      statuses.where((s) => s == status).length;

  /// Fortschritt über alle Videos, nach Dauer gewichtet. Abgeschlossene
  /// Videos zählen voll, egal ob gespeichert, fehlgeschlagen oder übersprungen.
  double get overallProgress {
    final total = BatchPlanner.totalDurationMs(videos);
    if (total <= 0) return 0;
    var done = 0.0;
    for (var i = 0; i < videos.length; i++) {
      final duration = videos[i].metadata.durationMs;
      if (statuses[i] == BatchItemStatus.running) {
        done += duration * _currentProgress;
      } else if (statuses[i] != BatchItemStatus.waiting) {
        done += duration;
      }
    }
    return (done / total).clamp(0.0, 1.0);
  }

  /// Papierkorb-Verweise der Originale, deren Ergebnis gespeichert ist. Nur
  /// diese dürfen über „Originale löschen“ weg.
  List<String> get savedTrashUris => [
    for (var i = 0; i < videos.length; i++)
      if (statuses[i] == BatchItemStatus.saved && videos[i].trashUri != null)
        videos[i].trashUri!,
  ];

  /// Startet den Lauf; das Future endet, wenn alle Videos durch sind.
  Future<void> run() async {
    if (_started) return;
    _started = true;
    AppLogService.log(
      '批量',
      '开始批量任务：共 ${videos.length} 项，expertMode=$expertMode，'
          'hardwareEncoder=${expertMode ? expert.hardwareEncoder : normal.hardwareEncoder}，speedPreset=$speedPreset',
    );
    final dir = await _platform.prepareCacheDir();
    await _platform.startNotification(videos.first.label);
    for (var i = 0; i < videos.length; i++) {
      if (_cancelled) {
        for (var j = i; j < videos.length; j++) {
          statuses[j] = BatchItemStatus.skipped;
        }
        break;
      }
      _currentIndex = i;
      _currentProgress = 0;
      _speed = 0;
      _skipRequested = false;
      statuses[i] = BatchItemStatus.running;
      _notify();
      statuses[i] = await _convert(i, dir);
      _notify();
    }
    _finished = true;
    _notify();
    // Nach einem Abbruch ist die Meldung schon weg (cancelAll). Ein zweites
    // Stoppen hier, womöglich erst nach dem langsamen Ende von FFmpeg, träfe
    // sonst den Service einer inzwischen neu gestarteten Konvertierung.
    if (_cancelled) return;
    if (_platform.isInBackground) {
      await _platform.finishNotification(videos.last.label);
    } else {
      await _platform.stopNotification();
    }
  }

  /// Bricht das laufende Video ab und macht mit dem nächsten weiter.
  void skipCurrent() {
    if (_finished || _currentIndex < 0) return;
    _skipRequested = true;
    unawaited(_platform.cancel());
  }

  /// Bricht den ganzen Batch ab. Bereits gespeicherte Videos bleiben.
  void cancelAll() {
    if (_finished || _cancelled) return;
    _cancelled = true;
    unawaited(_platform.cancel());
    unawaited(_platform.stopNotification());
  }

  Future<BatchItemStatus> _convert(int index, String dir) async {
    final video = videos[index];
    final meta = video.metadata;
    // Kein FFmpeg-Lauf und kein Crashlytics-Bericht: Das Scheitern stünde
    // fest („Output file does not contain any stream“).
    if (producesAudio && !meta.hasAudio) return BatchItemStatus.noAudio;
    final settings = expertMode
        ? ConversionJobBuilder.resolveExpertSettings(expert, meta)
        : expert;

    final String input;
    try {
      input = await _platform.inputArgument(video.source);
    } catch (_) {
      // Original inzwischen weg oder nicht mehr lesbar.
      return BatchItemStatus.failed;
    }
    String? fallbackInput;
    if (ConversionJobBuilder.usesHardwareEncoder(
      expertMode: expertMode,
      expert: settings,
      metadata: meta,
      normal: normal,
      globalHardwareAcceleration: hardwareAcceleration,
    )) {
      try {
        fallbackInput = await _platform.inputArgument(video.source);
      } catch (_) {}
    }

    // Eigener Unterordner pro Video: Zwei Originale gleichen Namens aus
    // verschiedenen Ordnern ergäben sonst dieselbe Ausgabedatei.
    final jobDir = '$dir/batch_$index';
    await Directory(jobDir).create(recursive: true);
    final job = ConversionJobBuilder.build(
      metadata: meta,
      expertMode: expertMode,
      expert: settings,
      normal: normal,
      input: input,
      fallbackInput: fallbackInput,
      outputDir: jobDir,
      baseName: video.baseName,
      convertedPrefix: convertedPrefix,
      startSec: 0,
      endSec: meta.durationMs / 1000.0,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      stripMetadata: stripMetadata,
      speedPreset: speedPreset,
      namingStrategy: namingStrategy,
      customSuffix: customSuffix,
      globalHardwareAcceleration: hardwareAcceleration,
    );

    AppLogService.log('批量', '[${index + 1}/${videos.length}] ${video.label}\n命令: ${job.command}');
    final itemWatch = Stopwatch()..start();
    try {
      var result = await _runJob(job, job.command, index);
      if (result.outcome == FfmpegOutcome.failed &&
          job.fallbackCommand != null &&
          !_cancelled &&
          !_skipRequested) {
        AppLogService.warn(
          '批量',
          '[${index + 1}] 硬编失败，回退软编。错误摘要:\n${AppLogService.tailOf(result.log, 4000)}',
        );
        _platform.reportFailure('FFmpeg hardware encoder failed', result.log);
        await _deleteOutput(job.outputPath);
        _currentProgress = 0;
        _notify();
        itemWatch
          ..reset()
          ..start();
        result = await _runJob(job, job.fallbackCommand!, index);
      }
      final elapsed = itemWatch.elapsedMilliseconds / 1000.0;
      switch (result.outcome) {
        case FfmpegOutcome.cancelled:
          AppLogService.warn('批量', '[${index + 1}] 已跳过/取消');
          return BatchItemStatus.skipped;
        case FfmpegOutcome.failed:
          // Ein Abbruch während des Laufs kann auch als Fehler enden.
          if (_cancelled || _skipRequested) {
            AppLogService.warn('批量', '[${index + 1}] 已取消');
            return BatchItemStatus.skipped;
          }
          AppLogService.error(
            '批量',
            '[${index + 1}] 失败:\n${AppLogService.tailOf(result.log, 12000)}',
          );
          _platform.reportFailure('FFmpeg conversion failed', result.log);
          return BatchItemStatus.failed;
        case FfmpegOutcome.success:
          AppLogService.log(
            '批量',
            '[${index + 1}] 编码完成，用时 ${elapsed.toStringAsFixed(1)}s，末次倍速 ${_speed.toStringAsFixed(2)}x',
          );
          break;
      }
      try {
        if (job.isAudioOutput) {
          await _platform.saveToFolder(
            folder: audioFolder!,
            path: job.outputPath,
            displayName: job.defaultFileName,
            mimeType: BatchPlanner.audioMimeType(job.defaultFileName),
          );
        } else {
          await _platform.saveVideo(job.outputPath, displayName: job.defaultFileName);
        }
      } catch (e) {
        AppLogService.error('批量', '[${index + 1}] 保存输出文件失败：$e');
        return BatchItemStatus.failed;
      }
      return BatchItemStatus.saved;
    } finally {
      await _platform.deleteDirectory(jobDir);
    }
  }

  Future<FfmpegRunResult> _runJob(ConversionJob job, String command, int i) =>
      _platform.run(command, (timeMs, speed, sizeBytes) {
        // Nach dem Abbruch keine Meldungen mehr: Sie könnten sonst schon die
        // Benachrichtigung einer neu gestarteten Konvertierung überschreiben.
        if (_cancelled) return;
        // time=N/A kommt als ungültiger Wert an und darf den Fortschritt
        // weder zurücksetzen noch zurückspringen lassen.
        if (timeMs > 0 && job.totalDurationMs > 0) {
          final p = (timeMs / job.totalDurationMs).clamp(0.0, 1.0);
          if (p > _currentProgress) _currentProgress = p;
        }
        _speed = speed;
        _notify();
        final percent = (overallProgress * 100).round();
        final speedText = speed > 0 ? ' · ${speed.toStringAsFixed(1)}×' : '';
        unawaited(
          _platform.updateNotification(
            percent,
            '${i + 1}/${videos.length}$speedText',
            videos[i].label,
          ),
        );
      });

  Future<void> _deleteOutput(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Echte Plattform: FFmpegKit, Galerie, Foreground-Service.
class DefaultBatchPlatform implements BatchPlatform {
  @override
  Future<String> prepareCacheDir() async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/conversions');
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (_) {}
    await dir.create(recursive: true);
    return dir.path;
  }

  @override
  Future<String> inputArgument(String source) =>
      VideoSource.ffmpegArgument(source);

  @override
  Future<FfmpegRunResult> run(
    String command,
    void Function(int timeMs, double speed, int sizeBytes) onStats,
  ) {
    final completer = Completer<FfmpegRunResult>();
    FFmpegKitConfig.enableStatisticsCallback(
      (stats) => onStats(stats.getTime(), stats.getSpeed(), stats.getSize()),
    );
    FFmpegKit.executeAsync(command, (session) async {
      FFmpegKitConfig.enableStatisticsCallback(null);
      final rc = await session.getReturnCode();
      if (ReturnCode.isSuccess(rc)) {
        completer.complete(const FfmpegRunResult(FfmpegOutcome.success));
      } else if (ReturnCode.isCancel(rc)) {
        completer.complete(const FfmpegRunResult(FfmpegOutcome.cancelled));
      } else {
        final log = await session.getLogsAsString();
        completer.complete(FfmpegRunResult(FfmpegOutcome.failed, log));
      }
    });
    return completer.future;
  }

  @override
  Future<void> cancel() => FFmpegKit.cancel();

  @override
  Future<void> saveVideo(String path, {String? displayName}) =>
      GalleryService.saveVideo(path, displayName: displayName);

  @override
  Future<void> saveToFolder({
    required String folder,
    required String path,
    required String displayName,
    required String mimeType,
  }) => GalleryService.saveToFolder(
    folder: folder,
    path: path,
    displayName: displayName,
    mimeType: mimeType,
  );

  @override
  Future<void> deleteDirectory(String path) async {
    try {
      await Directory(path).delete(recursive: true);
    } catch (_) {}
  }

  @override
  void reportFailure(String reason, String log) {
    // Nur der bereinigte Log, siehe FfmpegLog.sanitize.
    debugPrint('$reason (batch): ${FfmpegLog.sanitize(log)}');
  }

  @override
  bool get isInBackground =>
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;

  @override
  Future<void> startNotification(String title) =>
      ConversionServiceManager.startService(title);

  @override
  Future<void> updateNotification(int percent, String text, String title) =>
      ConversionServiceManager.updateProgress(percent, text, title: title);

  @override
  Future<void> finishNotification(String title) =>
      ConversionServiceManager.showCompletion(title);

  @override
  Future<void> stopNotification() => ConversionServiceManager.stopService();
}
