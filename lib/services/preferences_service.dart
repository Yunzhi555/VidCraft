// Copyright (C) 2026 Androho Software info@androho.com
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PreferencesService {
  static const videoCodecH264 = 'h264';
  static const videoCodecH265 = 'h265';
  static const videoCodecAv1 = 'av1';

  static const _keyExpertMode = 'expertMode';
  static const _keyIsPro = 'isPro';
  static const _keyCpuWarningDismissed = 'cpuWarningDismissed';
  static const _keyConversionCount = 'conversionCount';
  static const _keyReviewPrompted = 'reviewPrompted';
  static const _keyProHintShown = 'proHintShown';
  static const _keyNotificationRationaleDismissed =
      'notificationRationaleDismissed';
  static const _keyNotificationDeniedHintCount = 'notificationDeniedHintCount';
  static const _keyLastQualityIndex = 'lastQualityIndex';
  static const _keyAutoSaveVideos = 'autoSaveVideos';
  static const _keyVideoCodec = 'videoCodec';

  /// Der Schalter ist entfallen, AV1 ist immer wählbar. Der Schlüssel bleibt
  /// nur als Erkennungsmerkmal in [hasLegacyPreferences].
  static const _keyAv1Experimental = 'av1Experimental';
  static const _keyThemeMode = 'themeMode';
  static const _keyLastVersionCode = 'lastVersionCode';
  static const _keyWelcomePending = 'welcomePending';

  /// Gewähltes Theme, oder `null`, wenn noch nie eines festgelegt wurde.
  /// Den Startwert bestimmt in dem Fall der [ThemeController].
  static Future<ThemeMode?> getThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    return switch (prefs.getString(_keyThemeMode)) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => null,
    };
  }

  static Future<void> setThemeMode(ThemeMode value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyThemeMode, value.name);
  }

  /// Build-Nummer des letzten Starts, oder `null` bei einer Neuinstallation
  /// bzw. einem Update aus einer Version, die den Wert noch nicht geschrieben
  /// hat (alles vor 2.1.0+28).
  static Future<int?> getLastVersionCode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyLastVersionCode);
  }

  static Future<void> setLastVersionCode(int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyLastVersionCode, value);
  }

  /// Ob Einstellungen existieren, die nur eine frühere Version geschrieben
  /// haben kann. Erkennt zusätzlich zum Update auf demselben Gerät auch den
  /// Fall "neues Gerät, Einstellungen aus dem Android-Backup wiederhergestellt"
  /// — dort sieht die Installation sonst wie eine Neuinstallation aus.
  static Future<bool> hasLegacyPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    const legacyKeys = [
      _keyExpertMode,
      _keyIsPro,
      _keyConversionCount,
      _keyProHintShown,
      _keyCpuWarningDismissed,
      _keyLastQualityIndex,
      _keyAutoSaveVideos,
      _keyVideoCodec,
      _keyAv1Experimental,
      _keyNotificationRationaleDismissed,
      _keyNotificationDeniedHintCount,
      _keyReviewPrompted,
    ];
    return legacyKeys.any(prefs.containsKey);
  }

  static Future<bool> getAutoSaveVideos() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyAutoSaveVideos) ?? false;
  }

  static Future<void> setAutoSaveVideos(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyAutoSaveVideos, value);
  }

  /// Liefert den Codec für den normalen Modus.
  static Future<String> getVideoCodec() async {
    final prefs = await SharedPreferences.getInstance();
    final codec = prefs.getString(_keyVideoCodec);
    if (codec == videoCodecH265) return videoCodecH265;
    if (codec == videoCodecAv1) return videoCodecAv1;
    return videoCodecH264;
  }

  static Future<void> setVideoCodec(String value) async {
    if (value != videoCodecH264 &&
        value != videoCodecH265 &&
        value != videoCodecAv1) {
      throw ArgumentError.value(value, 'value', 'Unsupported video codec');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyVideoCodec, value);
  }

  static Future<bool> getExpertMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyExpertMode) ?? false;
  }

  /// 启动时读取模式：首次升级到快速版时自动回到普通模式一次，
  /// 避免旧版本误留在专家模式导致一直走软编而不知情。
  static Future<bool> getStartupExpertMode() async {
    final prefs = await SharedPreferences.getInstance();
    const migratedKey = 'vidcraftNormalDefaultFor2104';
    if (prefs.getBool(migratedKey) != true) {
      await prefs.setBool(migratedKey, true);
      await prefs.setBool(_keyExpertMode, false);
      return false;
    }
    return prefs.getBool(_keyExpertMode) ?? false;
  }

  static Future<void> setExpertMode(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyExpertMode, value);
  }

  static Future<bool> getIsPro() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyIsPro) ?? false;
  }

  static Future<void> setIsPro(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyIsPro, value);
  }

  static Future<bool> getNotificationRationaleDismissed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyNotificationRationaleDismissed) ?? false;
  }

  static Future<void> setNotificationRationaleDismissed() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyNotificationRationaleDismissed, true);
  }

  static Future<int> getNotificationDeniedHintCount() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyNotificationDeniedHintCount) ?? 0;
  }

  static Future<void> incrementNotificationDeniedHintCount() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      _keyNotificationDeniedHintCount,
      (prefs.getInt(_keyNotificationDeniedHintCount) ?? 0) + 1,
    );
  }

  static Future<bool> getCpuWarningDismissed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyCpuWarningDismissed) ?? false;
  }

  static Future<void> setCpuWarningDismissed() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyCpuWarningDismissed, true);
  }

  static Future<int> getLastQualityIndex() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyLastQualityIndex) ?? 1;
  }

  static const _keyNormalResolutionShortSide = 'vidcraftNormalShortSide';
  static Future<int> getNormalResolutionShortSide() async =>
      (await SharedPreferences.getInstance())
          .getInt(_keyNormalResolutionShortSide) ??
      0;
  static Future<void> setNormalResolutionShortSide(int v) async =>
      (await SharedPreferences.getInstance())
          .setInt(_keyNormalResolutionShortSide, v);

  static Future<void> setLastQualityIndex(int index) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyLastQualityIndex, index);
  }

  /// Gesamtzahl erfolgreicher Konvertierungen (monoton). Basis für Review-/Pro-Prompts.
  static Future<int> getSuccessfulConversions() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyConversionCount) ?? 0;
  }

  /// Erhöht den monotonen Konvertierungs-Zähler um 1 und gibt den neuen Wert zurück.
  static Future<int> incrementSuccessfulConversions() async {
    final prefs = await SharedPreferences.getInstance();
    final count = (prefs.getInt(_keyConversionCount) ?? 0) + 1;
    await prefs.setInt(_keyConversionCount, count);
    return count;
  }

  /// Ob der In-App-Review-Dialog bereits (einmalig) angezeigt wurde.
  static Future<bool> getReviewPrompted() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyReviewPrompted) ?? false;
  }

  static Future<void> setReviewPrompted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyReviewPrompted, true);
  }

  /// Ob der Pro-/Werbung-entfernen-Hinweis bereits (einmalig) angezeigt wurde.
  static Future<bool> getProHintShown() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyProHintShown) ?? false;
  }

  static Future<void> setProHintShown() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyProHintShown, true);
  }

  /// Ob der Willkommensdialog noch aussteht. Gesetzt nur bei einer
  /// Neuinstallation (siehe WelcomeService), gelöscht nach dem Anzeigen.
  static Future<bool> getWelcomePending() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyWelcomePending) ?? false;
  }

  static Future<void> setWelcomePending(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyWelcomePending, value);
  }


  // ── 二次开发扩展设置项 ──────────────────────────────────────────
  static const _keyDynamicColor = 'vidcraftDynamicColor';
  static const _keyStripMetadata = 'vidcraftStripMetadata';
  static const _keyHardwareAcceleration = 'vidcraftHardwareAcceleration';
  static const _keySpeedPreset = 'vidcraftSpeedPreset';
  static const _keyFileNamingStrategy = 'vidcraftFileNamingStrategy';
  static const _keyCustomFileSuffix = 'vidcraftCustomFileSuffix';
  static const _keyCustomOutputFolder = 'vidcraftCustomOutputFolder';
  static const _keyCustomOutputFolderName = 'vidcraftCustomOutputFolderName';
  static const _keyVibrateOnCompletion = 'vidcraftVibrateOnCompletion';
  static const _keySoundOnCompletion = 'vidcraftSoundOnCompletion';
  static const _keyLocaleCode = 'vidcraftLocaleCode';

  static Future<bool> getDynamicColor() async =>
      (await SharedPreferences.getInstance()).getBool(_keyDynamicColor) ?? false;
  static Future<void> setDynamicColor(bool v) async =>
      (await SharedPreferences.getInstance()).setBool(_keyDynamicColor, v);

  static Future<bool> getStripMetadata() async =>
      (await SharedPreferences.getInstance()).getBool(_keyStripMetadata) ?? true;
  static Future<void> setStripMetadata(bool v) async =>
      (await SharedPreferences.getInstance()).setBool(_keyStripMetadata, v);

  static Future<bool> getHardwareAcceleration() async =>
      (await SharedPreferences.getInstance()).getBool(_keyHardwareAcceleration) ?? true;
  static Future<void> setHardwareAcceleration(bool v) async =>
      (await SharedPreferences.getInstance()).setBool(_keyHardwareAcceleration, v);

  static Future<String> getSpeedPreset() async =>
      (await SharedPreferences.getInstance()).getString(_keySpeedPreset) ?? 'veryfast';
  static Future<void> setSpeedPreset(String v) async =>
      (await SharedPreferences.getInstance()).setString(_keySpeedPreset, v);

  static Future<String> getFileNamingStrategy() async =>
      (await SharedPreferences.getInstance()).getString(_keyFileNamingStrategy) ?? 'compressed';
  static Future<void> setFileNamingStrategy(String v) async =>
      (await SharedPreferences.getInstance()).setString(_keyFileNamingStrategy, v);

  static Future<String?> getCustomOutputFolder() async =>
      (await SharedPreferences.getInstance()).getString(_keyCustomOutputFolder);
  static Future<String?> getCustomOutputFolderName() async =>
      (await SharedPreferences.getInstance()).getString(_keyCustomOutputFolderName);
  static Future<void> setCustomOutputFolder(String? uri, String? name) async {
    final prefs = await SharedPreferences.getInstance();
    if (uri == null) {
      await prefs.remove(_keyCustomOutputFolder);
      await prefs.remove(_keyCustomOutputFolderName);
    } else {
      await prefs.setString(_keyCustomOutputFolder, uri);
      if (name != null) await prefs.setString(_keyCustomOutputFolderName, name);
    }
  }

  static Future<bool> getVibrateOnCompletion() async =>
      (await SharedPreferences.getInstance()).getBool(_keyVibrateOnCompletion) ?? true;
  static Future<void> setVibrateOnCompletion(bool v) async =>
      (await SharedPreferences.getInstance()).setBool(_keyVibrateOnCompletion, v);

  static Future<bool> getSoundOnCompletion() async =>
      (await SharedPreferences.getInstance()).getBool(_keySoundOnCompletion) ?? true;
  static Future<void> setSoundOnCompletion(bool v) async =>
      (await SharedPreferences.getInstance()).setBool(_keySoundOnCompletion, v);

  static Future<String?> getLocaleCode() async =>
      (await SharedPreferences.getInstance()).getString(_keyLocaleCode);
  static Future<void> setLocaleCode(String? code) async {
    final prefs = await SharedPreferences.getInstance();
    if (code == null || code == 'system') {
      await prefs.remove(_keyLocaleCode);
    } else {
      await prefs.setString(_keyLocaleCode, code);
    }
  }

  static Future<String> getCustomFileSuffix() async =>
      (await SharedPreferences.getInstance()).getString(_keyCustomFileSuffix) ?? '_custom';
  static Future<void> setCustomFileSuffix(String v) async =>
      (await SharedPreferences.getInstance()).setString(_keyCustomFileSuffix, v);

  /// 清理文件名后缀中的非法字符（斜杠、冒号、引号、控制符等替换为下划线），
  /// 并去掉末尾空格与句点，保证 Android/Windows 文件系统都能正常保存。
  static String sanitizeFileSuffix(String raw) {
    var out = raw.replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '_').trimRight();
    while (out.endsWith('.')) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  static String applyNamingStrategy(
    String base,
    String strategy, {
    String customSuffix = '_custom',
    int? timestampMs,
  }) {
    switch (strategy) {
      case 'original':
        return base;
      case 'converted':
        return '${base}_converted';
      case 'timestamp':
        return '${base}_${timestampMs ?? DateTime.now().millisecondsSinceEpoch}';
      case 'custom':
        final s = sanitizeFileSuffix(customSuffix);
        return s.isEmpty ? base : '$base$s';
      case 'compressed':
      default:
        return '${base}_compressed';
    }
  }
}
