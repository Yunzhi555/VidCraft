// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'l10n/app_localizations.dart';
import 'screens/converter_screen.dart';
import 'services/app_locale_resolver.dart';
import 'services/app_log_service.dart';
import 'services/preferences_service.dart';
import 'services/system_bars_service.dart';
import 'services/theme_controller.dart';
import 'theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ThemeController.load();
  await ThemeController.loadAppearanceExtras();
  SystemChrome.setSystemUIOverlayStyle(
    AppTheme.overlayStyleFor(ThemeController.resolvedBrightness),
  );
  SystemBarsService.start();

  // 完整 GPLv3 官方正文从 assets 读取（避免内联字符串缺失条款）。
  final licenseTextFuture = rootBundle.loadString('assets/LICENSE.txt');
  LicenseRegistry.addLicense(() async* {
    final body = await licenseTextFuture;
    yield LicenseEntryWithLineBreaks(const ['VidCraft / FFmpeg / libx264'], body);
  });

  runApp(const App());

  unawaited(() async {
    await AppLogService.init();
    final hw = await PreferencesService.getHardwareAcceleration();
    final codec = await PreferencesService.getVideoCodec();
    final preset = await PreferencesService.getSpeedPreset();
    AppLogService.log('启动', 'VidCraft 启动：硬件加速=${hw ? '开启' : '关闭'}，默认编码器=$codec，软编预设=$preset');
  }());

  // 会话历史上限加大，避免 FFmpegKit 默认 10 条历史把长任务的 session 挤出导致回调找不到 session。
  unawaited(
    FFmpegKitConfig.setSessionHistorySize(100).catchError((Object e) {
      debugPrint('FFmpegKit setSessionHistorySize failed: $e');
    }),
  );
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        return ListenableBuilder(
          listenable: Listenable.merge([
            ThemeController.mode,
            ThemeController.dynamicColor,
            ThemeController.localeCode,
          ]),
          builder: (context, _) {
            final useDyn = ThemeController.dynamicColor.value;
            final lightTheme = AppTheme.buildTheme(
              useDyn && lightDynamic != null
                  ? lightDynamic
                  : AppTheme.lightScheme,
            );
            final darkTheme = AppTheme.buildTheme(
              useDyn && darkDynamic != null ? darkDynamic : AppTheme.darkScheme,
            );
            final code = ThemeController.localeCode.value;
            final locale = code == null ? null : Locale(code);
            return MaterialApp(
              onGenerateTitle: (context) => trAppName(context),
              debugShowCheckedModeBanner: false,
              theme: lightTheme,
              darkTheme: darkTheme,
              themeMode: ThemeController.mode.value,
              locale: locale,
              builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
                value: AppTheme.overlayStyleFor(Theme.of(context).brightness),
                child: child ?? const SizedBox.shrink(),
              ),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              localeListResolutionCallback: locale != null
                  ? null
                  : AppLocaleResolver.resolve,
              home: const VideoConverterApp(),
            );
          },
        );
      },
    );
  }

  static String trAppName(BuildContext context) => Localizations.localeOf(context).languageCode == 'zh' ? '简视工坊' : 'VidCraft';
}
