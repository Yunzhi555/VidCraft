import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_video_converter/models/expert_settings.dart';
import 'package:simple_video_converter/models/video_metadata.dart';
import 'package:simple_video_converter/models/quality_option.dart';
import 'package:simple_video_converter/services/conversion_job_builder.dart';
import 'package:simple_video_converter/services/preferences_service.dart';

const _meta4k = VideoMetadata(
  durationMs: 311309,
  width: 3840,
  height: 2160,
  audioChannels: 2,
  audioCodec: 'aac',
  videoCodec: 'hevc',
);

ConversionJob _expertJob({
  required ExpertSettings settings,
  required bool globalHardware,
  String? fallbackInput = '"/in/saf2.mp4"',
  String speedPreset = 'medium',
}) {
  return ConversionJobBuilder.build(
    metadata: _meta4k,
    expertMode: true,
    expert: settings,
    normal: NormalConversionSettings(quality: normalQualityOptions[1], videoCodec: 'h264'),
    input: '"/in/saf1.mp4"',
    fallbackInput: fallbackInput,
    outputDir: '/cache/conversions',
    baseName: 'VID_20261231',
    convertedPrefix: 'converted_',
    startSec: 0,
    endSec: 311.309,
    timestampMs: 12345,
    speedPreset: speedPreset,
    stripMetadata: true,
    globalHardwareAcceleration: globalHardware,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Expert mode with global hardware acceleration', () {
    test('crf 24 + preset medium software expert switches to hevc_mediacodec with fallback', () {
      const expert = ExpertSettings(
        videoCodec: 'h265',
        container: 'mp4',
        crf: 24,
        bitrateMode: 'crf',
        hardwareEncoder: false,
        resolutionPreset: ExpertSettings.customResolution,
        width: 1280,
        height: 720,
        copyAudio: true,
      );
      final job = _expertJob(settings: expert, globalHardware: true);

      expect(job.command, contains('-c:v hevc_mediacodec'));
      expect(job.command, contains('-b:v '));
      expect(job.command, isNot(contains('-crf 24')));
      expect(job.command, isNot(contains('libx265')));
      expect(job.fallbackCommand, isNotNull);
      expect(job.fallbackCommand, contains('-c:v libx265'));
      expect(job.fallbackCommand, contains('-crf 24'));
      expect(job.fallbackCommand, contains('-preset veryfast'));
      expect(job.fallbackCommand, isNot(contains('medium')));
    });

    test('global hardware supports H.264 expert jobs too', () {
      const expert = ExpertSettings(
        videoCodec: 'h264',
        container: 'mp4',
        crf: 23,
        hardwareEncoder: false,
        resolutionPreset: ExpertSettings.customResolution,
        width: 1280,
        height: 720,
      );
      final job = _expertJob(settings: expert, globalHardware: true);
      expect(job.command, contains('-c:v h264_mediacodec'));
      expect(job.fallbackCommand, contains('-c:v libx264'));
      expect(job.fallbackCommand, contains('-preset veryfast'));
    });

    test('explicit expert bitrate mode uses chosen bitrate in hardware command', () {
      const expert = ExpertSettings(
        videoCodec: 'h265',
        container: 'mp4',
        bitrateMode: 'bitrate',
        targetBitrateKbps: 6000,
        hardwareEncoder: false,
        width: 1280,
        height: 720,
      );
      final job = _expertJob(settings: expert, globalHardware: true);
      expect(job.command, contains('-b:v 6000k'));
      expect(job.fallbackCommand, contains('-b:v 6000k'));
    });

    test('global hardware off keeps expert software behavior', () {
      const expert = ExpertSettings(
        videoCodec: 'h265',
        container: 'mp4',
        crf: 24,
        bitrateMode: 'crf',
        hardwareEncoder: false,
        width: 1280,
        height: 720,
      );
      final job = _expertJob(settings: expert, globalHardware: false);
      expect(job.command, contains('-c:v libx265'));
      expect(job.command, contains('-crf 24'));
      expect(job.command, contains('-preset medium'));
      expect(job.fallbackCommand, isNull);
      expect(
        ConversionJobBuilder.usesHardwareEncoder(
          expertMode: true,
          expert: expert,
          metadata: _meta4k,
          globalHardwareAcceleration: false,
        ),
        isFalse,
      );
    });

    test('legacy expert hardware flag is ignored when global switch is off', () {
      const expert = ExpertSettings(
        videoCodec: 'h265',
        container: 'mp4',
        crf: 24,
        bitrateMode: 'crf',
        hardwareEncoder: true,
        width: 1280,
        height: 720,
      );
      final job = _expertJob(settings: expert, globalHardware: false);
      expect(job.command, contains('-c:v libx265'));
      expect(job.command, isNot(contains('mediacodec')));
      expect(job.fallbackCommand, isNull);
      expect(
        ConversionJobBuilder.usesHardwareEncoder(
          expertMode: true,
          expert: expert,
          metadata: _meta4k,
          globalHardwareAcceleration: false,
        ),
        isFalse,
      );
    });

    test('getStartupExpertMode resets persisted expert mode once for upgrade', () async {
      SharedPreferences.setMockInitialValues({'expertMode': true});
      expect(await PreferencesService.getStartupExpertMode(), isFalse);
      // 第二次启动不再强制覆盖用户在本次版本里主动切回的专家模式。
      await PreferencesService.setExpertMode(true);
      expect(await PreferencesService.getStartupExpertMode(), isTrue);
    });
  });
}
