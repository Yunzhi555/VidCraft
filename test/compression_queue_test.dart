// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_video_converter/l10n/app_localizations.dart';
import 'package:simple_video_converter/models/batch_video.dart';
import 'package:simple_video_converter/models/video_metadata.dart';
import 'package:simple_video_converter/screens/batch_config_screen.dart';
import 'package:simple_video_converter/screens/compression_queue_screen.dart';
import 'package:simple_video_converter/services/batch_conversion_controller.dart';
import 'package:simple_video_converter/services/compression_queue_service.dart';
import 'package:simple_video_converter/services/conversion_job_builder.dart';

import 'support/fake_batch_platform.dart';

const _meta = VideoMetadata(durationMs: 10000, width: 3840, height: 2160, audioCodec: 'aac', audioChannels: 2);

QueueTask makeTask(CompressionQueueService service, String label, {bool hw = false}) {
  return QueueTask(
    id: service.nextTaskId(),
    label: label,
    durationMs: _meta.durationMs,
    jobFactory: (dir) async => ConversionJob(
      command: hw ? '-i "in.mp4" -c:v h264_mediacodec -y "$dir/out.mp4"' : '-i "in.mp4" -c:v libx264 -y "$dir/out.mp4"',
      fallbackCommand: hw ? '-i "in.mp4" -c:v libx264 -y "$dir/out.mp4"' : null,
      outputPath: '$dir/out.mp4',
      totalDurationMs: _meta.durationMs.toDouble(),
      defaultFileName: '$label.mp4',
    ),
  );
}

Future<void> flush([int rounds = 30]) async {
  for (var i = 0; i < rounds; i++) {
    await pumpEventQueue();
  }
}

Future<void> waitForCondition(bool Function() condition, [int maxRounds = 300]) async {
  for (var i = 0; i < maxRounds; i++) {
    if (condition()) return;
    await pumpEventQueue();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CompressionQueueService', () {
    test('serializes tasks and queues tasks added while one is running', () async {
      final platform = FakeBatchPlatform();
      final service = CompressionQueueService.forTest(platform: platform);

      await service.enqueueAll([makeTask(service, 'a'), makeTask(service, 'b')]);
      await waitForCondition(() => platform.isRunning);
      expect(service.activeTask?.label, 'a');
      expect(service.waitingCount, 1);

      // 上一条还在压缩时加入第三条：进入排队列表，不并发执行。
      await service.enqueueAll([makeTask(service, 'c')]);
      await flush(5);
      expect(platform.isRunning, isTrue);
      expect(service.waitingCount, 2);
      expect(platform.commands.length, 1);

      platform.stats?.call(5000, 2.0, 2048);
      expect(service.activeTask?.progress, closeTo(0.5, 0.001));
      expect(service.activeTask?.speed, 2.0);

      platform.finish(FfmpegOutcome.success);
      await waitForCondition(() => service.activeTask?.label == 'b' && platform.isRunning);
      expect(service.savedCount, 1);
      expect(platform.savedVideos.length, 1);

      platform.finish(FfmpegOutcome.success);
      await waitForCondition(() => service.activeTask?.label == 'c' && platform.isRunning);
      platform.finish(FfmpegOutcome.success);
      await waitForCondition(() => !service.isProcessing);
      expect(service.savedCount, 3);
      expect(service.failedCount, 0);
    });

    test('falls back to software once when hardware encoding fails, keeps queue alive on failure', () async {
      final platform = FakeBatchPlatform();
      final service = CompressionQueueService.forTest(platform: platform);

      await service.enqueueAll([
        makeTask(service, 'hw', hw: true),
        makeTask(service, 'next'),
      ]);
      await waitForCondition(() => platform.commands.length == 1);
      expect(platform.commands.first, contains('h264_mediacodec'));

      platform.finish(FfmpegOutcome.failed);
      await waitForCondition(() => platform.commands.length == 2);
      expect(platform.commands.last, contains('libx264'));
      expect(service.activeTask?.usingFallbackSoftware, isTrue);

      platform.finish(FfmpegOutcome.success);
      await waitForCondition(() => platform.commands.length == 3);
      expect(service.activeTask?.label, 'next');

      platform.finish(FfmpegOutcome.failed);
      await waitForCondition(() => !service.isProcessing);
      expect(service.savedCount, 1);
      expect(service.failedCount, 1);
    });

    test('skipCurrent skips only running task, cancelAll stops remaining', () async {
      final platform = FakeBatchPlatform();
      final service = CompressionQueueService.forTest(platform: platform);

      await service.enqueueAll([makeTask(service, 'a'), makeTask(service, 'b'), makeTask(service, 'c')]);
      await waitForCondition(() => platform.commands.isNotEmpty);

      service.skipCurrent();
      await waitForCondition(() => service.activeTask?.label == 'b' && platform.isRunning);
      expect(service.tasks[0].status, QueueItemStatus.skipped);

      service.cancelAll();
      await waitForCondition(() => !service.isProcessing);
      expect(service.tasks[1].status, QueueItemStatus.skipped);
      expect(service.tasks[2].status, QueueItemStatus.skipped);
    });
  });

  group('Queue UI and Batch config', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    Widget wrap(Widget home) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

    testWidgets('CompressionQueueScreen shows active video name and queue', (tester) async {
      late CompressionQueueService service;
      await tester.runAsync(() async {
        final platform = FakeBatchPlatform();
        service = CompressionQueueService.forTest(platform: platform);
        await service.enqueueAll([makeTask(service, '旅行视频.mp4'), makeTask(service, '第二个视频.mp4')]);
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpWidget(wrap(CompressionQueueScreen(service: service)));
      await tester.pump();
      expect(find.byKey(const ValueKey('queue_active_name')), findsOneWidget);
      expect(find.text('旅行视频.mp4'), findsWidgets);
      expect(find.text('第二个视频.mp4'), findsOneWidget);
      expect(find.text('排队中'), findsOneWidget);
      expect(find.byKey(const ValueKey('queue_stop_all')), findsOneWidget);
    });

    testWidgets('BatchConfigScreen configures and enqueues into CompressionQueueService', (tester) async {
      late CompressionQueueService service;
      final platform = FakeBatchPlatform();
      service = CompressionQueueService.forTest(platform: platform);
      final videos = [
        const BatchVideo(source: '/cache/a.mp4', displayName: '第一集.mp4', metadata: _meta),
        const BatchVideo(source: '/cache/b.mp4', displayName: '第二集.mp4', metadata: _meta),
      ];

      await tester.pumpWidget(wrap(BatchConfigScreen(initialVideos: videos, queueService: service)));
      await tester.pumpAndSettle();
      expect(find.text('第一集.mp4'), findsOneWidget);
      expect(find.text('第二集.mp4'), findsOneWidget);
      expect(find.text('批量压缩配置'), findsOneWidget);
      expect(find.byKey(const ValueKey('batch_config_start')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('batch_config_start')));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(service.tasks.length, 2);
      expect(service.tasks.first.status, QueueItemStatus.running);
      expect(service.tasks.last.status, QueueItemStatus.waiting);
      expect(find.text('第一集.mp4'), findsWidgets);
    });
  });
}
