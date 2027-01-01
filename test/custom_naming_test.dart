import 'package:flutter_test/flutter_test.dart';
import 'package:simple_video_converter/models/expert_settings.dart';
import 'package:simple_video_converter/models/quality_option.dart';
import 'package:simple_video_converter/models/video_metadata.dart';
import 'package:simple_video_converter/services/conversion_job_builder.dart';
import 'package:simple_video_converter/services/preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('sanitizeFileSuffix replaces illegal filename characters and trims dots/spaces', () {
    expect(PreferencesService.sanitizeFileSuffix('_成片/v2. '), '_成片_v2');
    expect(PreferencesService.sanitizeFileSuffix('a:b*c?"<>|d'), 'a_b_c_____d');
    expect(PreferencesService.sanitizeFileSuffix('  -ok  '), '  -ok');
  });

  test('applyNamingStrategy custom handles Chinese, no-underscore, symbol and empty suffix', () {
    expect(PreferencesService.applyNamingStrategy('旅行', 'custom', customSuffix: '_轻压'), '旅行_轻压');
    expect(PreferencesService.applyNamingStrategy('旅行', 'custom', customSuffix: '成片'), '旅行成片');
    expect(PreferencesService.applyNamingStrategy('旅行', 'custom', customSuffix: '-v2'), '旅行-v2');
    expect(PreferencesService.applyNamingStrategy('旅行', 'custom', customSuffix: ''), '旅行');
    expect(PreferencesService.applyNamingStrategy('clip', 'timestamp', timestampMs: 42), 'clip_42');
  });

  test('custom suffix persists in SharedPreferences', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await PreferencesService.getCustomFileSuffix(), '_custom');
    await PreferencesService.setCustomFileSuffix('_我的后缀');
    expect(await PreferencesService.getCustomFileSuffix(), '_我的后缀');
  });

  test('ConversionJobBuilder uses custom suffix for defaultFileName and output path stays valid', () {
    const meta = VideoMetadata(durationMs: 10000, width: 1920, height: 1080);
    final job = ConversionJobBuilder.build(
      metadata: meta,
      expertMode: false,
      expert: const ExpertSettings(),
      normal: NormalConversionSettings(
        quality: qualityOptions[9],
        videoCodec: 'h264',
        muted: false,
        audioOnly: false,
      ),
      input: '"in.mp4"',
      outputDir: '/out',
      baseName: 'clip',
      convertedPrefix: 'converted_',
      startSec: 0,
      endSec: 10,
      timestampMs: 123,
      namingStrategy: 'custom',
      customSuffix: '-剪辑成片',
    );
    expect(job.defaultFileName, 'clip-剪辑成片.mp4');
    expect(job.command, endsWith('-y "${job.outputPath}"'));
  });
}
