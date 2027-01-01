// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter/widgets.dart';

/// 二次开发版：无广告版，不再展示去广告内购提示。
class ProPromptService {
  ProPromptService._();
  static Future<void> maybeShowProHint(BuildContext context) async {}
}
