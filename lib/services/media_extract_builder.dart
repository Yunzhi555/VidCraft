// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';

import '../models/video_metadata.dart';
import 'ffmpeg_codec_options.dart';
import 'preferences_service.dart';
import 'stream_copy.dart';
import 'video_scale_service.dart';

/// 提取音频的格式选项。
enum ExtractAudioFormat { mp3, m4a, wav, flac, opus, ogg, ac3, copy }

extension ExtractAudioFormatInfo on ExtractAudioFormat {
  String get displayName => switch (this) {
        ExtractAudioFormat.mp3 => 'MP3',
        ExtractAudioFormat.m4a => 'M4A (AAC)',
        ExtractAudioFormat.wav => 'WAV',
        ExtractAudioFormat.flac => 'FLAC',
        ExtractAudioFormat.opus => 'Opus',
        ExtractAudioFormat.ogg => 'OGG',
        ExtractAudioFormat.ac3 => 'AC3',
        ExtractAudioFormat.copy => 'Stream Copy',
      };

  bool get isLosslessCopy => this == ExtractAudioFormat.copy;
  bool get isUncompressed => this == ExtractAudioFormat.wav;

  List<int> get bitrateChoices => switch (this) {
        ExtractAudioFormat.mp3 => const [128, 192, 256, 320],
        ExtractAudioFormat.m4a => const [128, 192, 256],
        ExtractAudioFormat.opus => const [96, 128, 160, 192],
        ExtractAudioFormat.ogg => const [128, 192, 256],
        ExtractAudioFormat.ac3 => const [192, 256, 448, 640],
        _ => const [],
      };

  int get defaultBitrateKbps => switch (this) {
        ExtractAudioFormat.mp3 => 192,
        ExtractAudioFormat.m4a => 192,
        ExtractAudioFormat.opus => 128,
        ExtractAudioFormat.ogg => 192,
        ExtractAudioFormat.ac3 => 256,
        _ => 0,
      };
}

class AudioExtractOptions {
  final ExtractAudioFormat format;
  final int bitrateKbps; // 0 或非法值时回退该格式默认值
  final int channels; // 0=原始声道数，1=单声道，2=立体声
  final int sampleRate; // 0=保持原采样率
  final bool stripMetadata;

  const AudioExtractOptions({
    this.format = ExtractAudioFormat.mp3,
    this.bitrateKbps = 192,
    this.channels = 0,
    this.sampleRate = 0,
    this.stripMetadata = true,
  });

  AudioExtractOptions copyWith({
    ExtractAudioFormat? format,
    int? bitrateKbps,
    int? channels,
    int? sampleRate,
    bool? stripMetadata,
  }) =>
      AudioExtractOptions(
        format: format ?? this.format,
        bitrateKbps: bitrateKbps ?? this.bitrateKbps,
        channels: channels ?? this.channels,
        sampleRate: sampleRate ?? this.sampleRate,
        stripMetadata: stripMetadata ?? this.stripMetadata,
      );

  int get effectiveBitrateKbps {
    final choices = format.bitrateChoices;
    if (choices.isEmpty) return 0;
    if (choices.contains(bitrateKbps)) return bitrateKbps;
    return format.defaultBitrateKbps;
  }
}

class VideoExtractOptions {
  /// true = 无损视频流直拷（-c:v copy，不重编码）；false = 重编码压缩。
  final bool streamCopy;

  /// false = 纯视频去音频（-an）；true = 保留原音轨（直拷模式下若容器不兼容自动改用 MKV）。
  final bool keepAudio;

  /// 重编码编码器：h264 / h265 / av1。
  final String videoCodec;

  /// 重编码 CRF 质量。
  final int crf;

  /// 重编码目标短边像素，0 = 保持原分辨率。
  final int scaleShortSide;

  /// 是否优先使用 MediaCodec 硬件编码（H.264/H.265，非 HDR，失败自动回退软编）。
  final bool hardwareEncoder;

  final bool stripMetadata;

  const VideoExtractOptions({
    this.streamCopy = true,
    this.keepAudio = false,
    this.videoCodec = PreferencesService.videoCodecH264,
    this.crf = 23,
    this.scaleShortSide = 0,
    this.hardwareEncoder = true,
    this.stripMetadata = true,
  });

