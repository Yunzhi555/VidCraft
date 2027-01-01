// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'gallery_service.dart';
import 'preferences_service.dart';

/// 结果：日志 TXT 已导出到的位置。
class LogExportResult {
  final String fileName;
  final String folderLabel;
  final String savedUri;
  final bool inCustomFolder;

  const LogExportResult({
    required this.fileName,
    required this.folderLabel,
    required this.savedUri,
    required this.inCustomFolder,
  });
}

/// 应用运行与转换日志服务：
/// - 内存环形缓冲 + 应用私有目录持久化（重启后仍可查看）；
/// - 记录编码器选择、完整 FFmpeg 命令、实时速度峰值、回退与错误详情；
/// - 支持一键复制全文，或导出 TXT 到用户设定的视频输出目录。
///
/// 所有平台插件调用均做了容错，单元测试或无插件环境下自动降级为纯内存日志。
class AppLogService {
  const AppLogService._();

  static const int maxEntries = 2500;
  static const int maxFileBytes = 1536 * 1024; // 约 1.5 MB 轮转上限
  static const MethodChannel _serviceChannel = MethodChannel(
    'com.androho.simplevideoconverter/conversion_service',
  );

  static final List<String> _entries = <String>[];
  static Future<void>? _initFuture;
  static bool _storageReady = false;
  static File? _logFile;
  static Future<void> _writeQueue = Future<void>.value();
  static Map<String, Object?>? _cachedDeviceInfo;

  /// 供测试重置内存状态（不删除磁盘文件）。
  static void resetForTest() {
    _entries.clear();
    _initFuture = null;
    _storageReady = false;
    _logFile = null;
    _writeQueue = Future<void>.value();
  }

  static int get entryCount => _entries.length;

  static Future<void> init() => _initFuture ??= _loadPersisted();

