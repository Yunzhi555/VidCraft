// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/app_localizations.dart';
import '../services/app_log_service.dart';
import '../services/gallery_service.dart';
import '../services/l10n_x.dart';
import '../services/preferences_service.dart';
import '../services/theme_controller.dart';
import '../widgets/studio_ui.dart';
import 'device_capabilities_screen.dart';
import 'logs_screen.dart';

/// 品牌风格设置页：
/// General & Appearance / Default Compression Preferences / Storage & Cache /
/// Completion Behavior + Device Capabilities 入口。
class SettingsScreen extends StatefulWidget {
  final void Function(int)? onNavigate;
  const SettingsScreen({super.key, this.onNavigate});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _videoCodec = PreferencesService.videoCodecH265;
  String _speedPreset = 'medium';
  bool _stripMetadata = true;
  bool _hardwareAccel = true;
  String _fileNaming = 'compressed';
  String _customSuffix = '_custom';
  final TextEditingController _suffixController = TextEditingController();
  String? _customFolderUri;
  String? _customFolderName;
  bool _vibrate = true;
  bool _sound = true;
  bool _autoSave = false;
  int _cacheBytes = 0;
  bool _clearingCache = false;
  bool _exportingLog = false;

  @override
  void initState() {
    super.initState();
    _suffixController.text = _customSuffix;
    _loadAll();
  }

  @override
  void dispose() {
    _suffixController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final results = await Future.wait([
      PreferencesService.getVideoCodec(),
      PreferencesService.getSpeedPreset(),
      PreferencesService.getStripMetadata(),
      PreferencesService.getHardwareAcceleration(),
      PreferencesService.getFileNamingStrategy(),
      PreferencesService.getCustomOutputFolder(),
      PreferencesService.getCustomOutputFolderName(),
      PreferencesService.getVibrateOnCompletion(),
      PreferencesService.getSoundOnCompletion(),
      PreferencesService.getAutoSaveVideos(),
      PreferencesService.getCustomFileSuffix(),
    ]);
    if (!mounted) return;
    setState(() {
      _videoCodec = results[0] as String;
      _speedPreset = results[1] as String;
      _stripMetadata = results[2] as bool;
      _hardwareAccel = results[3] as bool;
      _fileNaming = results[4] as String;
      _customFolderUri = results[5] as String?;
      _customFolderName = results[6] as String?;
      _vibrate = results[7] as bool;
      _sound = results[8] as bool;
      _autoSave = results[9] as bool;
      _customSuffix = results[10] as String;
      _suffixController.text = _customSuffix;
    });
    _refreshCacheSize();
  }