  VideoExtractOptions copyWith({
    bool? streamCopy,
    bool? keepAudio,
    String? videoCodec,
    int? crf,
    int? scaleShortSide,
    bool? hardwareEncoder,
    bool? stripMetadata,
  }) =>
      VideoExtractOptions(
        streamCopy: streamCopy ?? this.streamCopy,
        keepAudio: keepAudio ?? this.keepAudio,
        videoCodec: videoCodec ?? this.videoCodec,
        crf: crf ?? this.crf,
        scaleShortSide: scaleShortSide ?? this.scaleShortSide,
        hardwareEncoder: hardwareEncoder ?? this.hardwareEncoder,
        stripMetadata: stripMetadata ?? this.stripMetadata,
      );
}

/// 一次提取任务的完整参数包（全部为 ListString，不经字符串切词）。
class ExtractCommandPlan {
  final List<String> arguments;
  final List<String>? fallbackArguments;
  final String extension;

  const ExtractCommandPlan({
    required this.arguments,
    this.fallbackArguments,
    required this.extension,
  });
}

/// 提取音频 / 提取视频的纯函数命令构建器，全部输出参数列表（`List<String>`），
/// 路径中的空格、中文、双引号、反斜杠都作为独立 argv 元素传递，零转义风险。
class MediaExtractBuilder {
  MediaExtractBuilder._();

  /// 无损直拷音频时的安全容器后缀：FFmpeg 可直接写入对应裸流/封装格式。
  static String losslessAudioExtension(String? codec) {
    final fromStreamCopy = StreamCopy.audioOnlyExtension(codec);
    if (fromStreamCopy != null) return fromStreamCopy;
    final c = (codec ?? '').toLowerCase();
    if (c.startsWith('pcm_')) return 'wav';
    if (c == 'eac3') return 'eac3';
    if (c == 'dts') return 'dts';
    // mka（Matroska 音频）几乎能容纳任意音频流，是最稳的兜底。
    return 'mka';
  }

  /// 输出音频文件扩展名（供文件名与 MediaStore MIME 使用）。
  static String audioExtension(
    AudioExtractOptions options, {
    String? sourceAudioCodec,
  }) {
    if (options.format == ExtractAudioFormat.copy) {
      return losslessAudioExtension(sourceAudioCodec);
    }
    return switch (options.format) {
      ExtractAudioFormat.mp3 => 'mp3',
      ExtractAudioFormat.m4a => 'm4a',
      ExtractAudioFormat.wav => 'wav',
      ExtractAudioFormat.flac => 'flac',
      ExtractAudioFormat.opus => 'opus',
      ExtractAudioFormat.ogg => 'ogg',
      ExtractAudioFormat.ac3 => 'ac3',
      ExtractAudioFormat.copy => 'm4a',
    };
  }

  static List<String> _inputArgs(
    String inputPath, {
    required double startSec,
    required double endSec,
  }) {
    final args = <String>[];
    if (startSec > 0.001) {
      args.addAll(['-ss', startSec.toStringAsFixed(3)]);
    }
    if (endSec > startSec + 0.001) {
      args.addAll(['-t', (endSec - startSec).toStringAsFixed(3)]);
    }
    args.addAll(['-i', inputPath]);
    return args;
  }

  static List<String> _metadataArgs(bool stripMetadata) =>
      stripMetadata ? const ['-map_metadata', '-1', '-map_chapters', '-1'] : const [];

