import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_video_converter/l10n/app_localizations.dart';
import 'package:simple_video_converter/models/expert_settings.dart';
import 'package:simple_video_converter/models/quality_option.dart';
import 'package:simple_video_converter/models/video_metadata.dart';
import 'package:simple_video_converter/screens/device_capabilities_screen.dart';
import 'package:simple_video_converter/screens/settings_screen.dart';
import 'package:simple_video_converter/services/conversion_job_builder.dart';
import 'package:simple_video_converter/services/preferences_service.dart';

Widget wrap(Widget child) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );

void main() {
  testWidgets('Fluxera SettingsScreen renders sections and persists switches', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(const SettingsScreen()));
    await tester.pumpAndSettle();

    expect(find.text('General & Appearance'), findsOneWidget);
    expect(find.text('Default Compression Preferences'), findsOneWidget);
    expect(find.text('Dynamic Color'), findsOneWidget);

    // Strip Metadata 默认开启
    expect(await PreferencesService.getStripMetadata(), isTrue);
    expect(await PreferencesService.getHardwareAcceleration(), isTrue);
    expect(await PreferencesService.getSpeedPreset(), 'veryfast');
  });

  testWidgets('DeviceCapabilitiesScreen shows summary and hardware encoders', (tester) async {
    const channel = MethodChannel('com.androho.simplevideoconverter/conversion_service');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getDeviceCapabilities') {
        return {
          'summary': {'h264': true, 'h265': true, 'av1': false},
          'encoders': [
            {
              'label': 'H.264 / AVC',
              'name': 'c2.qti.avc.encoder',
              'mime': 'video/avc',
              'hardware': true,
              'maxWidth': 8192,
              'maxHeight': 8192,
            },
          ],
        };
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(wrap(const DeviceCapabilitiesScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Hardware Encoders Summary'), findsOneWidget);
    expect(find.text('H.264 / AVC Hardware'), findsOneWidget);
    expect(find.text('Not Available'), findsOneWidget);
    expect(find.text('Detected Video Encoders (1)'), findsOneWidget);
    expect(find.text('c2.qti.avc.encoder'), findsWidgets);
  });

  test('ConversionJobBuilder optional stripMetadata, speedPreset and namingStrategy', () {
    const meta = VideoMetadata(durationMs: 10000, width: 1920, height: 1080);
    final base = ConversionJobBuilder.build(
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
    );
    expect(base.command, isNot(contains('-map_metadata -1')));
    expect(base.defaultFileName, 'converted_clip.mp4');

    final custom = ConversionJobBuilder.build(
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
      stripMetadata: true,
      speedPreset: 'slow',
      namingStrategy: 'converted',
    );
    expect(custom.command, contains('-map_metadata -1'));
    expect(custom.defaultFileName, 'clip_converted.mp4');
    if (custom.command.contains('-c:v libx264')) {
      expect(custom.command, contains('-preset slow'));
    }
  });
}
