// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../models/batch_video.dart';
import '../models/expert_settings.dart';
import '../models/quality_option.dart';
import '../services/compression_queue_service.dart';
import '../services/conversion_job_builder.dart';
import '../services/gallery_service.dart';
import '../services/l10n_x.dart';
import '../services/preferences_service.dart';
import '../services/resolution_presets.dart';
import '../services/video_loader.dart';
import '../services/video_source.dart';
import '../widgets/quality_selector.dart';
import '../widgets/resolution_selector.dart';
import 'compression_queue_screen.dart';

/// 批量压缩配置页：用户多选视频后先在这里确认列表、统一配置分辨率/画质/音频/编码器，
/// 点击「开始压缩」后进入队列；如果已有任务正在执行，新任务自动排在队尾。
class BatchConfigScreen extends StatefulWidget {
  final List<BatchVideo> initialVideos;
  final CompressionQueueService? queueService;

  /// 为 true 时（从压缩队列页进入），点开始压缩后直接返回上一层队列页。
  final bool fromQueue;

  /// 为 true 时初始列表为空则自动唤起选视频（方便测试关闭）。
  final bool autoPickOnOpen;

  final int initialResolution;
  final int initialQualityIndex;
  final String initialAudioMode;
  final String initialCodec;
  final bool audioOnly;
  final String? audioFolder;

  const BatchConfigScreen({
    super.key,
    required this.initialVideos,
    this.queueService,
    this.fromQueue = false,
    this.autoPickOnOpen = false,
    this.initialResolution = 0,
    this.initialQualityIndex = 1,
    this.initialAudioMode = 'copy',
    this.initialCodec = 'h264',
    this.audioOnly = false,
    this.audioFolder,
  });

  @override
  State<BatchConfigScreen> createState() => _BatchConfigScreenState();
}

class _BatchConfigScreenState extends State<BatchConfigScreen> {
  late final List<BatchVideo> _videos = [...widget.initialVideos];
  late int _resolution = widget.initialResolution;
  late int _qualityIndex = widget.initialQualityIndex;
  late String _audioMode = widget.initialAudioMode;
  late String _codec = widget.initialCodec;
  bool _hardwareAcceleration = true;

  int _customWidth = 0;
  int _customHeight = 0;
  bool _customAspectLocked = true;
  final _widthController = TextEditingController();
  final _heightController = TextEditingController();

  bool _loadingMore = false;
  bool _starting = false;

  CompressionQueueService get _queue => widget.queueService ?? CompressionQueueService.instance;

