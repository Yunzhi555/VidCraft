// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_log_service.dart';
import '../services/l10n_x.dart';

/// 日志查看页：支持直接复制全文、导出 TXT 到视频输出目录、清空日志。
class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key});

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  String _text = '';
  bool _loading = true;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (mounted) setState(() => _loading = true);
    String text;
    try {
      text = await AppLogService.readAll(tailChars: 220000);
    } catch (e) {
      if (!mounted) return;
      text = tr(context, '读取日志失败：$e', 'Failed to read logs: $e');
    }
    if (!mounted) return;
    setState(() {
      _text = text;
      _loading = false;
    });
  }

  Future<void> _copyAll() async {
    final full = await AppLogService.readAll();
    await Clipboard.setData(ClipboardData(text: full));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr(context, '已复制全部日志到剪贴板（${full.length} 字符）', 'Copied all logs to clipboard (${full.length} chars)'),
        ),
      ),
    );
  }

  Future<void> _export() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final res = await AppLogService.exportTxt();
      if (!mounted) return;
      if (res.savedUri.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.folderLabel),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr(ctx, '日志已导出', 'Log Exported')),
          content: Text(
            tr(
                  ctx,
                  '保存位置：${res.inCustomFolder ? '自定义输出目录（${res.folderLabel}）' : res.folderLabel}\n文件名：${res.fileName}',
                  'Location: ${res.folderLabel}\nFile: ${res.fileName}',
                ),
          ),
          actions: [
            if (res.savedUri.isNotEmpty)
              TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: res.savedUri));
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr(context, '已复制文件路径', 'File path copied'))),
                  );
                },
                child: Text(tr(ctx, '复制路径', 'Copy Path')),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr(ctx, '确定', 'OK')),
            ),
          ],
        ),
      );
      await _reload();
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(ctx, '清空全部日志？', 'Clear All Logs?')),
        content: Text(tr(ctx, '清空后不可恢复，建议先复制或导出。', 'This cannot be undone. Copy or export first if needed.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(ctx, '取消', 'Cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr(ctx, '清空', 'Clear'))),
        ],
      ),
    );
    if (ok != true) return;
    await AppLogService.clear();
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(context, '运行日志', 'Logs')),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: tr(context, '刷新', 'Refresh'),
            onPressed: _reload,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr(
                      context,
                      '共 ${AppLogService.entryCount} 条记录，重启后保留（界面最多显示最近约 22 万字符，导出为完整记录）',
                      '${AppLogService.entryCount} entries (screen shows recent log tail; export TXT for full log)',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: tr(context, '清空日志', 'Clear Logs'),
                  onPressed: _clear,
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(16),
              ),
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : SingleChildScrollView(
                      child: SelectableText(
                        _text,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.35),
                      ),
                    ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _copyAll,
                      icon: const Icon(Icons.copy_all),
                      label: Text(tr(context, '复制日志', 'Copy Logs')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 1,
                    child: FilledButton.icon(
                      onPressed: _exporting ? null : _export,
                      icon: _exporting
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.file_download_outlined),
                      label: Text(_exporting ? tr(context, '导出中…', 'Exporting…') : tr(context, '导出 TXT', 'Export TXT')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
