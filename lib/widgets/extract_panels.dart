// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter/material.dart';

import '../services/l10n_x.dart';
import '../services/media_extract_builder.dart';
import 'studio_ui.dart';

/// 提取音频选项面板（纯 UI，不直接触碰平台通道）。
class ExtractAudioPanel extends StatelessWidget {
  final AudioExtractOptions options;
  final ValueChanged<AudioExtractOptions> onChanged;
  final bool enabled;
  final bool sourceHasAudio;
  final String? customFolderName;
  final VoidCallback onChooseFolder;
  final VoidCallback onResetFolder;
  final VoidCallback onExtract;

  const ExtractAudioPanel({
    super.key,
    required this.options,
    required this.onChanged,
    required this.enabled,
    required this.sourceHasAudio,
    required this.customFolderName,
    required this.onChooseFolder,
    required this.onResetFolder,
    required this.onExtract,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final opt = options;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudioCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.music_note_rounded, color: theme.colorScheme.primary, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  tr(
                    context,
                    '从视频中分离音轨：支持无损原轨直拷（零重编码）或导出 MP3 / M4A / WAV / FLAC / Opus / AC3。上方时间轴可裁剪片段，音轨多时可只选一条或全部拆成独立文件。长按底部“选择视频”可多选批量提取。',
                    'Extract audio tracks losslessly via Stream Copy or encode to MP3, M4A, WAV, FLAC, Opus and AC3. Use the timeline above to trim a segment; long-press or multi-select for batch extraction.',
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                ),
              ),
            ],
          ),
        ),
        StudioSectionHeader(tr(context, '音频输出格式', 'Audio Format')),
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final f in ExtractAudioFormat.values)
                    ChoiceChip(
                      label: Text(f == ExtractAudioFormat.copy ? '无损直拷' : f.displayName),
                      selected: opt.format == f,
                      onSelected: enabled
                          ? (_) => onChanged(
                                opt.copyWith(
                                  format: f,
                                  bitrateKbps: f.defaultBitrateKbps > 0
                                      ? f.defaultBitrateKbps
                                      : opt.bitrateKbps,
                                ),
                              )
                          : null,
                    ),
                ],
              ),
              if (opt.format.isLosslessCopy) ...[
                const SizedBox(height: 16),
                Text(
                  tr(context, '原编码直接封装，不重编码、零音质损失，速度极快。后缀按原音轨自动匹配。', 'Copies the original codec without re-encoding. Output extension matches the source track codec.'),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ] else ...[
                const SizedBox(height: 20),
                if (opt.format.bitrateChoices.isNotEmpty)
                  StudioOutlinedDropdown<int>(
                    label: tr(context, '音频码率', 'Audio Bitrate'),
                    value: opt.format.bitrateChoices.contains(opt.bitrateKbps)
                        ? opt.bitrateKbps
                        : opt.format.defaultBitrateKbps,
                    items: [
                      for (final b in opt.format.bitrateChoices)
                        StudioDropdownItem(b, '$b kbps'),
                    ],
                    onChanged: (v) => onChanged(opt.copyWith(bitrateKbps: v)),
                  )
                else
                  Text(
                    tr(context, 'WAV 使用 16-bit PCM 无损未压缩编码，文件体积较大。', 'WAV uses uncompressed 16-bit PCM audio.'),
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: StudioOutlinedDropdown<int>(
                        label: tr(context, '声道', 'Channels'),
                        value: opt.channels,
                        items: [
                          StudioDropdownItem(0, tr(context, '原始', 'Original')),
                          StudioDropdownItem(1, 'Mono 1.0'),
                          StudioDropdownItem(2, 'Stereo 2.0'),
                        ],
                        onChanged: (v) => onChanged(opt.copyWith(channels: v)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: StudioOutlinedDropdown<int>(
                        label: tr(context, '采样率', 'Sample Rate'),
                        value: opt.sampleRate,
                        items: [
                          StudioDropdownItem(0, tr(context, '原始', 'Original')),
                          StudioDropdownItem(44100, '44.1 kHz'),
                          StudioDropdownItem(48000, '48 kHz'),
                        ],
                        onChanged: (v) => onChanged(opt.copyWith(sampleRate: v)),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              StudioSwitchRow(
                title: tr(context, '去除元数据', 'Strip Metadata'),
                subtitle: tr(context, '移除 GPS 定位、EXIF 标签与章节元数据', 'Remove GPS location, EXIF tags and chapters'),
                value: opt.stripMetadata,
                onChanged: (v) => onChanged(opt.copyWith(stripMetadata: v)),
              ),
            ],
          ),
        ),
        ExtractOutputFolderRow(
          customFolderName: customFolderName,
          defaultLabel: tr(context, '默认：系统音乐库 Music/VidCraft', 'Default: Music/VidCraft in music library'),
          onChooseFolder: onChooseFolder,
          onResetFolder: onResetFolder,
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: (enabled && sourceHasAudio) ? onExtract : null,
          icon: const Icon(Icons.audio_file_outlined),
          label: Text(
            tr(context, '提取音频', 'Extract Audio'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(54),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
        if (!sourceHasAudio) ...[
          const SizedBox(height: 8),
          Center(
            child: Text(
              tr(context, '所选视频不包含音轨，无法提取音频', 'The selected video has no audio track'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        ],
      ],
    );
  }
}

/// 提取视频选项面板（纯 UI）。
class ExtractVideoPanel extends StatelessWidget {
  final VideoExtractOptions options;
  final ValueChanged<VideoExtractOptions> onChanged;
  final bool enabled;
  final bool trimmed;
  final String? customFolderName;
  final VoidCallback onChooseFolder;
  final VoidCallback onResetFolder;
  final VoidCallback onExtract;

  const ExtractVideoPanel({
    super.key,
    required this.options,
    required this.onChanged,
    required this.enabled,
    required this.trimmed,
    required this.customFolderName,
    required this.onChooseFolder,
    required this.onResetFolder,
    required this.onExtract,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final opt = options;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudioCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.video_file_outlined, color: theme.colorScheme.primary, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  tr(
                    context,
                    '提取纯视频流（默认去除所有音轨，零画质无损直拷），也可按时间轴截取片段、或开启重编码压缩纯视频。若只想剪掉片段又保留声音，可打开下方“保留原音轨”。',
                    'Extract the pure video stream without audio via lossless stream copy, cut a segment from the timeline, or re-encode to compress. Enable “Keep Audio” to cut clips with sound.',
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                ),
              ),
            ],
          ),
        ),
        StudioSectionHeader(tr(context, '视频提取方式', 'Extraction Mode')),
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StudioOutlinedDropdown<String>(
                label: tr(context, '模式', 'Mode'),
                value: opt.streamCopy ? 'copy' : 'encode',
                items: [
                  StudioDropdownItem('copy', tr(context, '无损直拷视频流（推荐）', 'Lossless Stream Copy')),
                  StudioDropdownItem('encode', tr(context, '重编码压缩', 'Re-encode Video')),
                ],
                onChanged: (v) => onChanged(opt.copyWith(streamCopy: v == 'copy')),
              ),
              const SizedBox(height: 8),
              StudioSwitchRow(
                title: tr(context, '保留原音轨', 'Keep Audio'),
                subtitle: tr(context, '关闭为纯视频提取（-an）；开启则保留声音（直拷时若容器限制自动选 MKV）', 'Off: pure video (-an). On: keep audio track (MKV used when needed)'),
                value: opt.keepAudio,
                onChanged: (v) => onChanged(opt.copyWith(keepAudio: v)),
              ),
              if (opt.streamCopy) ...[
                const Divider(height: 24),
                Text(
                  trimmed
                      ? tr(context, '无损直拷裁剪会按最近关键帧对齐切点，速度极快；若需精确到 0.1 秒的帧级剪切，请改用“重编码压缩”。', 'Lossless trimming aligns to nearby keyframes. Choose Re-encode for 0.1s frame-accurate cuts.')
                      : tr(context, '视频流原样复制（含 hvc1/av01 标签自动补齐），不损失任何画质。', 'Video stream copied bit-for-bit with hvc1/av01 compatibility tags.'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.4),
                ),
              ] else ...[
                const SizedBox(height: 8),
                StudioOutlinedDropdown<String>(
                  label: tr(context, '视频编码器', 'Video Codec'),
                  value: opt.videoCodec,
                  items: const [
                    StudioDropdownItem('h264', 'H.264 / AVC (MP4)'),
                    StudioDropdownItem('h265', 'H.265 / HEVC (MP4)'),
                    StudioDropdownItem('av1', 'AV1 (MP4)'),
                  ],
                  onChanged: (v) => onChanged(opt.copyWith(videoCodec: v)),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: StudioOutlinedDropdown<int>(
                        label: tr(context, '画质 CRF', 'Quality CRF'),
                        value: opt.crf,
                        items: [
                          StudioDropdownItem(18, tr(context, '高画质 (18)', 'High (CRF 18)')),
                          StudioDropdownItem(23, tr(context, '均衡 (23)', 'Balanced (CRF 23)')),
                          StudioDropdownItem(28, tr(context, '小体积 (28)', 'Small (CRF 28)')),
                          StudioDropdownItem(33, tr(context, '超小体积 (33)', 'Tiny (CRF 33)')),
                        ],
                        onChanged: (v) => onChanged(opt.copyWith(crf: v)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: StudioOutlinedDropdown<int>(
                        label: tr(context, '分辨率短边', 'Short Side'),
                        value: opt.scaleShortSide,
                        items: [
                          StudioDropdownItem(0, tr(context, '原分辨率', 'Original')),
                          StudioDropdownItem(1080, '1080p'),
                          StudioDropdownItem(720, '720p'),
                          StudioDropdownItem(480, '480p'),
                        ],
                        onChanged: (v) => onChanged(opt.copyWith(scaleShortSide: v)),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    tr(
                      context,
                      '视频硬编由「设置 → 硬件加速」统一控制，开启后优先 MediaCodec 硬编，失败自动回退软编。',
                      'Video hardware encoding follows Settings → Hardware Acceleration (MediaCodec first, software fallback).',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
              StudioSwitchRow(
                title: tr(context, '去除元数据', 'Strip Metadata'),
                subtitle: tr(context, '移除 GPS 定位与 EXIF 隐私元数据', 'Remove GPS location and EXIF privacy metadata'),
                value: opt.stripMetadata,
                onChanged: (v) => onChanged(opt.copyWith(stripMetadata: v)),
              ),
            ],
          ),
        ),
        ExtractOutputFolderRow(
          customFolderName: customFolderName,
          defaultLabel: tr(context, '默认：系统相册 Movies/Video Converter', 'Default: Gallery Movies/Video Converter'),
          onChooseFolder: onChooseFolder,
          onResetFolder: onResetFolder,
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: enabled ? onExtract : null,
          icon: const Icon(Icons.video_file_outlined),
          label: Text(
            tr(context, '提取视频', 'Extract Video'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(54),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
      ],
    );
  }
}

class ExtractOutputFolderRow extends StatelessWidget {
  final String? customFolderName;
  final String defaultLabel;
  final VoidCallback onChooseFolder;
  final VoidCallback onResetFolder;

  const ExtractOutputFolderRow({
    super.key,
    required this.customFolderName,
    required this.defaultLabel,
    required this.onChooseFolder,
    required this.onResetFolder,
  });

  @override
  Widget build(BuildContext context) {
    final custom = customFolderName != null;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        children: [
          Expanded(
            child: Text(
              custom ? tr(context, '输出目录：自定义 $customFolderName', 'Output: Custom $customFolderName') : defaultLabel,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          TextButton(
            onPressed: onChooseFolder,
            child: Text(tr(context, '更改目录', 'Change')),
          ),
          if (custom)
            IconButton(
              icon: const Icon(Icons.restart_alt, size: 20),
              tooltip: tr(context, '恢复默认目录', 'Reset'),
              onPressed: onResetFolder,
            ),
        ],
      ),
    );
  }
}
