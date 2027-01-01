// Copyright (C) 2026 Androho Software info@androho.com
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math';

import '../models/burn_in_subtitle.dart';
import '../models/expert_settings.dart';
import '../models/quality_option.dart';
import '../models/video_metadata.dart';
import 'ffmpeg_codec_options.dart';
import 'media_format_compatibility.dart';
import 'output_size_estimator.dart';
import 'preferences_service.dart';
import 'stream_copy.dart';
import 'video_quality_scale.dart';
import 'video_scale_service.dart';

/// Einstellungen des Normal-Modus für einen Auftrag.
class NormalConversionSettings {
  final QualityOption quality;

  /// App-weite Codec-Einstellung. Für eine HDR-Quelle weicht der Auftrag
  /// selbst aus, siehe [ConversionJobBuilder.normalVideoCodec].
  final String videoCodec;
  final bool muted;
  final bool audioOnly;

  /// 目标分辨率短边：0 = 原始分辨率（默认），>0 = 对应短边档位；
  /// null 为兼容旧调用方回退到 [quality] 自带的 shortSide。
  final int? targetShortSide;

  /// 自定义输出框（>0 时优先于 [targetShortSide]）。
  final int customWidth;
  final int customHeight;

  /// 音频复制流（默认 true）；与 mp4 不兼容的音轨自动回退 AAC。
  final bool copyAudio;

  /// 优先使用 MediaCodec 硬件编码（H.264/H.265 SDR → MP4），失败回退软编。
  /// 构建器默认 false 以保持纯函数测试可预期；界面层从设置读取（默认开启）。
  final bool hardwareEncoder;

  /// 普通模式软编（或硬编失败回退软编）专用速度预设；null 时沿用 [speedPreset]。
  final String? softwarePreset;

  const NormalConversionSettings({
    required this.quality,
    required this.videoCodec,
    this.muted = false,
    this.audioOnly = false,
    this.targetShortSide,
    this.customWidth = 0,
    this.customHeight = 0,
    this.copyAudio = true,
    this.hardwareEncoder = false,
    this.softwarePreset,
  });
}

/// Ein fertig gebauter FFmpeg-Auftrag.
class ConversionJob {
  final String command;

  /// Derselbe Auftrag mit dem Software-Encoder, nur wenn [command] über den
  /// Hardware-Encoder läuft.
  final String? fallbackCommand;
  final String outputPath;

  /// Länge der Ausgabe, beim Trimmen also des Ausschnitts.
  final double totalDurationMs;

  /// Name zum Speichern (Speichern-Dialog bei Audio, Benachrichtigung).
  final String defaultFileName;

  const ConversionJob({
    required this.command,
    required this.fallbackCommand,
    required this.outputPath,
    required this.totalDurationMs,
    required this.defaultFileName,
  });

  bool get isAudioOutput =>
      audioExtensions.contains(defaultFileName.split('.').last.toLowerCase());

  // ac3 entsteht bei „Nur Audio“ mit AC3 im Expertenmodus, flac nur beim
  // Kopieren.
  static const audioExtensions = {
    'mp3',
    'm4a',
    'opus',
    'aac',
    'ogg',
    'ac3',
    'flac',
  };
}

/// Baut den FFmpeg-Befehl für einen Auftrag aus Quelle und Einstellungen.
///
/// Rein und ohne Plattformzugriff, damit Einzel- und Batch-Konvertierung
/// denselben Befehl bauen und er sich testen lässt. Alles, was Dateien oder
/// FFmpegKit braucht (saf-Verweise, Untertitel-Spur zuschneiden), erledigt der
/// Aufrufer vorher und gibt nur das Ergebnis herein.
///
/// Die vier Zweige (Experte Audio/Video, Normal Audio/Video) müssen beim
/// Hinzufügen einer Video-Option gemeinsam angepasst werden.
class ConversionJobBuilder {
  const ConversionJobBuilder._();

  /// Der Codec, mit dem im Normal-Modus tatsächlich encodiert wird: bei einer
  /// HDR-Quelle weicht H.264 auf H.265 aus, sonst bliebe nur Tonemapping nach
  /// SDR. Nur für den laufenden Auftrag — die Einstellung wird nicht verändert.
  static String normalVideoCodec(String preferredCodec, VideoMetadata meta) {
    if (!meta.isHdr) return preferredCodec;
    if (FfmpegCodecOptions.supportsHdr(preferredCodec)) return preferredCodec;
    return PreferencesService.videoCodecH265;
  }

