// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_video_converter/models/expert_settings.dart';
import 'package:simple_video_converter/models/quality_option.dart';
import 'package:simple_video_converter/models/video_metadata.dart';
import 'package:simple_video_converter/screens/logs_screen.dart';
import 'package:simple_video_converter/services/app_log_service.dart';
import 'package:simple_video_converter/services/conversion_job_builder.dart';
import 'package:simple_video_converter/services/ffmpeg_codec_options.dart';

const _meta4k = VideoMetadata(
  durationMs: 351000,
  width: 3840,
  height: 2160,
  audioChannels: 2,
  audioCodec: 'aac',
  videoCodec: 'hevc',
);

ConversionJob _normalJob({
  String codec = 'h264',
  bool hardware = true,
  String? fallbackInput = '"/fallback/saf.mp4"',
  VideoMetadata meta = _meta4k,
  int shortSide = 720,
  String speedPreset = 'veryfast',
}) {
  return ConversionJobBuilder.build(
    metadata: meta,
    expertMode: false,
    expert: const ExpertSettings(),
    normal: NormalConversionSettings(
      quality: normalQualityOptions[1], // CRF 23
      videoCodec: codec,
      targetShortSide: shortSide,
      hardwareEncoder: hardware,
    ),
    input: '"/in/saf.mp4"',
    fallbackInput: fallbackInput,
    outputDir: '/cache/out',
    baseName: 'clip',
    convertedPrefix: 'converted_',
    startSec: 0,
    endSec: 351,
    timestampMs: 1000,
    speedPreset: speedPreset,
  );
}

void main() {
  group('Normal mode hardware encoding', () {
    test('normalHardwareBitrateKbps scales with resolution, quality and codec', () {
      final h264_720 = FfmpegCodecOptions.normalHardwareBitrateKbps(
        outputShortSide: 720,
        crf: 23,
        isH265: false,
      );
      expect(h264_720, 5000);
      final h265_720 = FfmpegCodecOptions.normalHardwareBitrateKbps(
        outputShortSide: 720,
        crf: 23,
        isH265: true,
      );
      expect(h265_720, closeTo(3100, 5));
      final high = FfmpegCodecOptions.normalHardwareBitrateKbps(
        outputShortSide: 720,
        crf: 18,
        isH265: false,
      );
      final low = FfmpegCodecOptions.normalHardwareBitrateKbps(
        outputShortSide: 720,
        crf: 32,
        isH265: false,
      );
      expect(high, greaterThan(h264_720));
      expect(low, lessThan(h264_720));
      // 4K 输出不应把 1080p 档位算错；outputShortSide=0 有兜底。
      expect(
        FfmpegCodecOptions.normalHardwareBitrateKbps(
          outputShortSide: 0,
          crf: 23,
          isH265: false,
        ),
        8500,
      );
    });

    test('H.264 SDR 4K -> 720p uses h264_mediacodec with bitrate and software fallback', () {
      final job = _normalJob(codec: 'h264', hardware: true);
      expect(job.command, contains('-c:v h264_mediacodec'));
      expect(job.command, contains('-b:v 5000k'));
      expect(job.command, isNot(contains('-crf')));
      expect(job.command, contains('-flags:v -global_header'));
      expect(job.command, contains('scale='));
      expect(job.command, contains('-c:a copy'));
      expect(job.command, isNot(contains('-preset')));

      expect(job.fallbackCommand, isNotNull);
      expect(job.fallbackCommand, contains('"/fallback/saf.mp4"'));
      expect(job.fallbackCommand, contains('-c:v libx264'));
      expect(job.fallbackCommand, contains('-crf 23'));
      expect(job.fallbackCommand, contains('-preset veryfast'));
    });

    test('H.265 normal uses hevc_mediacodec and fallback to libx265', () {
      final job = _normalJob(codec: 'h265', hardware: true);
      expect(job.command, contains('-c:v hevc_mediacodec'));
      expect(job.command, contains('-tag:v hvc1'));
      expect(job.fallbackCommand, contains('-c:v libx265'));
    });

    test('hardware off, HDR source or missing fallbackInput disables or omits hw path', () {
      expect(_normalJob(hardware: false).command, contains('-c:v libx264'));
      expect(_normalJob(hardware: false).fallbackCommand, isNull);

      const hdrMeta = VideoMetadata(
        durationMs: 10000,
        width: 3840,
        height: 2160,
        audioChannels: 2,
        hdrTransfer: 'smpte2084',
      );
      expect(_normalJob(codec: 'h265', meta: hdrMeta).command, contains('libx265'));
      expect(_normalJob(codec: 'h265', meta: hdrMeta).fallbackCommand, isNull);

      expect(_normalJob(fallbackInput: null).fallbackCommand, isNull);
    });

    test('usesHardwareEncoder reports normal hardware jobs', () {
      const normalHw = NormalConversionSettings(
        quality: QualityOption('Standard', 0, 23, 4000000),
        videoCodec: 'h264',
        hardwareEncoder: true,
      );
      expect(
        ConversionJobBuilder.usesHardwareEncoder(
          expertMode: false,
          expert: const ExpertSettings(),
          metadata: _meta4k,
          normal: normalHw,
        ),
        isTrue,
      );
      expect(
        ConversionJobBuilder.usesHardwareEncoder(
          expertMode: false,
          expert: const ExpertSettings(),
          metadata: _meta4k,
        ),
        isFalse,
      );
    });
  });

  group('AppLogService and LogsScreen', () {
    setUp(() {
      AppLogService.resetForTest();
    });

    test('records entries, builds header, exports TXT and clears', () async {
      AppLogService.log('测试', '第一条命令 h264_mediacodec');
      AppLogService.error('测试', '模拟错误信息');
      final text = await AppLogService.readAll();
      expect(text, contains('h264_mediacodec'));
      expect(text, contains('[ERROR]'));
      expect(AppLogService.tailOf('abcdefghij', 4), '……\nghij');

      final header = await AppLogService.buildHeader();
      expect(header, contains('VidCraft'));

      final exported = await AppLogService.exportTxt();
      expect(exported.savedUri, isNotEmpty);
      expect(await File(exported.savedUri).exists(), isTrue);
      final savedContent = await File(exported.savedUri).readAsString();
      expect(savedContent, contains('模拟错误信息'));

      await AppLogService.clear();
      expect(AppLogService.entryCount, 0);
    });

    testWidgets('LogsScreen renders logs and copy button', (tester) async {
      AppLogService.resetForTest();
      AppLogService.log('测试', 'command: -c:v h264_mediacodec');
      // 日志读取涉及真实文件 IO，需要在真实事件循环中驱动首帧与加载。
      await tester.runAsync(() async {
        await tester.pumpWidget(const MaterialApp(home: LogsScreen()));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Logs'), findsOneWidget);
      expect(find.textContaining('h264_mediacodec'), findsWidgets);
      expect(find.text('Copy Logs'), findsOneWidget);
      expect(find.text('Export TXT'), findsOneWidget);
    });
  });
}
