// Copyright (C) 2026 Androho Software info@androho.com
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../models/quality_option.dart';
import '../services/l10n_x.dart';

/// 普通模式的画质档位（只调清晰度/码率，不再混入分辨率）。
List<String> qualityTierLabels(BuildContext context) => [
  tr(context, '高画质 (CRF 18)', 'High quality (CRF 18)'),
  tr(context, '标准画质 (CRF 23)', 'Balanced (CRF 23)'),
  tr(context, '低画质 · 省空间 (CRF 27)', 'Smaller file (CRF 27)'),
  tr(context, '极低画质 · 最小体积 (CRF 32)', 'Minimum size (CRF 32)'),
];

class QualitySelector extends StatelessWidget {
  final int selectedIndex;
  final bool isConverting;
  final ValueChanged<int> onChanged;
  final int? videoShortSide;

  const QualitySelector({
    super.key,
    required this.selectedIndex,
    required this.isConverting,
    required this.onChanged,
    this.videoShortSide,
  });

  void _showQualityInfo(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.qualityLabel),
        content: Text(
          tr(
            context,
            '画质通过 CRF 控制：数值越小画质越接近原片、文件越大；数值越大体积越小。分辨率请在上方的“分辨率”下拉框中单独选择。',
            'Quality uses CRF: lower values keep more detail and produce larger files, higher values shrink the file. Choose the resolution separately in the Resolution dropdown above.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.ok)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final labels = qualityTierLabels(context);
    final safeIndex = selectedIndex >= 0 && selectedIndex < labels.length
        ? selectedIndex
        : 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              l.qualityLabel,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              icon: Icon(
                Icons.info_outline,
                size: 18,
                color: Theme.of(context).colorScheme.outline,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: l.qualityLabel,
              onPressed: () => _showQualityInfo(context),
            ),
          ],
        ),
        const SizedBox(height: 4),
        DropdownMenu<int>(
          key: ValueKey('quality_tier_$safeIndex'),
          expandedInsets: EdgeInsets.zero,
          menuHeight: 300,
          enabled: !isConverting,
          requestFocusOnTap: false,
          inputDecorationTheme: InputDecorationTheme(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
          ),
          menuStyle: MenuStyle(
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          initialSelection: safeIndex,
          label: Text(l.qualityLabel),
          dropdownMenuEntries: [
            for (int i = 0; i < normalQualityOptions.length; i++)
              DropdownMenuEntry<int>(value: i, label: labels[i]),
          ],
          onSelected: (val) {
            if (val != null) onChanged(val);
          },
        ),
      ],
    );
  }
}
