// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_video_converter/l10n/app_localizations.dart';
import 'package:simple_video_converter/models/quality_option.dart';
import 'package:simple_video_converter/services/resolution_presets.dart';
import 'package:simple_video_converter/widgets/quality_selector.dart';
import 'package:simple_video_converter/widgets/resolution_selector.dart';

Widget _wrap(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
  locale: locale,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets('QualitySelector offers pure quality tiers without resolutions', (
    tester,
  ) async {
    int? picked;
    await tester.pumpWidget(
      _wrap(
        QualitySelector(
          selectedIndex: 1,
          isConverting: false,
          onChanged: (v) => picked = v,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final menu = tester.widget<DropdownMenu<int>>(
      find.byType(DropdownMenu<int>),
    );
    expect(menu.dropdownMenuEntries, hasLength(4));
    final labels = menu.dropdownMenuEntries.map((e) => e.label).join(' ');
    expect(labels, isNot(contains('720p')));
    expect(labels, contains('CRF 23'));
    expect(normalQualityOptions[1].crf, 23);

    await tester.tap(find.byType(DropdownMenu<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'High quality (CRF 18)'));
    await tester.pumpAndSettle();
    expect(picked, 0);
  });

  testWidgets('ResolutionSelector mirrors the reference ladder with Custom', (
    tester,
  ) async {
    int? picked;
    await tester.pumpWidget(
      _wrap(
        StatefulBuilder(
          builder: (context, setState) => ResolutionSelector(
            label: 'Resolution',
            value: picked ?? 0,
            sourceWidth: 1280,
            sourceHeight: 720,
            onSelected: (v) => setState(() => picked = v),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Original (1280×720)'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('resolution_selector_menu')),
    );
    await tester.pumpAndSettle();

    for (final label in [
      'Original (1280×720)',
      '1080p (1920×1080)',
      '720p (1280×720)',
      '540p (960×540)',
      '480p (852×480)',
      '360p (640×360)',
      '240p (426×240)',
      'Custom',
    ]) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    expect(find.byType(PopupMenuDivider), findsOneWidget);
    expect(kResolutionShortSides, [1080, 720, 540, 480, 360, 240]);

    await tester.tap(
      find.widgetWithText(PopupMenuItem<int>, '720p (1280×720)'),
    );
    await tester.pumpAndSettle();
    expect(picked, 720);
    expect(find.text('720p (1280×720)'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('resolution_selector_menu')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<int>, 'Custom'));
    await tester.pumpAndSettle();
    expect(picked, kCustomResolutionValue);
  });

  testWidgets('ResolutionSelector localizes Original and Custom in Chinese', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        ResolutionSelector(
          label: '分辨率',
          value: 0,
          sourceWidth: 1920,
          sourceHeight: 1080,
          onSelected: (_) {},
        ),
        locale: const Locale('zh'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('原始 (1920×1080)'), findsOneWidget);
  });
}
