// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter/services.dart';
import 'preferences_service.dart';

class CompletionFeedback {
  static const _channel = MethodChannel(
    'com.androho.simplevideoconverter/conversion_service',
  );

  static Future<void> trigger({
    bool? vibrate,
    bool? sound,
  }) async {
    final v = vibrate ?? await PreferencesService.getVibrateOnCompletion();
    final s = sound ?? await PreferencesService.getSoundOnCompletion();
    if (!v && !s) return;
    try {
      await _channel.invokeMethod<void>('completionFeedback', {
        'vibrate': v,
        'sound': s,
      });
    } catch (_) {}
  }
}