  /// Bleibt die Quelle bei diesem Codec in HDR, statt getonemappt zu werden?
  static bool keepsHdr(VideoMetadata meta, String codec) =>
      meta.isHdr && FfmpegCodecOptions.supportsHdr(codec);

  /// Überträgt Expert-Einstellungen auf ein anderes Video als das, an dem sie
  /// gewählt wurden (Batch).
  ///
  /// `width`/`height` in [ExpertSettings] sind absolute Maße, die die
  /// Oberfläche aus dem geladenen Video errechnet. Für ein anderes Video
  /// zählt stattdessen die Absicht: Auflösungsstufe, Seitenverhältnis und
  /// Anpassung, wie in `ExpertControls._applyFrame`. Sonst landete ein
  /// Hochkant-Video mit der 1080p-Stufe eines Querformat-Videos als
  /// 1920×1080 mit Balken. Nur freie Maße ohne Kette
  /// ([ExpertSettings.aspectCustom]) gelten wörtlich für alle Videos.
  ///
  /// Kanäle, die die Quelle nicht hat, fallen auf „Original“ zurück, wie es
  /// die Oberfläche beim Laden eines Videos tut (kein Hochmischen auf 5.1).
  static ExpertSettings resolveExpertSettings(
    ExpertSettings settings,
    VideoMetadata meta,
  ) {
    var resolved = settings;
    final custom = settings.resolutionPreset == ExpertSettings.customResolution;
    final keepsAbsolute =
        settings.aspectRatio == ExpertSettings.aspectCustom ||
        (custom && (settings.width <= 0 || settings.height <= 0));
    if (!keepsAbsolute) {
      final (width, height) = VideoScaleService.expertFrameDimensions(
        sourceWidth: meta.width,
        sourceHeight: meta.height,
        shortSide: custom
            ? min(settings.width, settings.height)
            : settings.resolutionPreset,
        aspectRatio: VideoScaleService.aspectRatioValue(settings.aspectRatio),
        fitMode: settings.fitMode,
      );
      resolved = resolved.copyWith(width: width, height: height);
    }
    final sourceChannels = meta.audioChannels;
    if ((settings.audioChannels == 6 && sourceChannels < 6) ||
        (settings.audioChannels == 2 && sourceChannels == 1)) {
      resolved = resolved.copyWith(audioChannels: 0);
    }
    return resolved;
  }

  /// Läuft der Auftrag über den Hardware-Encoder? Dann braucht der Aufrufer
  /// einen zweiten saf-Verweis für den Ersatzlauf ([build] `fallbackInput`).
  static bool usesHardwareEncoder({
    required bool expertMode,
    required ExpertSettings expert,
    required VideoMetadata metadata,
    NormalConversionSettings? normal,
    bool globalHardwareAcceleration = false,
  }) {
    if (!expertMode) {
      return _normalUsesHardwareEncoder(normal, metadata);
    }
    final resolved = StreamCopy.resolve(expert, metadata);
    return !resolved.audioOnly &&
        !resolved.copyVideo &&
        FfmpegCodecOptions.usesHardwareEncoder(
          codec: resolved.videoCodec,
          container: resolved.container,
          // 硬件加速只有设置页一个总开关：专家设置里的旧字段一律不再生效，
          // 避免两套开关互相覆盖、界面与实际命令不一致。
          hardwareEncoder: globalHardwareAcceleration,
          hdrSource: metadata.isHdr,
        );
  }

  static bool _normalUsesHardwareEncoder(
    NormalConversionSettings? normal,
    VideoMetadata metadata,
  ) {
    if (normal == null || normal.audioOnly || !normal.hardwareEncoder) {
      return false;
    }
    if (metadata.isHdr) return false;
    final codec = normalVideoCodec(normal.videoCodec, metadata);
    return codec == PreferencesService.videoCodecH264 ||
        codec == PreferencesService.videoCodecH265;
  }