  /// 构建单条音轨的提取参数列表。
  ///
  /// [trackIndex] 为源文件中第几条音轨（从 0 开始），`trackCodec` 是该音轨编码名
  /// （用于 Stream Copy 后缀匹配与 Opus 布局判断）。提取多音轨时由外层为每条音轨
  /// 各调用一次生成独立文件，避免 MP3 等格式塞入多条音轨导致无法播放。
  static ExtractCommandPlan buildAudio({
    required String inputPath,
    required String outputPath,
    required AudioExtractOptions options,
    required double startSec,
    required double endSec,
    int trackIndex = 0,
    String? trackCodec,
    int trackChannels = 0,
  }) {
    final input = _inputArgs(inputPath, startSec: startSec, endSec: endSec);
    final mapArgs = ['-map', '0:a:$trackIndex', '-vn'];
    final meta = _metadataArgs(options.stripMetadata);

    if (options.format == ExtractAudioFormat.copy) {
      final ext = audioExtension(options, sourceAudioCodec: trackCodec);
      final args = [
        ...input,
        ...mapArgs,
        '-c:a', 'copy',
        '-avoid_negative_ts', 'make_zero',
        ...meta,
        '-y', outputPath,
      ];
      return ExtractCommandPlan(arguments: args, extension: ext);
    }

    final ext = audioExtension(options);
    final encoder = switch (options.format) {
      ExtractAudioFormat.mp3 => 'libmp3lame',
      ExtractAudioFormat.m4a => 'aac',
      ExtractAudioFormat.wav => 'pcm_s16le',
      ExtractAudioFormat.flac => 'flac',
      ExtractAudioFormat.opus => 'libopus',
      ExtractAudioFormat.ogg => 'libvorbis',
      ExtractAudioFormat.ac3 => 'ac3',
      ExtractAudioFormat.copy => 'aac',
    };

    final args = <String>[...input, ...mapArgs, '-c:a', encoder];
    final bitrate = options.effectiveBitrateKbps;
    if (bitrate > 0 && !options.format.isUncompressed) {
      args.addAll(['-b:a', '${bitrate}k']);
    }
    if (options.channels == 1 || options.channels == 2) {
      args.addAll(['-ac', '${options.channels}']);
    } else if (options.format == ExtractAudioFormat.opus && trackChannels > 2) {
      // libopus 不支持部分 5.1(side) 布局时先收敛到标准布局。
      args.addAll([
        '-af',
        'aformat=channel_layouts=mono|stereo|3.0|quad|5.0|5.1|6.1|7.1',
      ]);
    }
    if (options.sampleRate == 44100 || options.sampleRate == 48000) {
      args.addAll(['-ar', '${options.sampleRate}']);
    }
    args.addAll([...meta, '-y', outputPath]);
    return ExtractCommandPlan(arguments: args, extension: ext);
  }

  /// 无损直拷视频流的输出容器选择（按编码与音轨兼容性选择 mp4 或 mkv）。
  static String videoCopyContainer({
    required String? sourceVideoCodec,
    required bool keepAudio,
    String? sourceAudioCodec,
  }) {
    final vc = (sourceVideoCodec ?? '').toLowerCase();
    final ac = (sourceAudioCodec ?? '').toLowerCase();
    const mp4VideoCodecs = {'h264', 'hevc', 'av1', 'mpeg4'};
    if (!keepAudio) {
      return mp4VideoCodecs.contains(vc) ? 'mp4' : 'mkv';
    }
    // 保留音轨且直拷时，只有 MP4 原生友好的组合才放进 MP4，否则统一进 MKV 最稳妥。
    final mp4AudioOk = const {'aac', 'mp3'}.contains(ac);
    if (mp4VideoCodecs.contains(vc) && mp4AudioOk) return 'mp4';
    return 'mkv';
  }

  static String videoReencodeContainer(String videoCodec) =>
      videoCodec == 'vp9' ? 'mkv' : 'mp4';

  /// 硬件编码器的目标码率估算（MediaCodec 不支持 CRF，必须给 -b:v）。
  static int estimateHardwareBitrateKbps(int shortSide, bool isH265) {
    final base = switch (shortSide) {
      >= 2160 => 24000,
      >= 1440 => 14000,
      >= 1080 => 8500,
      >= 720 => 5000,
      >= 480 => 2500,
      _ => 1600,
    };
    return isH265 ? (base * 0.62).round() : base;
  }