  BatchVideo? get _representative => _videos.isEmpty ? null : _videos.first;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    if (widget.autoPickOnOpen && _videos.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _addVideos();
      });
    }
  }

  Future<void> _loadPrefs() async {
    final hw = await PreferencesService.getHardwareAcceleration();
    final savedCodec = await PreferencesService.getVideoCodec();
    final shortSide = await PreferencesService.getNormalResolutionShortSide();
    if (!mounted) return;
    setState(() {
      _hardwareAcceleration = hw;
      if (widget.initialCodec == 'h264' && savedCodec.isNotEmpty) _codec = savedCodec;
      if (widget.initialResolution == 0 && _resolution == 0 && shortSide > 0) {
        _resolution = shortSide;
      }
    });
  }

  @override
  void dispose() {
    _widthController.dispose();
    _heightController.dispose();
    super.dispose();
  }

  String _fmtDuration(int ms) {
    final sec = (ms / 1000).round();
    final m = sec ~/ 60;
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String get _targetLabel {
    if (_resolution == kCustomResolutionValue) {
      return _customWidth > 0 && _customHeight > 0 ? '自定义 $_customWidth×$_customHeight' : '自定义';
    }
    return _resolution == 0 ? tr(context, '原始分辨率', 'Original') : resolutionPresetLabel(_resolution);
  }

  Future<void> _addVideos() async {
    if (_loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final PickedVideos? picked;
      if (Platform.isAndroid) {
        picked = await GalleryService.pickVideos();
      } else {
        picked = null;
      }
      if (picked == null) return;
      final added = <BatchVideo>[];
      var failed = 0;
      for (final pv in picked.videos) {
        try {
          final (source, meta) = await const VideoLoader().load(pv.source);
          added.add(BatchVideo(source: source, displayName: pv.displayName, trashUri: pv.trashUri, metadata: meta));
        } catch (_) {
          failed++;
        }
      }
      if (!mounted) return;
      setState(() {
        _videos.addAll(added);
        if (_customWidth == 0 && _videos.isNotEmpty) {
          _customWidth = _videos.first.metadata.width;
          _customHeight = _videos.first.metadata.height;
          _syncControllers();
        }
      });
      if (failed > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr(context, '$failed 个文件无法读取，已跳过', '$failed file(s) skipped (unreadable)'))),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _syncControllers() {
    if (_widthController.text != '$_customWidth') _widthController.text = '$_customWidth';
    if (_heightController.text != '$_customHeight') _heightController.text = '$_customHeight';
  }

  void _onResolutionSelected(int value) {
    final meta = _representative?.metadata;
    setState(() {
      _resolution = value;
      if (value == kCustomResolutionValue) {
        _customWidth = meta?.width ?? 1280;
        _customHeight = meta?.height ?? 720;
        _syncControllers();
      }
    });
  }

  void _onDimensionEdited(String raw, bool isWidth) {
    final v = int.tryParse(raw) ?? 0;
    if (v <= 0) return;
    final meta = _representative?.metadata;
    final srcW = meta?.width ?? 16;
    final srcH = meta?.height ?? 9;
    setState(() {
      if (isWidth) {
        _customWidth = v;
        if (_customAspectLocked && srcW > 0) _customHeight = (v * srcH / srcW).round().clamp(2, 16384);
      } else {
        _customHeight = v;
        if (_customAspectLocked && srcH > 0) _customWidth = (v * srcW / srcH).round().clamp(2, 16384);
      }
      _syncControllers();
    });
  }

  Future<void> _start() async {
    if (_videos.isEmpty || _starting) return;
    setState(() => _starting = true);
    final targetLabel = _targetLabel;
    final srcPrefix = tr(context, '源 ', 'Src ');
    final audioSummary = tr(context, '纯音频', 'Audio Only');
    final convertedPrefix = AppLocalizations.of(context)!.convertedPrefix;
    final stripMetadata = await PreferencesService.getStripMetadata();
    final namingStrategy = await PreferencesService.getFileNamingStrategy();
    final customSuffix = await PreferencesService.getCustomFileSuffix();
    final hwEnabled = await PreferencesService.getHardwareAcceleration();

    final ns = NormalConversionSettings(
      quality: normalQualityOptions[_qualityIndex.clamp(0, normalQualityOptions.length - 1)],
      videoCodec: _codec,
      muted: !widget.audioOnly && _audioMode == 'mute',
      audioOnly: widget.audioOnly,
      targetShortSide: _resolution == kCustomResolutionValue ? 0 : _resolution,
      customWidth: _resolution == kCustomResolutionValue ? _customWidth : 0,
      customHeight: _resolution == kCustomResolutionValue ? _customHeight : 0,
      copyAudio: widget.audioOnly || _audioMode == 'copy',
      hardwareEncoder: hwEnabled,
      softwarePreset: 'veryfast',
    );

    final tasks = <QueueTask>[
      for (final video in _videos)
        QueueTask(
          id: _queue.nextTaskId(),
          label: video.label,
          infoSummary: widget.audioOnly ? audioSummary : '$srcPrefix${video.metadata.width}×${video.metadata.height} → $targetLabel · ${_codec.toUpperCase()}',
          audioFolder: widget.audioFolder,
          durationMs: video.metadata.durationMs,
          cacheCleanupPaths: [video.source],
          sourcePath: video.source,
          jobFactory: (workDir) async {
            if (widget.audioOnly && !video.metadata.hasAudio) return null;
            final input = await VideoSource.ffmpegArgument(video.source);
            String? fallbackInput;
            if (ConversionJobBuilder.usesHardwareEncoder(
              expertMode: false,
              expert: const ExpertSettings(),
              metadata: video.metadata,
              normal: ns,
            )) {
              try {
                fallbackInput = await VideoSource.ffmpegArgument(video.source);
              } catch (_) {}
            }
            return ConversionJobBuilder.build(
              metadata: video.metadata,
              expertMode: false,
              expert: const ExpertSettings(),
              normal: ns,
              input: input,
              fallbackInput: fallbackInput,
              outputDir: workDir,
              baseName: video.baseName,
              convertedPrefix: convertedPrefix,
              startSec: 0,
              endSec: video.metadata.durationMs / 1000.0,
              timestampMs: DateTime.now().millisecondsSinceEpoch,
              stripMetadata: stripMetadata,
              speedPreset: 'veryfast',
              namingStrategy: namingStrategy,
              customSuffix: customSuffix,
            );
          },
        ),
    ];

    await _queue.enqueueAll(tasks);
    if (!mounted) return;
    setState(() => _starting = false);

    if (widget.fromQueue) {
      Navigator.pop(context);
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CompressionQueueScreen(service: _queue),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = AppLocalizations.of(context)!;

    return Scaffold(
      key: const ValueKey('batch_config_screen'),
      appBar: AppBar(title: Text(tr(context, '批量压缩配置', 'Batch Configuration'))),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Card(
                  elevation: 0,
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                tr(context, '待压缩视频（${_videos.length} 个）', 'Videos (${_videos.length})'),
                                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            OutlinedButton.icon(
                              key: const ValueKey('batch_config_add_videos'),
                              onPressed: _loadingMore ? null : _addVideos,
                              icon: _loadingMore
                                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                  : const Icon(Icons.add, size: 18),
                              label: Text(tr(context, '添加', 'Add')),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          tr(context, '按列表顺序逐个压缩并保存到「${_outputDirText()}」，上一条没完成时后面的自动排队。', 'Compressed one by one and saved to ${_outputDirText()}; tasks queue up automatically.'),
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 10),
                        if (_videos.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 18),
                            child: Text(tr(context, '还没有选择视频，点击右上角「添加」选择要压缩的视频。', 'No videos yet. Tap Add to select videos.')),
                          )
                        else
                          for (var i = 0; i < _videos.length; i++) _videoRow(i),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                Text(tr(context, '统一压缩参数', 'Compression Settings'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                ResolutionSelector(
                  label: l.resolutionLabel,
                  value: _resolution,
                  sourceWidth: _representative?.metadata.width,
                  sourceHeight: _representative?.metadata.height,
                  onSelected: _onResolutionSelected,
                ),
                if (_resolution == kCustomResolutionValue) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('batch_custom_width'),
                          controller: _widthController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          decoration: InputDecoration(labelText: l.widthLabel, border: const OutlineInputBorder()),
                          onChanged: (v) => _onDimensionEdited(v, true),
                        ),
                      ),
                      IconButton(
                        tooltip: tr(context, '锁定宽高比', 'Lock aspect ratio'),
                        onPressed: () => setState(() => _customAspectLocked = !_customAspectLocked),
                        icon: Icon(_customAspectLocked ? Icons.lock : Icons.lock_open),
                      ),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('batch_custom_height'),
                          controller: _heightController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          decoration: InputDecoration(labelText: l.heightLabel, border: const OutlineInputBorder()),
                          onChanged: (v) => _onDimensionEdited(v, false),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                QualitySelector(
                  selectedIndex: _qualityIndex,
                  isConverting: false,
                  videoShortSide: _resolution > 0 ? _resolution : null,
                  onChanged: (v) => setState(() => _qualityIndex = v),
                ),
                const SizedBox(height: 18),

                Text(tr(context, '音频设置', 'Audio Settings'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('batch_audio_copy'),
                      label: Text(tr(context, '原始（复制流）', 'Keep Original (Copy)')),
                      selected: _audioMode == 'copy',
                      onSelected: (_) => setState(() => _audioMode = 'copy'),
                    ),
                    ChoiceChip(
                      key: const ValueKey('batch_audio_aac'),
                      label: Text(tr(context, '压缩音频 (AAC)', 'AAC Audio')),
                      selected: _audioMode == 'aac',
                      onSelected: (_) => setState(() => _audioMode = 'aac'),
                    ),
                    ChoiceChip(
                      key: const ValueKey('batch_audio_mute'),
                      label: Text(tr(context, '静音', 'Mute')),
                      selected: _audioMode == 'mute',
                      onSelected: (_) => setState(() => _audioMode = 'mute'),
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                Text(tr(context, '视频编码器', 'Video Codec'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'h264', label: Text('H.264 (兼容好)')),
                    ButtonSegment(value: 'h265', label: Text('H.265 (省体积)')),
                  ],
                  selected: {_codec == 'h265' ? 'h265' : 'h264'},
                  onSelectionChanged: (s) => setState(() => _codec = s.first),
                ),
                const SizedBox(height: 10),
                Text(
                  _hardwareAcceleration
                      ? tr(context, '已开启硬件加速：优先调用 MediaCodec 硬件编码器压缩，失败自动回退快速软件编码（veryfast）。', 'Hardware acceleration on: MediaCodec hardware encoders are used first with fast software fallback (veryfast).')
                      : tr(context, '设置中「硬件加速」处于关闭状态，本次使用软件编码（veryfast 快速预设）。', 'Hardware acceleration is off in Settings; software encoding with veryfast preset will be used.'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.4),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${_videos.length} ${tr(context, '个视频', 'videos')}', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                        Text(_targetLabel, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('batch_config_start'),
                    onPressed: _videos.isEmpty || _starting ? null : _start,
                    icon: _starting
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.play_arrow_rounded),
                    label: Text(tr(context, '开始压缩', 'Start')),
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _videoRow(int index) {
    final v = _videos[index];
    final meta = v.metadata;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          CircleAvatar(radius: 14, child: Text('${index + 1}', style: const TextStyle(fontSize: 12))),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(v.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                Text('${meta.width}×${meta.height} · ${_fmtDuration(meta.durationMs)}', style: const TextStyle(fontSize: 11.5, color: Colors.grey)),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 18),
            tooltip: tr(context, '移除', 'Remove'),
            onPressed: () => setState(() => _videos.removeAt(index)),
          ),
        ],
      ),
    );
  }

  String _outputDirText() => tr(context, '你的视频输出目录', 'your video output folder');
}