  static Future<void> _loadPersisted() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/vidcraft_runtime.log');
      _logFile = file;
      if (await file.exists()) {
        final length = await file.length();
        final raf = await file.open();
        try {
          if (length > 512 * 1024) {
            await raf.setPosition(length - 512 * 1024);
          }
          final bytes = await raf.read(length > 512 * 1024 ? 512 * 1024 : length);
          final text = utf8.decode(bytes, allowMalformed: true);
          _entries.addAll(
            text.split('\n').where((l) => l.trim().isNotEmpty),
          );
          if (_entries.length > maxEntries) {
            _entries.removeRange(0, _entries.length - maxEntries);
          }
        } finally {
          await raf.close();
        }
      }
      _storageReady = true;
    } catch (_) {
      // 无插件环境（如单元测试）：仅保留内存日志。
      _storageReady = false;
    }
  }

  static String _stamp(DateTime now) {
    String p2(int v) => v.toString().padLeft(2, '0');
    String p3(int v) => v.toString().padLeft(3, '0');
    return '${now.year}-${p2(now.month)}-${p2(now.day)} '
        '${p2(now.hour)}:${p2(now.minute)}:${p2(now.second)}.${p3(now.millisecond)}';
  }

  static void log(String tag, String message, {String level = 'INFO'}) {
    final clean = message.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    if (clean.isEmpty) return;
    final entry = '[${_stamp(DateTime.now())}] [$level] [$tag] $clean';
    _entries.add(entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    _enqueuePersist('$entry\n');
  }

  static void warn(String tag, String message) =>
      log(tag, message, level: 'WARN');

  static void error(String tag, String message) =>
      log(tag, message, level: 'ERROR');

  static void _enqueuePersist(String chunk) {
    _writeQueue = _writeQueue.then((_) async {
      await init();
      if (!_storageReady || _logFile == null) return;
      try {
        final file = _logFile!;
        if (await file.exists() && await file.length() > maxFileBytes) {
          // 轮转：保留后半段日志，避免长期运行无限膨胀。
          final raf = await file.open();
          try {
            final len = await raf.length();
            await raf.setPosition(len ~/ 2);
            final rest = await raf.read(len - (len ~/ 2));
            await raf.setPosition(0);
            await raf.writeFrom(rest);
            await raf.truncate(rest.length);
          } finally {
            await raf.close();
          }
        }
        await file.writeAsString(chunk, mode: FileMode.append, flush: false);
      } catch (_) {
        _storageReady = false;
      }
    }).catchError((_) {});
  }

  /// 返回完整日志文本；[tailChars] 限制最多返回末尾多少字符（用于界面渲染）。
  static Future<String> readAll({int? tailChars}) async {
    await init();
    await _writeQueue;
    var text = _entries.join('\n');
    if (tailChars != null && text.length > tailChars) {
      text =
          '……（较早的日志已省略，点击「导出 TXT」可获取完整记录）……\n\n' +
          text.substring(text.length - tailChars);
    }
    return text.isEmpty ? '暂无日志记录。' : text;
  }

  static String tailOf(String text, int maxChars) {
    final normalized = text.replaceAll('\r', '');
    if (normalized.length <= maxChars) return normalized;
    return '……\n${normalized.substring(normalized.length - maxChars)}';
  }

  static Future<Map<String, Object?>?> deviceInfo() async {
    if (_cachedDeviceInfo != null) return _cachedDeviceInfo;
    try {
      final raw = await _serviceChannel.invokeMapMethod<String, Object?>(
        'getDeviceInfo',
      );
      _cachedDeviceInfo = raw;
      return raw;
    } catch (_) {
      return null;
    }
  }

  static Future<String> buildHeader() async {
    final buffer = StringBuffer()
      ..writeln('VidCraft（简视工坊）运行日志')
      ..writeln('导出时间: ${_stamp(DateTime.now())}');
    try {
      final info = await PackageInfo.fromPlatform();
      buffer.writeln('应用版本: ${info.version}+${info.buildNumber}');
    } catch (_) {}
    final dev = await deviceInfo();
    if (dev != null) {
      buffer.writeln(
        '设备: ${dev['brand'] ?? ''} ${dev['model'] ?? ''} '
        '(Android ${dev['androidRelease'] ?? ''}, SDK ${dev['sdkInt'] ?? ''})',
      );
      buffer.writeln('CPU 架构: ${dev['abis'] ?? ''}');
    }
    try {
      final hw = await PreferencesService.getHardwareAcceleration();
      final codec = await PreferencesService.getVideoCodec();
      final preset = await PreferencesService.getSpeedPreset();
      final folder = await PreferencesService.getCustomOutputFolderName();
      buffer
        ..writeln('设置-硬件加速: ${hw ? '开启' : '关闭'}')
        ..writeln('设置-默认编码器: $codec')
        ..writeln('设置-软编速度预设: $preset')
        ..writeln('设置-自定义输出目录: ${folder ?? '未设置（默认 Movies/VidCraft）'}');
    } catch (_) {}
    buffer.writeln('─' * 48);
    return buffer.toString();
  }

  /// 导出 TXT 到用户设定的视频输出目录（未设置自定义目录时为默认视频目录
  /// `Movies/VidCraft`）。返回保存位置描述供界面提示。
  static Future<LogExportResult> exportTxt() async {
    await init();
    await _writeQueue;
    final now = DateTime.now();
    String p2(int v) => v.toString().padLeft(2, '0');
    final fileName =
        'VidCraft_Log_${now.year}${p2(now.month)}${p2(now.day)}_'
        '${p2(now.hour)}${p2(now.minute)}${p2(now.second)}.txt';
    final body = '${await buildHeader()}\n${await readAll()}\n';
    final bytes = utf8.encode(body);

    // 非 Android 平台直接写到应用文档目录（测试环境写临时目录）。
    if (!Platform.isAndroid) {
      try {
        final docDir = await getApplicationDocumentsDirectory();
        final file = File('${docDir.path}/$fileName');
        await file.writeAsBytes(bytes, flush: true);
        return LogExportResult(
          fileName: fileName,
          folderLabel: docDir.path,
          savedUri: file.path,
          inCustomFolder: false,
        );
      } catch (_) {
        final fallback = File('${Directory.systemTemp.path}/$fileName');
        await fallback.writeAsBytes(bytes, flush: true);
        return LogExportResult(
          fileName: fileName,
          folderLabel: fallback.parent.path,
          savedUri: fallback.path,
          inCustomFolder: false,
        );
      }
    }

    final customUri = await PreferencesService.getCustomOutputFolder();
    final customName = await PreferencesService.getCustomOutputFolderName();

    String tempPath;
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory('${tmp.path}/log_exports');
      await dir.create(recursive: true);
      tempPath = '${dir.path}/$fileName';
      await File(tempPath).writeAsBytes(bytes, flush: true);
    } catch (e) {
      error('日志', '导出临时文件失败：$e');
      return LogExportResult(
        fileName: fileName,
        folderLabel: '导出失败：$e',
        savedUri: '',
        inCustomFolder: false,
      );
    }

    try {
      final res = await GalleryService.exportLogText(
        tempPath,
        displayName: fileName,
        folderTreeUri: customUri,
      );
      final folderLabel = (res?['folderLabel'] as String?) ??
          (customName ?? 'Movies/VidCraft');
      final savedUri = (res?['uri'] as String?) ?? '';
      final isCustom = (res?['isCustom'] as bool?) ?? false;
      log('日志', '已导出 $fileName 到 $folderLabel');
      return LogExportResult(
        fileName: fileName,
        folderLabel: folderLabel,
        savedUri: savedUri,
        inCustomFolder: isCustom,
      );
    } catch (e) {
      error('日志', '导出失败：$e');
      return LogExportResult(
        fileName: fileName,
        folderLabel: '导出失败：$e',
        savedUri: '',
        inCustomFolder: false,
      );
    }
  }

  static Future<void> clear() async {
    _entries.clear();
    await init();
    _writeQueue = _writeQueue.then((_) async {
      try {
        final file = _logFile;
        if (file != null && await file.exists()) {
          await file.writeAsString('', flush: true);
        }
      } catch (_) {}
    }).catchError((_) {});
    await _writeQueue;
  }
}