  void _pop() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      widget.onNavigate?.call(0);
    }
  }

  Future<void> _refreshCacheSize() async {
    try {
      final dir = await getTemporaryDirectory();
      var total = 0;
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
      if (mounted) setState(() => _cacheBytes = total);
    } catch (_) {}
  }

  Future<void> _clearCache() async {
    if (_clearingCache) return;
    setState(() => _clearingCache = true);
    var freed = 0;
    try {
      final dir = await getTemporaryDirectory();
      await for (final entity in dir.list(followLinks: false)) {
        try {
          if (entity is Directory) {
            // conversions/ 下只清理 1 小时以上的旧文件，避免误删正在编码或刚完成未保存的输出。
            if (entity.path.endsWith('/conversions')) {
              await for (final sub in entity.list(recursive: true)) {
                if (sub is File) {
                  final stat = await sub.stat();
                  if (DateTime.now().difference(stat.modified).inMinutes > 60) {
                    final len = stat.size;
                    await sub.delete();
                    freed += len;
                  }
                }
              }
            } else {
              freed += await _dirSize(entity);
              await entity.delete(recursive: true);
            }
          } else if (entity is File) {
            freed += await entity.length();
            await entity.delete();
          }
        } catch (_) {}
      }
    } catch (_) {}
    await _refreshCacheSize();
    if (!mounted) return;
    setState(() => _clearingCache = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr(context, '已释放 ${_formatBytes(freed)} 缓存空间', 'Freed ${_formatBytes(freed)} of cache'),
        ),
      ),
    );
  }

  Future<int> _dirSize(Directory dir) async {
    var total = 0;
    try {
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is File) {
          try {
            total += await e.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Future<void> _chooseCustomFolder() async {
    final uri = await GalleryService.pickOutputFolder();
    if (uri == null || !mounted) return;
    final name = await GalleryService.describeFolder(uri);
    final old = _customFolderUri;
    await PreferencesService.setCustomOutputFolder(uri, name ?? uri);
    if (old != null && old != uri) {
      await GalleryService.releaseFolderAccess(old);
    }
    if (mounted) {
      setState(() {
        _customFolderUri = uri;
        _customFolderName = name ?? uri;
      });
    }
  }

  Future<void> _resetCustomFolder() async {
    final old = _customFolderUri;
    await PreferencesService.setCustomOutputFolder(null, null);
    if (old != null) await GalleryService.releaseFolderAccess(old);
    if (mounted) {
      setState(() {
        _customFolderUri = null;
        _customFolderName = null;
      });
    }
  }

  Future<void> _copyLogsQuick() async {
    final full = await AppLogService.readAll();
    await Clipboard.setData(ClipboardData(text: full));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr(context, '已复制全部日志到剪贴板', 'All logs copied to clipboard')),
      ),
    );
  }

  Future<void> _exportLogsQuick() async {
    if (_exportingLog) return;
    setState(() => _exportingLog = true);
    try {
      final res = await AppLogService.exportTxt();
      if (!mounted) return;
      if (res.savedUri.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.folderLabel), backgroundColor: Colors.red),
        );
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text(
            res.inCustomFolder
                ? tr(context, '已导出到自定义输出目录：${res.folderLabel}', 'Exported to custom folder: ${res.folderLabel}')
                : tr(context, '已导出到 ${res.folderLabel}（${res.fileName}）', 'Exported to ${res.folderLabel} (${res.fileName})'),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _exportingLog = false);
    }
  }

  String _languageName(String code) {
    const names = {
      'zh': '简体中文',
      'en': 'English',
      'de': 'Deutsch',
      'es': 'Español',
      'fr': 'Français',
      'it': 'Italiano',
      'ja': '日本語',
      'ko': '한국어',
      'pt': 'Português',
      'ru': 'Русский',
      'ar': 'العربية',
      'hi': 'हिन्दी',
      'tr': 'Türkçe',
      'vi': 'Tiếng Việt',
      'th': 'ไทย',
      'id': 'Bahasa Indonesia',
      'nl': 'Nederlands',
      'pl': 'Polski',
    };
    return names[code] ?? code.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currentLocale = ThemeController.localeCode.value ?? 'system';

    final seen = <String>{};
    final langItems = <StudioDropdownItem<String>>[
      StudioDropdownItem('system', tr(context, '跟随系统', 'System Default')),
    ];
    for (final loc in AppLocalizations.supportedLocales) {
      if (seen.add(loc.languageCode)) {
        langItems.add(StudioDropdownItem(loc.languageCode, _languageName(loc.languageCode)));
      }
    }

    final isLight = theme.brightness == Brightness.light;
    final folderTitle = _customFolderUri == null
        ? tr(context, '输出目录', 'Output Folder')
        : tr(context, '自定义：${_customFolderName ?? ''}', 'Custom: ${_customFolderName ?? ''}');
    final folderSub = _customFolderUri == null
        ? tr(context, '默认：视频存入相册，音频存入音乐库', 'Default: Videos in Gallery, audio in Music')
        : tr(context, '所有转换与提取结果优先保存到此文件夹', 'All outputs go to this folder first');

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, size: 28),
          onPressed: _pop,
        ),
        title: Text(tr(context, '设置', 'Settings')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
        children: [
          StudioSectionHeader(tr(context, '通用与外观', 'General & Appearance')),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StudioOutlinedDropdown<String>(
                  label: tr(context, '语言', 'Language'),
                  value: langItems.any((e) => e.value == currentLocale) ? currentLocale : 'system',
                  items: langItems,
                  onChanged: (v) {
                    ThemeController.setLocaleCode(v == 'system' ? null : v);
                    setState(() {});
                  },
                ),
                const SizedBox(height: 18),
                StudioOutlinedDropdown<String>(
                  label: tr(context, '主题', 'Theme'),
                  value: ThemeController.mode.value.name,
                  items: [
                    StudioDropdownItem('system', tr(context, '跟随系统', 'System Default')),
                    StudioDropdownItem('light', tr(context, '浅色', 'Light')),
                    StudioDropdownItem('dark', tr(context, '深色', 'Dark')),
                  ],
                  onChanged: (v) {
                    ThemeController.set(
                      v == 'light' ? ThemeMode.light : v == 'dark' ? ThemeMode.dark : ThemeMode.system,
                    );
                    setState(() {});
                  },
                ),
                const SizedBox(height: 8),
                StudioSwitchRow(
                  title: tr(context, '动态取色', 'Dynamic Color'),
                  subtitle: tr(context, '根据壁纸自动配色', 'Apply colors based on your wallpaper'),
                  value: ThemeController.dynamicColor.value,
                  onChanged: (v) {
                    ThemeController.setDynamicColor(v);
                    setState(() {});
                  },
                ),
              ],
            ),
          ),

          StudioSectionHeader(tr(context, '默认压缩偏好', 'Default Compression Preferences')),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StudioOutlinedDropdown<String>(
                  label: tr(context, '默认视频编码器', 'Default Video Codec'),
                  value: _videoCodec,
                  items: const [
                    StudioDropdownItem('h264', 'H.264 / AVC'),
                    StudioDropdownItem('h265', 'H.265 / HEVC'),
                    StudioDropdownItem('av1', 'AV1'),
                  ],
                  onChanged: (v) {
                    setState(() => _videoCodec = v);
                    PreferencesService.setVideoCodec(v);
                  },
                ),
                const SizedBox(height: 18),
                StudioOutlinedDropdown<String>(
                  label: tr(context, '默认速度预设', 'Default Speed Preset'),
                  value: _speedPreset,
                  items: const [
                    StudioDropdownItem('veryfast', 'Very Fast'),
                    StudioDropdownItem('fast', 'Fast'),
                    StudioDropdownItem('medium', 'Medium'),
                    StudioDropdownItem('slow', 'Slow'),
                  ],
                  onChanged: (v) {
                    setState(() => _speedPreset = v);
                    PreferencesService.setSpeedPreset(v);
                  },
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 8),
                  child: Text(
                    _speedPreset == 'slow'
                        ? tr(context, '更小体积，编码耗时更长', 'Best compression, slower encoding')
                        : _speedPreset == 'medium'
                            ? tr(context, '均衡速度与文件体积（软编回退时较慢）', 'Balanced speed and file size')
                            : tr(context, '极速优先（推荐，仅软编回退时生效）', 'Prioritize speed (x264/x265 software fallback)'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                StudioSwitchRow(
                  title: tr(context, '默认剥离元数据', 'Strip Metadata by Default'),
                  subtitle: tr(context, '自动去除 GPS 与相机 EXIF 信息以保护隐私', 'Automatically remove GPS and camera EXIF data for privacy'),
                  value: _stripMetadata,
                  onChanged: (v) {
                    setState(() => _stripMetadata = v);
                    PreferencesService.setStripMetadata(v);
                  },
                ),
                StudioSwitchRow(
                  title: tr(context, '硬件加速', 'Hardware Acceleration'),
                  subtitle: tr(context, '普通/专家模式优先用 MediaCodec 硬编（H.264/H.265），失败自动回退软编', 'Use MediaCodec hardware encoders (H.264/H.265) first, with automatic software fallback'),
                  value: _hardwareAccel,
                  onChanged: (v) {
                    setState(() => _hardwareAccel = v);
                    PreferencesService.setHardwareAcceleration(v);
                  },
                ),
                const SizedBox(height: 8),
                StudioOutlinedDropdown<String>(
                  label: tr(context, '文件命名策略', 'File Naming Strategy'),
                  value: _fileNaming,
                  items: [
                    StudioDropdownItem('compressed', tr(context, '默认（追加 _compressed）', 'Default (_compressed)')),
                    StudioDropdownItem('original', tr(context, '保持原名', 'Keep original name')),
                    StudioDropdownItem('converted', tr(context, '追加 _converted', 'Append _converted')),
                    StudioDropdownItem('timestamp', tr(context, '追加时间戳', 'Append timestamp')),
                    StudioDropdownItem('custom', tr(context, '自定义后缀字符…', 'Custom suffix characters…')),
                  ],
                  onChanged: (v) {
                    setState(() => _fileNaming = v);
                    PreferencesService.setFileNamingStrategy(v);
                  },
                ),
                if (_fileNaming == 'custom') ...[
                  const SizedBox(height: 14),
                  TextField(
                    controller: _suffixController,
                    onChanged: (v) {
                      setState(() => _customSuffix = v);
                      PreferencesService.setCustomFileSuffix(v);
                    },
                    decoration: InputDecoration(
                      labelText: tr(context, '自定义后缀字符', 'Custom suffix characters'),
                      hintText: tr(context, '例如：_轻压、-成片、_v2', 'e.g. _small, -final, _v2'),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final preset in ['_轻压', '_成片', '-v2', '_原画', '_VidCraft'])
                        ActionChip(
                          label: Text(preset),
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            setState(() {
                              _customSuffix = preset;
                              _suffixController.text = preset;
                            });
                            PreferencesService.setCustomFileSuffix(preset);
                          },
                        ),
                    ],
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 10),
                  child: Text(
                    _fileNaming == 'custom'
                        ? tr(
                            context,
                            '输出预览：旅行视频${PreferencesService.applyNamingStrategy('', 'custom', customSuffix: _customSuffix)}.mp4\n后缀会原样拼在扩展名之前，支持中文和符号；斜杠、引号等非法字符会自动替换为下划线。',
                            'Preview: video${PreferencesService.applyNamingStrategy('', 'custom', customSuffix: _customSuffix)}.mp4\nAppended before the file extension. Illegal filename characters are replaced with underscores.',
                          )
                        : tr(context, '自动应用到转换压缩、提取音频、提取视频的全部输出文件名。', 'Applied to all output filenames from Convert, Extract Audio and Extract Video.'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: _fileNaming == 'custom' ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
                      fontWeight: _fileNaming == 'custom' ? FontWeight.w600 : FontWeight.normal,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),

          StudioSectionHeader(tr(context, '存储与缓存', 'Storage & Cache')),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.folder, size: 42, color: isLight ? const Color(0xFF2A6489) : theme.colorScheme.primary),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(folderTitle, style: theme.textTheme.titleMedium?.copyWith(fontSize: 20, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          Text(folderSub, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    StudioOutlineButton(
                      icon: Icons.folder_open_outlined,
                      label: tr(context, '选择自定义文件夹', 'Choose Custom Folder'),
                      onPressed: _chooseCustomFolder,
                    ),
                    StudioOutlineButton(
                      icon: Icons.restart_alt,
                      label: tr(context, '恢复默认', 'Reset to Default'),
                      onPressed: _customFolderUri == null ? null : _resetCustomFolder,
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tr(context, '临时暂存缓存', 'Temporary Staging Cache'), style: theme.textTheme.titleMedium?.copyWith(fontSize: 20, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          Text(_formatBytes(_cacheBytes), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    StudioOutlineButton(
                      icon: Icons.cleaning_services_outlined,
                      label: _clearingCache ? '...' : tr(context, '清理缓存', 'Clear Cache'),
                      onPressed: _clearingCache ? null : _clearCache,
                    ),
                  ],
                ),
              ],
            ),
          ),

          StudioSectionHeader(tr(context, '完成提醒', 'Completion Behavior')),
          StudioCard(
            child: Column(
              children: [
                StudioSwitchRow(
                  title: tr(context, '完成时震动', 'Vibrate on Completion'),
                  subtitle: tr(context, '压缩或提取完成时的触感震动反馈', 'Haptic vibration feedback when compression finishes'),
                  value: _vibrate,
                  onChanged: (v) {
                    setState(() => _vibrate = v);
                    PreferencesService.setVibrateOnCompletion(v);
                  },
                ),
                StudioSwitchRow(
                  title: tr(context, '播放完成提示音', 'Play Notification Sound'),
                  subtitle: tr(context, '编码完成时播放系统提示音', 'Audible chime when video encoding finishes'),
                  value: _sound,
                  onChanged: (v) {
                    setState(() => _sound = v);
                    PreferencesService.setSoundOnCompletion(v);
                  },
                ),
              ],
            ),
          ),

          StudioSectionHeader(tr(context, '运行日志', 'Logs')),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.article_outlined, size: 34, color: theme.colorScheme.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr(context, '编码与运行日志', 'Encoding & Runtime Logs'),
                            style: theme.textTheme.titleMedium?.copyWith(fontSize: 19, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            tr(context, '记录实际使用的编码器、FFmpeg 参数、速度倍率与错误详情', 'Records encoders, FFmpeg commands, speed multipliers and errors'),
                            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    StudioOutlineButton(
                      icon: Icons.article_outlined,
                      label: tr(context, '查看日志', 'View Logs'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const LogsScreen()),
                      ),
                    ),
                    StudioOutlineButton(
                      icon: Icons.copy_all,
                      label: tr(context, '一键复制', 'Copy All'),
                      onPressed: _copyLogsQuick,
                    ),
                    StudioOutlineButton(
                      icon: Icons.file_download_outlined,
                      label: _exportingLog ? '...' : tr(context, '导出 TXT', 'Export TXT'),
                      onPressed: _exportingLog ? null : _exportLogsQuick,
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 4, top: 12),
                  child: Text(
                    tr(
                      context,
                      '导出位置：你设定的自定义视频输出目录；未设置自定义目录时导出到默认视频目录（Movies/VidCraft，部分机型系统限制时存至 Download/VidCraft）。',
                      'Exported to your custom video output folder, or the default video folder (Movies/VidCraft) when none is set.',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.4),
                  ),
                ),
              ],
            ),
          ),

          StudioSectionHeader(tr(context, '设备与更多', 'Device & More')),
          StudioCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  leading: Icon(Icons.developer_board_outlined, size: 30, color: theme.colorScheme.primary),
                  title: const Text('Device Capabilities', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
                  subtitle: Text(tr(context, '查看硬件/软件编码器列表、最大分辨率', 'Inspect MediaCodec video encoders and max resolution')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DeviceCapabilitiesScreen()),
                  ),
                ),
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                  title: Text(tr(context, '转换后自动保存视频到相册', 'Auto-save videos after conversion'), style: const TextStyle(fontSize: 17)),
                  value: _autoSave,
                  onChanged: (v) {
                    setState(() => _autoSave = v);
                    PreferencesService.setAutoSaveVideos(v);
                  },
                ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  leading: Icon(Icons.gavel_outlined, size: 28, color: theme.colorScheme.primary),
                  title: Text(tr(context, '开源许可协议 (GPL-3.0)', 'Open Source Licenses (GPL-3.0)'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500)),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'VidCraft',
                    applicationVersion: '2.5.0',
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  child: Text(
                    'Based on SimpleVideoConverter (GPL-3.0) · 二次开发无广告全功能版',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