  /// [input] ist das Eingabe-Argument (siehe `VideoSource.ffmpegArgument`),
  /// [fallbackInput] ein eigenes für den Ersatzlauf; ohne ihn gibt es keinen.
  /// [trackSubtitlePath] ist die zugeschnittene Spur-Datei, wenn [subtitle] als
  /// Spur statt fest eingebettet wird. Das gibt es nur im Expertenmodus, der
  /// Normal-Modus brennt immer mit der Standarddarstellung ein.
  /// [startsAtKeyframe]: [startSec] ist ein Keyframe aus dem `KeyframeFinder`
  /// und gilt nur, wenn das Video kopiert wird.
  /// [timestampMs] macht den Cache-Namen von Audio-Ausgaben eindeutig.
  static ConversionJob build({
    required VideoMetadata metadata,
    required bool expertMode,
    required ExpertSettings expert,
    required NormalConversionSettings normal,
    required String input,
    String? fallbackInput,
    required String outputDir,
    required String baseName,
    required String convertedPrefix,
    required double startSec,
    required double endSec,
    required int timestampMs,
    BurnInSubtitle? subtitle,
    String? trackSubtitlePath,
    bool startsAtKeyframe = false,
    bool stripMetadata = false,
    String? speedPreset,
    String? namingStrategy,
    String customSuffix = '_custom',
    bool globalHardwareAcceleration = false,
  }) {
    if (expertMode ? expert.audioOnly : normal.audioOnly) {
      metadata = metadata.forAudioOnly;
    }
    expert = StreamCopy.resolve(expert, metadata);
    // Nur bei mehreren Tonspuren, siehe encodeStreamMap.
    final audioMap = FfmpegCodecOptions.audioStreamMap(
      metadata,
      optional: false,
    );
    final audioOnlyMap = metadata.hasSeveralAudioTracks ? '$audioMap ' : '';
    final copiesFromKeyframe =
        expertMode && expert.copyVideo && startsAtKeyframe;
    if (copiesFromKeyframe) {
      startSec = max(0, startSec - FfmpegCodecOptions.keyframeMarginSec);
    }
    // Länge der Ausgabe, nicht der Quelle: Mit -ss/-to (vor oder hinter -i)
    // beginnt die Zeit in FFmpegs Statistik bei 0 und endet bei
    // endSec - startSec. Mit
    // der vollen Länge blieben Fortschritt, Restzeit und Hochrechnung der
    // Endgröße beim Trimmen um den Faktor Gesamt/Ausschnitt daneben.
    final totalDurationMs = (endSec - startSec) * 1000.0;
    final trimmedInput = FfmpegCodecOptions.trimmedInput(
      input,
      startSec: startSec,
      endSec: endSec,
    );

    final String command;
    final String outputPath;
    String? fallbackCommand;

    if (expertMode) {
      if (expert.audioOnly) {
        // ── Expert: nur Audio extrahieren ─────────────────────────────────
        final ext = expert.copyAudio
            ? StreamCopy.audioOnlyExtension(metadata.audioCodec)!
            : FfmpegCodecOptions.audioOnlyExtension(expert.audioCodec);
        outputPath = '$outputDir/converted_$timestampMs.$ext';
        final encoderName = FfmpegCodecOptions.audioEncoder(expert.audioCodec);
        final channelOptAudio = expert.audioChannels > 0
            ? '-ac ${expert.audioChannels}'
            : _opusLayout(expert, metadata);
        final audioArguments = expert.copyAudio
            ? '$audioMap -c:a copy'
            : '$audioOnlyMap-c:a $encoderName '
                  '-b:a ${expert.audioBitrate}k $channelOptAudio';
        command = '$trimmedInput -vn $audioArguments -y "$outputPath"';
      } else {
        // ── Expert: Video konvertieren ────────────────────────────────────
        final subtitleAsTrack = subtitle != null && trackSubtitlePath != null;
        final burnsInSubtitle = subtitle != null && !subtitleAsTrack;
        outputPath = '$outputDir/$baseName.${expert.container}';
        final scaleGraph = VideoScaleService.expertGraph(
          width: expert.width,
          height: expert.height,
          fitMode: expert.fitMode,
          sourceWidth: metadata.width,
          sourceHeight: metadata.height,
        );
        final hdr = keepsHdr(metadata, expert.videoCodec);
        final (frameWidth, frameHeight) =
            OutputSizeEstimator.expertOutputDimensions(metadata, expert);
        final vfFilter = VideoScaleService.filterArgument(
          scaleGraph,
          hdrTransfer: hdr ? null : metadata.hdrTransfer,
          subtitleFilter: subtitle == null || subtitleAsTrack
              ? null
              : VideoScaleService.subtitleGraph(
                  subtitle.path,
                  subtitle.format,
                  forceStyle: VideoScaleService.srtForceStyle(
                    textSize: expert.subtitleTextSize,
                    position: expert.subtitlePosition,
                    background: expert.subtitleBackground,
                    frameWidth: frameWidth,
                    frameHeight: frameHeight,
                  ),
                ),
        );
        final pixelFormatOpt = hdr
            ? FfmpegCodecOptions.hdrArguments(metadata.hdrTransfer!)
            : '-pix_fmt yuv420p';
        final fpsOpt = expert.fps != 0 ? '-r ${expert.fps}' : '';
        final encoderName = FfmpegCodecOptions.audioEncoder(expert.audioCodec);
        final channelOpt = expert.audioChannels > 0
            ? '-ac ${expert.audioChannels}'
            : _opusLayout(expert, metadata);
        final audioOpt = expert.audioBitrate == 0
            ? '-an'
            : expert.copyAudio
            ? '-c:a copy'
            : '-c:a $encoderName -b:a ${expert.audioBitrate}k $channelOpt';
        // Die Spur-Variante bringt ihre Zuordnung selbst mit.
        final streamMap = subtitleAsTrack
            ? ''
            : expert.copyVideo || expert.copyAudio
            ? '${FfmpegCodecOptions.copyStreamMap(metadata)} '
            : _spaced(
                FfmpegCodecOptions.encodeStreamMap(
                  metadata,
                  container: expert.container,
                ),
              );
        final hardware = usesHardwareEncoder(
          expertMode: true,
          expert: expert,
          metadata: metadata,
          globalHardwareAcceleration: globalHardwareAcceleration,
        );
        final codecTagOpt = FfmpegCodecOptions.codecTagArguments(
          expert.videoCodec,
          expert.container,
        );
        String buildCommand({required bool hardware, required String input}) {
          final videoCodec = FfmpegCodecOptions.videoEncoder(
            expert.videoCodec,
            hardware: hardware,
          );
          // Der Hardware-Encoder kann nur Bitrate. Der Rückfall auf libx265
          // behält dieselbe Zielbitrate, damit die Datei so groß wird wie
          // erwartet.
          // 硬编只认码率；若用户处于 CRF 模式，则按目标分辨率与 CRF 推算合适码率。
          final hwBitrate = expert.bitrateMode == 'bitrate' && expert.targetBitrateKbps > 0
              ? expert.targetBitrateKbps
              : FfmpegCodecOptions.normalHardwareBitrateKbps(
                  outputShortSide: min(frameWidth, frameHeight) > 0 ? min(frameWidth, frameHeight) : 720,
                  crf: expert.crf,
                  isH265: expert.videoCodec == MediaFormatCompatibility.videoCodecH265,
                );
          final qualityOpt = FfmpegCodecOptions.videoQualityArguments(
            codec: expert.videoCodec,
            bitrateMode: hardware ? 'bitrate' : expert.bitrateMode,
            crf: expert.crf,
            targetBitrateKbps: hardware ? hwBitrate : expert.targetBitrateKbps,
          );
          final encoderOpt = hardware
              ? FfmpegCodecOptions.hardwareEncoderArguments(fps: expert.fps)
              : FfmpegCodecOptions.videoEncoderArguments(
                  expert.videoCodec,
                  hdr: hdr,
                );
          final inputOpt = subtitleAsTrack
              ? FfmpegCodecOptions.subtitleTrackArguments(
                  input: input,
                  subtitlePath: trackSubtitlePath,
                  startSec: startSec,
                  endSec: endSec,
                  container: expert.container,
                  format: subtitle.format,
                  audioMap: FfmpegCodecOptions.audioStreamMap(metadata),
                )
              : FfmpegCodecOptions.trimmedInput(
                  input,
                  startSec: startSec,
                  endSec: endSec,
                  // Eingebrannte Untertitel laufen sonst um den Start
                  // verschoben, siehe trimmedInput.
                  seekBeforeInput: !burnsInSubtitle,
                );
          if (expert.copyVideo) {
            final videoArguments = FfmpegCodecOptions.copyVideoArguments(
              sourceCodec: metadata.videoCodec,
              container: expert.container,
              atKeyframe: copiesFromKeyframe,
            );
            return '$inputOpt $streamMap$videoArguments $audioOpt '
                '-y "$outputPath"';
          }
          return '$inputOpt $streamMap$vfFilter '
              '-c:v $videoCodec $codecTagOpt $encoderOpt $pixelFormatOpt '
              '$qualityOpt $fpsOpt $audioOpt -y "$outputPath"';
        }

        command = buildCommand(hardware: hardware, input: input);
        if (hardware && fallbackInput != null) {
          fallbackCommand = buildCommand(hardware: false, input: fallbackInput);
        }
      }
    } else if (normal.audioOnly) {
      // ── Normal: nur Audio extrahieren (MP3 192k) ────────────────────────
      outputPath = '$outputDir/converted_$timestampMs.mp3';
      command =
          '$trimmedInput '
          '-vn $audioOnlyMap-c:a libmp3lame -b:a 192k -y "$outputPath"';
    } else {
      // ── Normal: Video konvertieren ────────────────────────────────────
      final quality = normal.quality;
      final selectedVideoCodec = normalVideoCodec(normal.videoCodec, metadata);
      outputPath = '$outputDir/$baseName.mp4';
      final hdr = keepsHdr(metadata, selectedVideoCodec);
      final effectiveShortSide = normal.targetShortSide ?? quality.shortSide;
      final hasCustomBox = normal.customWidth > 0 && normal.customHeight > 0;
      final (
        frameWidth,
        frameHeight,
      ) = hasCustomBox
          ? VideoScaleService.customBoxDimensions(
              sourceWidth: metadata.width,
              sourceHeight: metadata.height,
              maxWidth: normal.customWidth,
              maxHeight: normal.customHeight,
            )
          : VideoScaleService.estimatedStandardDimensions(
              sourceWidth: metadata.width,
              sourceHeight: metadata.height,
              targetShortSide: effectiveShortSide,
            );
      final scaleGraph = hasCustomBox
          ? (frameWidth > 0 && frameHeight > 0
                ? 'scale=$frameWidth:$frameHeight:reset_sar=1'
                : '')
          : (effectiveShortSide > 0
                ? VideoScaleService.standardGraph(effectiveShortSide)
                : '');
      const style = ExpertSettings();
      final vfFilter = VideoScaleService.filterArgument(
        scaleGraph,
        hdrTransfer: hdr ? null : metadata.hdrTransfer,
        subtitleFilter: subtitle == null
            ? null
            : VideoScaleService.subtitleGraph(
                subtitle.path,
                subtitle.format,
                forceStyle: VideoScaleService.srtForceStyle(
                  textSize: style.subtitleTextSize,
                  position: style.subtitlePosition,
                  background: style.subtitleBackground,
                  frameWidth: frameWidth,
                  frameHeight: frameHeight,
                ),
              ),
      );
      final audioCopy =
          normal.copyAudio &&
          metadata.hasAudio &&
          (metadata.audioCodec == null ||
              StreamCopy.canCopyAudio(metadata, 'mp4'));
      final audioOpt = normal.muted
          ? '-an'
          : audioCopy
          ? '-c:a copy'
          : '-c:a aac -b:a 128k';
      // Die CRF-Werte der Qualitätsstufen sind auf x264 geeicht. H.265 braucht
      // rund 5 Stufen mehr für dasselbe Bild, AV1 arbeitet auf einer anderen
      // Skala (0–63) und wird deshalb umgerechnet.
      final videoCrf = switch (selectedVideoCodec) {
        PreferencesService.videoCodecH265 => (quality.crf + 5).clamp(0, 51),
        PreferencesService.videoCodecAv1 => VideoQualityScale.convertCrf(
          quality.crf,
          fromCodec: PreferencesService.videoCodecH264,
          toCodec: PreferencesService.videoCodecAv1,
        ),
        _ => quality.crf,
      };
      final codecTagOpt = FfmpegCodecOptions.codecTagArguments(
        selectedVideoCodec,
        'mp4',
      );
      final softwareQualityOpt = FfmpegCodecOptions.videoQualityArguments(
        codec: selectedVideoCodec,
        bitrateMode: 'crf',
        crf: videoCrf,
        targetBitrateKbps: 0,
      );
      final streamMap = FfmpegCodecOptions.encodeStreamMap(
        metadata,
        container: 'mp4',
      );
      final graphAndMap = [streamMap, vfFilter]
          .where((s) => s.isNotEmpty)
          .join(' ');
      final hardware = _normalUsesHardwareEncoder(normal, metadata);
      final outShortSide = hasCustomBox
          ? min(frameWidth, frameHeight)
          : (effectiveShortSide > 0 ? effectiveShortSide : min(metadata.width, metadata.height));
      final hwBitrateKbps = FfmpegCodecOptions.normalHardwareBitrateKbps(
        outputShortSide: outShortSide,
        crf: quality.crf,
        isH265: selectedVideoCodec == PreferencesService.videoCodecH265,
      );

      String buildNormalCommand({
        required bool hw,
        required String inputArg,
      }) {
        // Bewusst kein -r: die Bildrate der Quelle bleibt erhalten.
        final inputOpt = FfmpegCodecOptions.trimmedInput(
          inputArg,
          startSec: startSec,
          endSec: endSec,
          seekBeforeInput: subtitle == null,
        );
        if (hw) {
          final hwEncoder = FfmpegCodecOptions.videoEncoder(
            selectedVideoCodec,
            hardware: true,
          );
          final hwArgs = [
            inputOpt,
            if (graphAndMap.isNotEmpty) graphAndMap,
            '-c:v $hwEncoder',
            codecTagOpt,
            FfmpegCodecOptions.hardwareEncoderArguments(fps: 0),
            '-pix_fmt yuv420p',
            '-b:v ${hwBitrateKbps}k',
            audioOpt,
            '-y "$outputPath"',
          ].where((s) => s.trim().isNotEmpty).join(' ');
          return hwArgs;
        }
        final videoEncoder = FfmpegCodecOptions.videoEncoder(selectedVideoCodec);
        final pixelFormatOpt = hdr
            ? FfmpegCodecOptions.hdrArguments(metadata.hdrTransfer!)
            : '-pix_fmt yuv420p';
        final encoderOpt = FfmpegCodecOptions.videoEncoderArguments(
          selectedVideoCodec,
          hdr: hdr,
        );
        return [
          inputOpt,
          if (graphAndMap.isNotEmpty) graphAndMap,
          '-c:v $videoEncoder',
          codecTagOpt,
          encoderOpt,
          pixelFormatOpt,
          softwareQualityOpt,
          audioOpt,
          '-y "$outputPath"',
        ].where((s) => s.trim().isNotEmpty).join(' ');
      }

      command = buildNormalCommand(hw: hardware, inputArg: input);
      if (hardware && fallbackInput != null) {
        fallbackCommand = buildNormalCommand(
          hw: false,
          inputArg: fallbackInput,
        );
      }
    }

    final ext = outputPath.split('.').last;
    final extraFlags = StringBuffer();
    if (stripMetadata) extraFlags.write('-map_metadata -1 ');
    final commandPreset = expertMode
        ? (fallbackCommand != null ? 'veryfast' : speedPreset)
        : (normal.softwarePreset ?? speedPreset);
    final decoratedCommand = _insertBeforeOutput(command, extraFlags.toString(), commandPreset);
    final decoratedFallback = fallbackCommand == null
        ? null
        : _insertBeforeOutput(fallbackCommand, extraFlags.toString(), commandPreset);
    final fileBase = namingStrategy == null
        ? null
        : PreferencesService.applyNamingStrategy(
            baseName,
            namingStrategy,
            customSuffix: customSuffix,
            timestampMs: timestampMs,
          );
    return ConversionJob(
      command: decoratedCommand,
      fallbackCommand: decoratedFallback,
      outputPath: outputPath,
      totalDurationMs: totalDurationMs,
      defaultFileName: fileBase != null
          ? '$fileBase.$ext'
          : '$convertedPrefix$baseName.$ext',
    );
  }


  /// 在 `-y "输出路径"` 前插入输出级参数；`-preset` 只加给 x264/x265 软编分支。
  static String _insertBeforeOutput(
    String command,
    String extraFlags,
    String? speedPreset,
  ) {
    var flags = extraFlags;
    if (speedPreset != null &&
        (command.contains('-c:v libx264') || command.contains('-c:v libx265'))) {
      flags += '-preset $speedPreset ';
    }
    if (flags.isEmpty) return command;
    final idx = command.lastIndexOf('-y "');
    if (idx < 0) return command;
    return '${command.substring(0, idx)}$flags${command.substring(idx)}';
  }

  static String _spaced(String argument) =>
      argument.isEmpty ? '' : '$argument ';

  /// Nur wo es nötig ist: Mono und Stereo nimmt libopus immer an.
  static String _opusLayout(ExpertSettings expert, VideoMetadata metadata) {
    final surround = metadata.keepsAllAudioTracks
        ? metadata.audioTracks.any((track) => track.channels > 2)
        : metadata.audioChannels > 2;
    return surround &&
            expert.audioCodec == MediaFormatCompatibility.audioCodecOpus
        ? FfmpegCodecOptions.opusLayoutFilter
        : '';
  }
}
