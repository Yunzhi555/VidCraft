// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/l10n_x.dart';
import '../services/resolution_presets.dart';
import '../theme/app_theme.dart';

/// 参考界面风格的分辨率下拉框：
/// 顶部原始分辨率 `Original (宽×高)`，中间 `1080p (1920×1080)` 等固定档位，
/// 分割线后接 `自定义 / Custom`。选中文字与箭头使用青蓝主题色。
class ResolutionSelector extends StatelessWidget {
  final String label;
  final int value; // 0 = 原始，>0 = 短边档位，-1 = 自定义
  final int? sourceWidth;
  final int? sourceHeight;
  final bool enabled;
  final ValueChanged<int> onSelected;
  final String? infoTitle;
  final String? infoContent;

  const ResolutionSelector({
    super.key,
    required this.label,
    required this.value,
    required this.onSelected,
    this.sourceWidth,
    this.sourceHeight,
    this.enabled = true,
    this.infoTitle,
    this.infoContent,
  });

  String _originalLabel(AppLocalizations l) {
    final w = sourceWidth;
    final h = sourceHeight;
    if (w != null && h != null && w > 0 && h > 0) {
      return '${l.resolutionOriginal} ($w×$h)';
    }
    return l.resolutionOriginal;
  }

  String _currentLabel(BuildContext context, AppLocalizations l) {
    if (value == 0) return _originalLabel(l);
    if (value == kCustomResolutionValue) {
      return tr(context, '自定义', 'Custom');
    }
    return resolutionPresetLabel(value);
  }

  Color _teal(ThemeData theme) => theme.brightness == Brightness.light
      ? AppTheme.sectionHeaderTeal
      : theme.colorScheme.primary;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final teal = _teal(theme);
    final isLight = theme.brightness == Brightness.light;
    final borderColor = isLight
        ? const Color(0xFF75777F)
        : theme.colorScheme.outline;

    TextStyle itemStyle(bool selected) => TextStyle(
      fontSize: 18,
      color: selected ? teal : theme.colorScheme.onSurface,
      fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (infoTitle != null && infoContent != null) ...[
              const SizedBox(width: 4),
              IconButton(
                icon: Icon(
                  Icons.info_outline,
                  size: 18,
                  color: theme.colorScheme.outline,
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                tooltip: infoTitle,
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(infoTitle!),
                    content: Text(infoContent!),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(l.ok),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        PopupMenuButton<int>(
          key: const ValueKey('resolution_selector_menu'),
          enabled: enabled,
          tooltip: label,
          elevation: 6,
          color: AppTheme.cardColorFor(theme.brightness),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          itemBuilder: (ctx) => [
            PopupMenuItem<int>(
              value: 0,
              height: 48,
              child: Text(_originalLabel(l), style: itemStyle(value == 0)),
            ),
            for (final shortSide in kResolutionShortSides)
              PopupMenuItem<int>(
                value: shortSide,
                height: 48,
                child: Text(
                  resolutionPresetLabel(shortSide),
                  style: itemStyle(value == shortSide),
                ),
              ),
            const PopupMenuDivider(),
            PopupMenuItem<int>(
              value: kCustomResolutionValue,
              height: 48,
              child: Text(
                tr(context, '自定义', 'Custom'),
                style: itemStyle(value == kCustomResolutionValue),
              ),
            ),
          ],
          onSelected: enabled ? onSelected : null,
          child: Opacity(
            opacity: enabled ? 1.0 : 0.5,
            child: Container(
              height: 58,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: borderColor, width: 1.2),
              ),
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _currentLabel(context, l),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 19,
                        fontWeight: FontWeight.w500,
                        color: teal,
                      ),
                    ),
                  ),
                  Icon(Icons.arrow_drop_down, size: 30, color: teal),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