  /// 构建提取视频（纯视频流去音频 / 保留音轨 / 重编码）的参数列表与硬编失败回退参数。
  static ExtractCommandPlan buildVideo({
    required String inputPath,
    required String outputPath,
    required VideoMetadata metadata,
    required VideoExtractOptions options,
    required double startSec,
    required double endSec,
  }) {
    final trimmedInput = _inputArgs(
      inputPath,
      startSec: startSec,
      endSec: endSec,
    );
    final meta = _metadataArgs(options.stripMetadata);

    if (options.streamCopy) {
      final container = videoCopyContainer(
        sourceVideoCodec: metadata.videoCodec,
        keepAudio: options.keepAudio,
        sourceAudioCodec: metadata.audioCodec,
      );
      final args = <String>[
        ...trimmedInput,
        '-map', '0:V:0',
        '-c:v', 'copy',
        if (metadata.videoCodec == 'hevc' && (container == 'mp4' || container == 'mov'))
          ...['-tag:v', 'hvc1'],
        if (metadata.videoCodec == 'av1' && (container == 'mp4' || container == 'mov'))
          ...['-tag:v', 'av01'],
        if (options.keepAudio) ...[
          '-map', '0:a?',
          '-c:a', 'copy',
        ] else
          ...['-an'],
        if (startSec > 0.001) ...['-avoid_negative_ts', 'make_zero'],
        ...meta,
        '-y', outputPath,
      ];
      return ExtractCommandPlan(arguments: args, extension: container);
    }

    // 重编码纯视频
    final codec = options.videoCodec;
    final isH265 = codec == PreferencesService.videoCodecH265;
    final keepHdr = metadata.isHdr && FfmpegCodecOptions.supportsHdr(codec);
    final container = videoReencodeContainer(codec);

    final canHardware = options.hardwareEncoder &&
        !metadata.isHdr &&
        (codec == PreferencesService.videoCodecH264 || isH265) &&
        (container == 'mp4' || container == 'mov' || container == 'ts');

    final shortSide = options.scaleShortSide > 0
        ? options.scaleShortSide
        : VideoScaleService.sourceShortSide(metadata.width, metadata.height);
    final String? vfFilter = (options.scaleShortSide > 0 || (!keepHdr && metadata.isHdr))
        ? VideoScaleService.standardFilter(
            shortSide,
            hdrTransfer: keepHdr ? null : metadata.hdrTransfer,
          )
        : null;

    final audioArgs = options.keepAudio
        ? (metadata.audioCodec == 'aac' ? ['-map', '0:a:0?', '-c:a', 'copy'] : ['-map', '0:a:0?', '-c:a', 'aac', '-b:a', '192k'])
        : ['-an'];

    List<String> buildFor(String path, bool hardware) {
      final inArgs = _inputArgs(path, startSec: startSec, endSec: endSec);
      final encoder = hardware
          ? (isH265 ? 'hevc_mediacodec' : 'h264_mediacodec')
          : FfmpegCodecOptions.videoEncoder(codec);

      final args = <String>[...inArgs, '-map', '0:V:0'];
      if (vfFilter != null && !hardware) {
        args.addAll(['-vf', vfFilter]);
      } else if (vfFilter != null && hardware) {
        // 硬编只需缩放时仍可附加轻量 scale；涉及 HDR tonemap 时 canHardware=false 不会走到这。
        args.addAll(['-vf', vfFilter]);
      }
      args.addAll(['-c:v', encoder]);
      if (hardware) {
        final kbps = estimateHardwareBitrateKbps(shortSide, isH265);
        args.addAll(['-b:v', '${kbps}k']);
        args.addAll(
          FFmpegKitConfig.parseArguments(
            FfmpegCodecOptions.hardwareEncoderArguments(fps: 0),
          ),
        );
        args.addAll(['-pix_fmt', 'yuv420p']);
      } else {
        final tag = FfmpegCodecOptions.codecTagArguments(codec, container);
        if (tag.isNotEmpty) args.addAll(FFmpegKitConfig.parseArguments(tag));
        args.addAll(
          FFmpegKitConfig.parseArguments(
            FfmpegCodecOptions.videoEncoderArguments(codec, hdr: keepHdr),
          ),
        );
        if (keepHdr) {
          args.addAll(
            FFmpegKitConfig.parseArguments(
              FfmpegCodecOptions.hdrArguments(metadata.hdrTransfer!),
            ),
          );
        } else {
          args.addAll(['-pix_fmt', 'yuv420p']);
        }
        args.addAll(
          FFmpegKitConfig.parseArguments(
            FfmpegCodecOptions.videoQualityArguments(
              codec: codec,
              bitrateMode: 'crf',
              crf: options.crf,
              targetBitrateKbps: 0,
            ),
          ),
        );
      }
      args.addAll([...audioArgs, ...meta, '-y', outputPath]);
      return args;
    }

    final primary = buildFor(inputPath, canHardware);
    // fallback 使用调用方另外传入的新输入参数时，由 ExtractRunScreen 重新构建参数列表。
    return ExtractCommandPlan(
      arguments: primary,
      extension: container,
      fallbackArguments: canHardware ? buildFor(inputPath, false) : null,
    );
  }

  /// 硬编回退时基于新的 `saf:` 输入参数生成纯软件参数列表（把 `-i` 后紧跟着的输入参数替换掉）。
  static List<String> replaceInputPath(List<String> args, String newInputPath) {
    final copy = List<String>.of(args);
    final iIdx = copy.lastIndexOf('-i');
    if (iIdx >= 0 && iIdx + 1 < copy.length) {
      copy[iIdx + 1] = newInputPath;
    }
    return copy;
  }

  static String normalizeVideoCodecForFileName(String container) =>
      container == 'mkv' ? 'mkv' : container;
}
