// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter/widgets.dart';

/// 新增二次开发模块的轻量多语言辅助：中文环境显示中文，其余语言显示英文（风格与参考截图一致）。
String tr(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;
