// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_video_converter/l10n/app_localizations.dart';
import 'package:simple_video_converter/screens/compression_queue_screen.dart';
import 'package:simple_video_converter/services/batch_conversion_controller.dart';
import 'package:simple_video_converter/services/compression_queue_service.dart';
import 'package:simple_video_converter/services/conversion_job_builder.dart';

import 'support/fake_batch_platform.dart';

QueueTask _sizedTask(
  CompressionQueueService service,
  int outputBytes, {
  String label = 'big.mp4',
}) {
  return QueueTask(
    id: service.nextTaskId(),
    label: label,
    sourcePath: '/cache/$label',
    durationMs: 10000,
    jobFactory: (dir) async {
      File('$dir/out.mp4').writeAsBytesSync(List.filled(outputBytes, 0));
      return ConversionJob(
        command: '-i "in.mp4" -c:v libx264 -y "$dir/out.mp4"',
        fallbackCommand: null,
        outputPath: '$dir/out.mp4',
        totalDurationMs: 10000,
        defaultFileName: 'out.mp4',
      );
    },
  );
}

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await pumpEventQueue();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('output larger than source detection', () {
    test('flags task when output is larger than source', () async {
      final platform = FakeBatchPlatform();
      final service = CompressionQueueService.forTest(
        platform: platform,
        sourceSizeResolver: (_) async => 100,
      );

      await service.enqueueAll([_sizedTask(service, 250)]);
      await _waitFor(() => platform.isRunning);
      platform.finish(FfmpegOutcome.success);
      await _waitFor(() => !service.isProcessing);

      final task = service.tasks.single;
      expect(task.status, QueueItemStatus.saved);
      expect(task.sourceSizeBytes, 100);
      expect(task.savedSizeBytes, 250);
      expect(task.largerThanSource, isTrue);
    });

    test('does not flag task when output is smaller than source', () async {
      final platform = FakeBatchPlatform();
      final service = CompressionQueueService.forTest(
        platform: platform,
        sourceSizeResolver: (_) async => 500,
      );

      await service.enqueueAll([_sizedTask(service, 120)]);
      await _waitFor(() => platform.isRunning);
      platform.finish(FfmpegOutcome.success);
      await _waitFor(() => !service.isProcessing);

      final task = service.tasks.single;
      expect(task.status, QueueItemStatus.saved);
      expect(task.sourceSizeBytes, 500);
      expect(task.savedSizeBytes, 120);
      expect(task.largerThanSource, isFalse);
    });

    testWidgets('queue screen shows red X and summary hint when output grows', (tester) async {
      SharedPreferences.setMockInitialValues({});
      late CompressionQueueService service;
      late QueueTask task;
      await tester.runAsync(() async {
        final platform = FakeBatchPlatform();
        service = CompressionQueueService.forTest(
          platform: platform,
          sourceSizeResolver: (_) async => 100,
        );
        task = _sizedTask(service, 250);
        await service.enqueueAll([task]);
        await _waitFor(() => platform.isRunning);
        platform.finish(FfmpegOutcome.success);
        await _waitFor(() => !service.isProcessing);
      });

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: CompressionQueueScreen(service: service),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(ValueKey('queue_task_larger_icon_${task.id}')),
        findsOneWidget,
      );
      expect(find.text('比原文件大'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('queue_summary_larger_hint')),
        findsOneWidget,
      );
    });
  });
}
