// Copyright (C) 2026 Androho Software info@androho.com
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_localizations.dart';
import '../models/burn_in_subtitle.dart';
import '../models/expert_settings.dart';
import '../models/video_metadata.dart';
import '../services/l10n_x.dart';
import '../services/bidi_text.dart';
import '../services/batch_planner.dart';
import '../services/conversion_job_builder.dart';
import '../services/ffmpeg_codec_options.dart';
import '../services/media_format_compatibility.dart';
import '../services/output_size_estimator.dart';
import '../services/stream_copy.dart';
import '../services/video_quality_scale.dart';
import '../services/resolution_presets.dart';
import '../services/video_scale_service.dart';
import 'resolution_selector.dart';
import 'target_bitrate_dialog.dart';

/// Maximale Auflösung pro Seite (4K).
const _maxDimension = 3840;

/// Verfügbare Ziel-Bitraten (kbps) für den Bitrate-Modus (als Schnellauswahl).
const _targetBitrateOptions = [500, 1000, 2000, 4000, 6000, 8000, 12000, 20000];

class ExpertControls extends StatefulWidget {
  final ExpertSettings settings;
  final bool isConverting;
  final VideoMetadata? metadata;
  final ValueChanged<ExpertSettings> onChanged;

  /// Hat das Gerät einen HEVC-Hardware-Encoder? Nur dann gibt es unter H.265
  /// den Schalter „Hardware-Encoder“.
  final bool hardwareHevcAvailable;

  /// Öffnet die Dateiauswahl für „Burn-in Subtitles“. Die Auswahl selbst und
  /// die Kopie in den Cache übernimmt der Screen über den `SubtitleService`.
  final VoidCallback? onPickSubtitle;
  final VoidCallback? onRemoveSubtitle;

  /// Untertitel gehören zu genau einem Video, im Batch gibt es sie nicht.
  final bool showSubtitles;

  /// Metadaten aller Videos eines Batches, sonst leer. [metadata] ist dort
  /// nur ein Stellvertreter (das größte Video); ob die Anpassung (Balken,
  /// Zuschneiden, Strecken) greift, entscheidet aber jedes Video für sich.
  final List<VideoMetadata> batchMetadata;

  /// Auswahl der Tonspur über dem Audio-Codec, null bei nur einer Spur.
  final Widget? audioTrackSelector;

  /// 设置页「硬件加速」总开关状态：开启时专家模式同样优先走 MediaCodec。
  final bool globalHardwareAcceleration;

  const ExpertControls({
    super.key,
    required this.settings,
    required this.isConverting,
    required this.onChanged,
    this.metadata,
    this.hardwareHevcAvailable = false,
    this.onPickSubtitle,
    this.onRemoveSubtitle,
    this.showSubtitles = true,
    this.batchMetadata = const [],
    this.audioTrackSelector,
    this.globalHardwareAcceleration = false,
  });

  @override
  State<ExpertControls> createState() => _ExpertControlsState();
}

class _ExpertControlsState extends State<ExpertControls> {
  late final TextEditingController _widthController;
  late final TextEditingController _heightController;
  late final TextEditingController _targetBitrateController;
  late bool _aspectLocked;

  @override
  void initState() {
    super.initState();
    _aspectLocked = widget.settings.aspectRatio != ExpertSettings.aspectCustom;
    // Bevorzuge explizit gesetzte Werte aus settings; falle auf Metadaten zurück
    // (z.B. beim Wechsel Normal → Expert mit bereits geladenem Video)
    final initWidth = widget.settings.width != 0
        ? widget.settings.width
        : (widget.metadata?.width ?? 0);
    final initHeight = widget.settings.height != 0
        ? widget.settings.height
        : (widget.metadata?.height ?? 0);
    _widthController = TextEditingController(
      text: initWidth == 0 ? '' : initWidth.toString(),
    );
    _heightController = TextEditingController(
      text: initHeight == 0 ? '' : initHeight.toString(),
    );
    _targetBitrateController = TextEditingController();
    // ExpertSettings im Parent synchronisieren, falls Metadaten verwendet wurden
    if (widget.settings.width == 0 &&
        widget.settings.height == 0 &&
        widget.metadata != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onChanged(
            widget.settings.copyWith(width: initWidth, height: initHeight),
          );
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Nicht in initState: Die Beschriftung hängt an der Schreibrichtung.
    _targetBitrateController.text = _targetBitrateLabel(
      widget.settings.targetBitrateKbps,
    );
  }

  @override
  void didUpdateWidget(ExpertControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.settings.targetBitrateKbps !=
        oldWidget.settings.targetBitrateKbps) {
      _targetBitrateController.text = _targetBitrateLabel(
        widget.settings.targetBitrateKbps,
      );
    }
    // Maße von außen: neues Video oder Voreinstellung, beides rechnet der
    // Screen über den ExpertSettingsAdapter. Eigene Eingaben stehen schon in
    // den Feldern; sie neu zu setzen würde den Cursor versetzen.
    final s = widget.settings;
    if ((int.tryParse(_widthController.text) ?? 0) != s.width ||
        (int.tryParse(_heightController.text) ?? 0) != s.height) {
      _setDimensionFields(s.width, s.height);
    }
    final isCustom = s.aspectRatio == ExpertSettings.aspectCustom;
    if (widget.metadata != oldWidget.metadata ||
        isCustom !=
            (oldWidget.settings.aspectRatio == ExpertSettings.aspectCustom)) {
      _aspectLocked = !isCustom;
    }
  }

  @override
  void dispose() {
    _widthController.dispose();
    _heightController.dispose();
    _targetBitrateController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Auflösungs-Hilfsmethoden
  // ---------------------------------------------------------------------------

  /// Liest eine Seitenlänge aus dem Feld und kappt sie bei 4K.
  int _readDimension(TextEditingController controller, String value) {
    final parsed = int.tryParse(value) ?? 0;
    if (parsed <= _maxDimension) return parsed;
    controller.text = _maxDimension.toString();
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    return _maxDimension;
  }

  int _evenDimension(double value) =>
      ((value.round() ~/ 2) * 2).clamp(2, _maxDimension);

  /// Das Verhältnis, das die Kette beim Tippen hält: die gewählte Vorgabe,
  /// sonst das der Quelle.
  double? _lockRatio(ExpertSettings s) {
    final preset = VideoScaleService.aspectRatioValue(s.aspectRatio);
    if (preset != null) return preset;
    final meta = widget.metadata;
    if (meta == null || meta.width <= 0 || meta.height <= 0) return null;
    return meta.width / meta.height;
  }

  void _setDimensionFields(int width, int height) {
    _widthController.text = width == 0 ? '' : width.toString();
    _heightController.text = height == 0 ? '' : height.toString();
  }

  /// Eingabe in eines der Felder. Mit Kette folgt die andere Seite dem
  /// gewählten Verhältnis, ohne Kette wird das Verhältnis „Benutzerdefiniert“.
  void _onDimensionChanged({int? width, int? height}) {
    final s = widget.settings;
    final ratio = _aspectLocked ? _lockRatio(s) : null;
    final typed = width ?? height!;
    if (ratio != null && typed > 0) {
      final (newWidth, newHeight) = width != null
          ? (width, _evenDimension(width / ratio))
          : (_evenDimension(height! * ratio), height);
      _setDimensionFields(newWidth, newHeight);
      widget.onChanged(
        s.copyWith(
          width: newWidth,
          height: newHeight,
          resolutionPreset: ExpertSettings.customResolution,
        ),
      );
      return;
    }
    widget.onChanged(
      s.copyWith(
        width: width,
        height: height,
        resolutionPreset: ExpertSettings.customResolution,
        aspectRatio: _aspectLocked ? null : ExpertSettings.aspectCustom,
      ),
    );
  }

  void _onWidthChanged(String v) =>
      _onDimensionChanged(width: _readDimension(_widthController, v));

  void _onHeightChanged(String v) =>
      _onDimensionChanged(height: _readDimension(_heightController, v));

  /// Beim Sperren fällt eine freie Eingabe auf das Verhältnis der Quelle
  /// zurück, eine Vorgabe bleibt. Die lange Seite des Ziels bleibt stehen,
  /// die andere wird nachgerechnet.
  void _toggleAspectLock() {
    if (_aspectLocked) {
      setState(() => _aspectLocked = false);
      return;
    }
    setState(() => _aspectLocked = true);
    final s = widget.settings;
    final base = s.aspectRatio == ExpertSettings.aspectCustom
        ? s.copyWith(aspectRatio: ExpertSettings.aspectOriginal)
        : s;
    final ratio = _lockRatio(base);
    var (width, height) = (s.width, s.height);
    if (ratio != null && (width > 0 || height > 0)) {
      final keepWidth = ratio >= 1 ? width > 0 : height <= 0;
      if (keepWidth) {
        height = _evenDimension(width / ratio);
      } else {
        width = _evenDimension(height * ratio);
      }
      _setDimensionFields(width, height);
    }
    widget.onChanged(base.copyWith(width: width, height: height));
  }

  /// Rechnet Breite und Höhe aus Auflösungsstufe, Seitenverhältnis und
  /// Anpassung von [base] neu (siehe `VideoScaleService.expertFrameDimensions`).
  /// Bei „Benutzerdefiniert“ dient die kurze Seite der aktuellen Maße als
  /// Stufe, ein freies Verhältnis wird zu „Original“.
  void _applyFrame(ExpertSettings base) {
    final meta = widget.metadata;
    if (meta == null) return;
    final aspect = base.aspectRatio == ExpertSettings.aspectCustom
        ? ExpertSettings.aspectOriginal
        : base.aspectRatio;
    final shortSide = base.resolutionPreset == ExpertSettings.customResolution
        ? (base.aspectRatio == ExpertSettings.aspectCustom
              ? min(base.width, base.height)
              : 0)
        : base.resolutionPreset;
    final (width, height) = VideoScaleService.expertFrameDimensions(
      sourceWidth: meta.width,
      sourceHeight: meta.height,
      shortSide: shortSide,
      aspectRatio: VideoScaleService.aspectRatioValue(aspect),
      fitMode: base.fitMode,
    );
    _setDimensionFields(width, height);
    setState(() => _aspectLocked = true);
    widget.onChanged(
      base.copyWith(aspectRatio: aspect, width: width, height: height),
    );
  }

  void _selectAspectRatio(String aspect) =>
      _applyFrame(widget.settings.copyWith(aspectRatio: aspect));

  /// Beim Zuschneiden ist der Rahmen kleiner als bei Balken (nie
  /// hochskalieren), deshalb rechnet eine Vorgabe die Maße neu. Freie Maße
  /// bleiben stehen.
  void _selectFitMode(String fitMode) {
    final s = widget.settings.copyWith(fitMode: fitMode);
    if (VideoScaleService.aspectRatioValue(s.aspectRatio) != null) {
      _applyFrame(s);
    } else {
      widget.onChanged(s);
    }
  }

  InputDecorationTheme get _menuDecoration => InputDecorationTheme(
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
  );

  MenuStyle get _menuStyle => MenuStyle(
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );

  /// 选择统一分辨率下拉项：0 = 原始，档位短边，-1 = 自定义（展开宽高与比例设置）。
  void _selectResolutionOption(int value) {
    if (value == kCustomResolutionValue) {
      final s = widget.settings;
      var w = s.width > 0 ? s.width : (widget.metadata?.width ?? 0);
      var h = s.height > 0 ? s.height : (widget.metadata?.height ?? 0);
      if (w <= 0 || h <= 0) {
        w = widget.metadata?.width ?? 0;
        h = widget.metadata?.height ?? 0;
      }
      _setDimensionFields(w, h);
      widget.onChanged(
        s.copyWith(
          resolutionPreset: ExpertSettings.customResolution,
          width: w,
          height: h,
        ),
      );
      return;
    }
    // 预设档位统一按源宽高比等比缩放，需要改比例/自由宽高时进入“自定义”。
    _applyFrame(
      widget.settings.copyWith(
        resolutionPreset: value,
        aspectRatio: ExpertSettings.aspectOriginal,
      ),
    );
  }

  /// Für Reihen mit vielen Knöpfen: lange Übersetzungen werden kleiner statt
  /// mitten im Wort umzubrechen.
  Widget _shrinkingLabel(String text) =>
      FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));

  Widget _buildAspectRatioMenu(AppLocalizations l, ExpertSettings s) =>
      DropdownMenu<String>(
        key: ValueKey('expert_aspect_ratio_${s.aspectRatio}'),
        expandedInsets: EdgeInsets.zero,
        enabled: !_videoLocked && widget.metadata != null,
        requestFocusOnTap: false,
        initialSelection: s.aspectRatio,
        label: Text(
          l.aspectRatioLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        inputDecorationTheme: _menuDecoration,
        menuStyle: _menuStyle,
        dropdownMenuEntries: [
          DropdownMenuEntry(
            value: ExpertSettings.aspectOriginal,
            label: l.aspectOriginal,
          ),
          for (final aspect in VideoScaleService.aspectRatios.keys)
            DropdownMenuEntry(value: aspect, label: aspect),
          // Nur Anzeige: entsteht durch Eingabe ohne Kette.
          if (s.aspectRatio == ExpertSettings.aspectCustom)
            DropdownMenuEntry(
              value: ExpertSettings.aspectCustom,
              label: l.aspectCustom,
              enabled: false,
            ),
        ],
        onSelected: (v) {
          if (v != null && v != ExpertSettings.aspectCustom) {
            _selectAspectRatio(v);
          }
        },
      );

  /// Nur sichtbar, wenn das Ziel ein anderes Seitenverhältnis hat als die
  /// Quelle — sonst gibt es nichts anzupassen.
  /// Nur sichtbar, wenn die Anpassung etwas bewirkt. Im Batch genügt ein
  /// Video, dessen Seitenverhältnis sich ändert — mit den Maßen, die es
  /// selbst bekommt. Gemischte Formate mit „Original“ ändern keines.
  bool _showFitMode(ExpertSettings s) {
    if (widget.batchMetadata.isNotEmpty) {
      return widget.batchMetadata.any((meta) {
        final resolved = ConversionJobBuilder.resolveExpertSettings(s, meta);
        return VideoScaleService.changesAspect(
          width: resolved.width,
          height: resolved.height,
          sourceWidth: meta.width,
          sourceHeight: meta.height,
        );
      });
    }
    final meta = widget.metadata;
    return meta != null &&
        VideoScaleService.changesAspect(
          width: s.width,
          height: s.height,
          sourceWidth: meta.width,
          sourceHeight: meta.height,
        );
  }

  Widget _buildLockButton(AppLocalizations l) {
    final meta = widget.metadata;
    return SizedBox(
      width: 40,
      child: IconButton(
        icon: Icon(_aspectLocked ? Icons.link : Icons.link_off, size: 20),
        onPressed: (meta != null && !_videoLocked) ? _toggleAspectLock : null,
        tooltip: _aspectLocked ? l.aspectLocked : l.aspectUnlocked,
        padding: EdgeInsets.zero,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Hilfsmethoden
  // ---------------------------------------------------------------------------

  /// Gibt die sinnvollen Bitrate-Einträge für den gewählten Codec zurück.
  List<DropdownMenuEntry<int>> _bitrateEntries(
    String codec,
    AppLocalizations l,
  ) {
    if (codec == 'ac3') {
      return [
        DropdownMenuEntry(value: 0, label: l.silent),
        for (final b in [192, 256, 320, 384, 448, 640])
          DropdownMenuEntry(value: b, label: isolateLtr(context, '$b kbps')),
      ];
    }
    final maxBitrate = codec == 'opus' ? 192 : 320;
    return [
      DropdownMenuEntry(value: 0, label: l.silent),
      for (final b in [64, 96, 128, 192, 320])
        if (b <= maxBitrate)
          DropdownMenuEntry(value: b, label: isolateLtr(context, '$b kbps')),
    ];
  }

  List<ButtonSegment<int>> _channelSegments(
    ExpertSettings s,
    AppLocalizations l,
  ) {
    final srcCh = widget.metadata?.audioChannels ?? 0;
    return [
      ButtonSegment(value: 0, label: _shrinkingLabel(l.audioChannelOriginal)),
      if (srcCh >= 6 && s.audioCodec != 'mp3')
        const ButtonSegment(value: 6, label: Text('5.1')),
      if (srcCh != 1)
        ButtonSegment(value: 2, label: Text(l.audioChannelStereo)),
      ButtonSegment(value: 1, label: Text(l.audioChannelMono)),
    ];
  }

  /// Die Videos, deren Spuren kopiert würden.
  List<VideoMetadata> get _sources => widget.batchMetadata.isNotEmpty
      ? widget.batchMetadata
      : [?widget.metadata];

  /// Beim Kopieren gibt es an der Spur nichts einzustellen. Die Felder bleiben
  /// gesperrt stehen, statt zu verschwinden: Die Codec-Auswahl liegt weiter
  /// unten und würde beim Antippen sonst nach oben wegspringen.
  bool get _videoLocked => widget.isConverting || widget.settings.copyVideo;
  bool get _audioLocked => widget.isConverting || widget.settings.copyAudio;

  bool _canCopyVideo(ExpertSettings s) =>
      s.copyVideo ||
      (_sources.isNotEmpty &&
          StreamCopy.fit(s.copyWith(copyVideo: true), _sources).copyVideo);

  /// Kopiert das Video schon, zählt auch, ob beide in ein Format passen.
  bool _canCopyAudio(ExpertSettings s) =>
      s.copyAudio ||
      (s.audioBitrate != 0 &&
          _sources.isNotEmpty &&
          StreamCopy.fit(s.copyWith(copyAudio: true), _sources).copyAudio);

  void _emitCodecChange(ExpertSettings updated) {
    final compatible = StreamCopy.fit(updated, _sources);
    widget.onChanged(compatible);
    if (!updated.audioOnly &&
        compatible.container != widget.settings.container) {
      final l = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              l.outputFormatAdjusted(
                MediaFormatCompatibility.labelFor(compatible.container),
              ),
            ),
          ),
        );
    }
  }

  int _reencodedCount(ExpertSettings s) =>
      BatchPlanner.reencodedCount(widget.batchMetadata, s);

  String _videoCodecLabel(AppLocalizations l, String codec) => switch (codec) {
    MediaFormatCompatibility.videoCodecXvid => l.xvidLegacyLabel,
    _ => MediaFormatCompatibility.videoCodecLabel(codec),
  };

  /// VP9 und AV1 haben eine 0–63-Skala mit anderer Bedeutung als die 0–51 von
  /// x264/x265/Xvid, deshalb ein eigener Hilfetext.
  String _crfInfoContent(AppLocalizations l, String codec) =>
      VideoQualityScale.usesWideScale(codec)
      ? l.crfInfoContentWideScale
      : l.crfInfoContent;

  /// Die Bitraten-Richtwerte im Hilfetext sind auf H.264 geeicht.
  String _targetBitrateInfoContent(AppLocalizations l, String codec) =>
      VideoQualityScale.usesWideScale(codec)
      ? '${l.targetBitrateInfoContent}\n\n${l.targetBitrateWideScaleHint}'
      : l.targetBitrateInfoContent;

  /// Der Hinweis gehört zum Good-Quality-Modus von libaom: dort ist AV1 auf
  /// Mobilgeräten deutlich langsamer als x264/x265 (Pixel 10: 46 s 1080p ≈
  /// 28 min), oberhalb von 720p wird zusätzlich zum Herunterskalieren geraten.
  /// AV1 läuft derzeit mit `-usage realtime` und ist damit schnell genug, dass
  /// die Warnung nicht mehr stimmt — deshalb ausgeblendet statt entfernt: sie
  /// wird wieder gebraucht, falls der Good-Quality-Modus zurückkommt.
  /// Die Strings `av1SlowHint`/`av1HighResHint` bleiben aus demselben Grund in
  /// allen Locales stehen.
  static const _showAv1Hint = false;

  String _av1Hint(AppLocalizations l, ExpertSettings settings) {
    final metadata = widget.metadata;
    if (metadata == null) return l.av1SlowHint;
    final (width, height) = OutputSizeEstimator.expertOutputDimensions(
      metadata,
      settings,
    );
    final shortSide = width < height ? width : height;
    return shortSide > 720
        ? '${l.av1SlowHint} ${l.av1HighResHint}'
        : l.av1SlowHint;
  }

  Widget _choiceChip({
    required Key key,
    required String label,
    required bool selected,
    required bool enabled,
    required VoidCallback onSelected,
    bool muted = false,
  }) {
    // Gesperrte Chips blendet Flutter selbst aus. „Blass, aber wählbar“ darüber
    // gäbe ihnen einen kräftigeren Rahmen als den wählbaren.
    final dimmed = muted && enabled;
    final disabledColor = Theme.of(context).disabledColor;
    return ChoiceChip(
      key: key,
      label: Text(label),
      selected: selected,
      onSelected: enabled ? (_) => onSelected() : null,
      labelStyle: dimmed ? TextStyle(color: disabledColor) : null,
      backgroundColor: dimmed ? disabledColor.withAlpha(20) : null,
      side: dimmed ? BorderSide(color: disabledColor.withAlpha(90)) : null,
    );
  }

  void _selectContainer(MediaContainerOption container) {
    final s = widget.settings;
    if (s.copyVideo || s.copyAudio) {
      widget.onChanged(StreamCopy.withEncodableCodecs(s, container.id));
      return;
    }
    final currentlyCompatible = MediaFormatCompatibility.supports(
      container: container.id,
      videoCodec: s.videoCodec,
      audioCodec: s.audioCodec,
    );
    if (currentlyCompatible) {
      widget.onChanged(s.copyWith(container: container.id));
      return;
    }

    final videoCodec = MediaFormatCompatibility.defaultVideoCodecFor(
      container.id,
    );
    final audioCodec = container.audioCodecs.contains(s.audioCodec)
        ? s.audioCodec
        : MediaFormatCompatibility.defaultAudioCodecFor(container.id);

    widget.onChanged(
      StreamCopy.withAudioCodec(
        s,
        audioCodec,
      ).copyWith(container: container.id, videoCodec: videoCodec),
    );
  }

  /// CRF 与码率模式随时可切；硬件加速只由设置页总开关决定，开启时硬编会
  /// 按 CRF 自动换算码率，无需在这里禁用任何模式。
  void _selectBitrateMode(String mode) {
    widget.onChanged(widget.settings.copyWith(bitrateMode: mode));
  }

  /// Gibt einen lesbaren Label für eine Ziel-Bitrate in kbps zurück.
  String _targetBitrateLabel(int kbps) {
    if (kbps < 1000) return isolateLtr(context, '$kbps kbps');
    final mbps = kbps / 1000;
    return isolateLtr(
      context,
      mbps == mbps.truncateToDouble() ? '${mbps.toInt()} Mbps' : '$mbps Mbps',
    );
  }

  /// Öffnet den Eingabedialog für einen eigenen Bitraten-Wert. Der bestätigte
  /// Wert landet im Dropdown, auch wenn er keiner der Vorgaben entspricht.
  Future<void> _editTargetBitrate(ExpertSettings settings) async {
    final kbps = await showTargetBitrateDialog(
      context,
      currentKbps: settings.targetBitrateKbps,
    );
    if (kbps == null || !mounted) return;
    _targetBitrateController.text = _targetBitrateLabel(kbps);
    if (kbps != settings.targetBitrateKbps) {
      widget.onChanged(settings.copyWith(targetBitrateKbps: kbps));
    }
  }

  // ---------------------------------------------------------------------------
  // Info-Dialoge
  // ---------------------------------------------------------------------------

  void _showInfo(BuildContext context, String title, String content) {
    final l = AppLocalizations.of(context)!;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.ok)),
        ],
      ),
    );
  }

  Widget _hintText(ThemeData theme, String text, Key key) => Text(
    text,
    key: key,
    style: theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    ),
  );

  Widget _infoButton(BuildContext context, String title, String content) =>
      IconButton(
        icon: Icon(
          Icons.info_outline,
          size: 16,
          color: Theme.of(context).colorScheme.outline,
        ),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
        tooltip: title,
        onPressed: () => _showInfo(context, title, content),
      );

  /// Ohne eigenen Schalter: Die Funktion ist genau dann aktiv, wenn eine Datei
  /// gewählt ist. So gibt es keinen Zustand „an, aber ohne Datei“.
  Widget _buildBurnInSubtitles(
    AppLocalizations l,
    ThemeData theme,
    ExpertSettings s,
  ) {
    final subtitle = s.burnInSubtitle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                l.burnInSubtitlesLabel,
                style: theme.textTheme.labelMedium,
              ),
            ),
            const SizedBox(width: 2),
            _infoButton(
              context,
              l.burnInSubtitlesLabel,
              l.burnInSubtitlesInfoContent,
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (subtitle == null)
          OutlinedButton.icon(
            key: const ValueKey('expert_subtitle_select'),
            icon: const Icon(Icons.subtitles_outlined),
            label: Text(l.burnInSubtitlesSelect),
            onPressed: widget.isConverting ? null : widget.onPickSubtitle,
          )
        else
          Row(
            key: const ValueKey('expert_subtitle_selected'),
            children: [
              Icon(
                Icons.subtitles_outlined,
                size: 20,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  subtitle.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                key: const ValueKey('expert_subtitle_remove'),
                icon: const Icon(Icons.close, size: 20),
                tooltip: l.burnInSubtitlesRemove,
                onPressed: widget.isConverting ? null : widget.onRemoveSubtitle,
              ),
            ],
          ),
        if (subtitle != null) ...[
          const SizedBox(height: 8),
          SegmentedButton<SubtitleMode>(
            key: const ValueKey('expert_subtitle_mode'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: SubtitleMode.burnIn,
                label: Text(l.subtitleModeBurnIn),
                enabled: !s.copyVideo,
              ),
              ButtonSegment(
                value: SubtitleMode.track,
                label: Text(l.subtitleModeTrack),
                enabled: MediaFormatCompatibility.supportsSubtitleTrack(
                  s.container,
                ),
              ),
            ],
            selected: {s.effectiveSubtitleMode},
            onSelectionChanged: widget.isConverting
                ? null
                : (sel) =>
                      widget.onChanged(s.copyWith(subtitleMode: sel.first)),
          ),
        ],
        if (s.subtitleBlockedByCopy) ...[
          const SizedBox(height: 6),
          Text(
            l.streamCopySubtitlesHint(
              MediaFormatCompatibility.labelFor(s.container),
            ),
            key: const ValueKey('expert_copy_subtitle_hint'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        // ASS bringt seine Gestaltung selbst mit, sie bleibt unangetastet. Eine
        // Spur stellt der Player dar, die Einstellungen hätten dort keine Wirkung.
        if (subtitle?.format == SubtitleFormat.srt &&
            s.effectiveSubtitleMode == SubtitleMode.burnIn)
          ..._srtStyleControls(l, s),
      ],
    );
  }

  List<Widget> _srtStyleControls(AppLocalizations l, ExpertSettings s) {
    final labelStyle = Theme.of(context).textTheme.labelMedium;
    return [
      const SizedBox(height: 8),
      Text(l.subtitleTextSizeLabel, style: labelStyle),
      const SizedBox(height: 4),
      SegmentedButton<SubtitleTextSize>(
        key: const ValueKey('expert_subtitle_text_size'),
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: SubtitleTextSize.small,
            label: Text(l.subtitleTextSizeSmall),
          ),
          ButtonSegment(
            value: SubtitleTextSize.medium,
            label: Text(l.subtitleTextSizeMedium),
          ),
          ButtonSegment(
            value: SubtitleTextSize.large,
            label: Text(l.subtitleTextSizeLarge),
          ),
        ],
        selected: {s.subtitleTextSize},
        onSelectionChanged: widget.isConverting
            ? null
            : (sel) =>
                  widget.onChanged(s.copyWith(subtitleTextSize: sel.first)),
      ),
      const SizedBox(height: 12),
      Text(l.subtitlePositionLabel, style: labelStyle),
      const SizedBox(height: 4),
      SegmentedButton<SubtitlePosition>(
        key: const ValueKey('expert_subtitle_position'),
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: SubtitlePosition.bottom,
            label: Text(l.subtitlePositionBottom),
          ),
          ButtonSegment(
            value: SubtitlePosition.top,
            label: Text(l.subtitlePositionTop),
          ),
        ],
        selected: {s.subtitlePosition},
        onSelectionChanged: widget.isConverting
            ? null
            : (sel) =>
                  widget.onChanged(s.copyWith(subtitlePosition: sel.first)),
      ),
      SwitchListTile(
        key: const ValueKey('expert_subtitle_background'),
        contentPadding: EdgeInsets.zero,
        title: Text(l.subtitleBackgroundTitle),
        value: s.subtitleBackground,
        onChanged: widget.isConverting
            ? null
            : (on) => widget.onChanged(s.copyWith(subtitleBackground: on)),
      ),
    ];
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final s = widget.settings;
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelMedium;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── CRF / Bitrate-Toggle, Auflösung, FPS — nur im Video-Modus ──────
        if (!s.audioOnly) ...[
          if (s.copyVideo) ...[
            _hintText(
              theme,
              l.streamCopyVideoHint,
              const ValueKey('expert_copy_video_hint'),
            ),
            const SizedBox(height: 12),
          ],
          if (widget.globalHardwareAcceleration && !s.copyVideo) ...[
            Container(
              key: const ValueKey('expert_global_hw_hint'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.bolt, size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr(context, '全局硬件加速已开启：本次优先用 MediaCodec（H.264/H.265）硬编，失败自动回退极速软编', 'Global hardware acceleration is ON: MediaCodec (H.264/H.265) will be tried first, with automatic fast software fallback'),
                      style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.globalHardwareAcceleration &&
                (s.videoCodec == MediaFormatCompatibility.videoCodecH264 ||
                    s.videoCodec == MediaFormatCompatibility.videoCodecH265)) ...[
              if (widget.metadata?.isHdr ?? false)
                _hintText(
                  theme,
                  l.hwEncoderHdrHint,
                  const ValueKey('expert_global_hw_hdr_hint'),
                ),
              if (!FfmpegCodecOptions.supportsHardwareContainer(s.container))
                _hintText(
                  theme,
                  l.hwEncoderContainerHint(
                    MediaFormatCompatibility.labelFor(s.container),
                  ),
                  const ValueKey('expert_global_hw_container_hint'),
                ),
            ],
          ],
          // ── Encoding-Modus-Toggle ────────────────────────────────────────
          Text(l.encodingModeLabel, style: labelStyle),
          const SizedBox(height: 4),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: 'crf', label: Text(l.encodingModeCrf)),
              ButtonSegment(
                value: 'bitrate',
                label: Text(l.encodingModeBitrate),
              ),
            ],
            selected: {s.bitrateMode},
            onSelectionChanged: _videoLocked
                ? null
                : (sel) => _selectBitrateMode(sel.first),
          ),
          const SizedBox(height: 12),

          // ── CRF-Dropdown (nur bei CRF-Modus) ────────────────────────────
          if (s.bitrateMode == 'crf') ...[
            Row(
              children: [
                Expanded(
                  child: DropdownMenu<int>(
                    key: ValueKey(s.crf),
                    expandedInsets: EdgeInsets.zero,
                    enabled: !_videoLocked,
                    menuHeight: 400,
                    initialSelection: s.crf,
                    label: Text(l.crfLabel),
                    inputDecorationTheme: InputDecorationTheme(
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    menuStyle: MenuStyle(
                      shape: WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    dropdownMenuEntries: [
                      for (
                        int i = 1;
                        i <= VideoQualityScale.maxCrf(s.videoCodec);
                        i++
                      )
                        DropdownMenuEntry(value: i, label: '$i'),
                    ],
                    onSelected: (v) {
                      if (v != null) widget.onChanged(s.copyWith(crf: v));
                    },
                  ),
                ),
                const SizedBox(width: 4),
                _infoButton(
                  context,
                  l.crfInfoTitle,
                  _crfInfoContent(l, s.videoCodec),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],

          // ── Ziel-Bitrate-Dropdown (nur bei Bitrate-Modus) ───────────────
          if (s.bitrateMode == 'bitrate') ...[
            Row(
              children: [
                Expanded(
                  child: DropdownMenu<int>(
                    key: const ValueKey('expert_target_bitrate_menu'),
                    expandedInsets: EdgeInsets.zero,
                    enabled: !_videoLocked,
                    controller: _targetBitrateController,
                    // Kein Tippen im Feld: eigene Werte laufen über den
                    // Stift-Button daneben. Das Feld ist reine Auswahl.
                    requestFocusOnTap: false,
                    label: Text(l.targetBitrateLabel),
                    inputDecorationTheme: InputDecorationTheme(
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    menuStyle: MenuStyle(
                      shape: WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    dropdownMenuEntries: [
                      for (final kbps in _targetBitrateOptions)
                        DropdownMenuEntry(
                          value: kbps,
                          label: _targetBitrateLabel(kbps),
                        ),
                    ],
                    onSelected: (v) {
                      if (v != null) {
                        widget.onChanged(s.copyWith(targetBitrateKbps: v));
                      }
                    },
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  key: const ValueKey('expert_target_bitrate_edit'),
                  icon: Icon(
                    Icons.edit_outlined,
                    size: 20,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  tooltip: l.targetBitrateEditTooltip,
                  onPressed: _videoLocked ? null : () => _editTargetBitrate(s),
                ),
                const SizedBox(width: 4),
                _infoButton(
                  context,
                  l.targetBitrateInfoTitle,
                  _targetBitrateInfoContent(l, s.videoCodec),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],

          // ── Auflösung：参考界面统一的单一下拉框 ──────────────────────────────
          ResolutionSelector(
            label: l.resolutionLabel,
            value: s.resolutionPreset == ExpertSettings.customResolution
                ? kCustomResolutionValue
                : s.resolutionPreset,
            sourceWidth: widget.metadata?.width,
            sourceHeight: widget.metadata?.height,
            enabled: !_videoLocked && widget.metadata != null,
            infoTitle: l.resolutionInfoTitle,
            infoContent: l.resolutionInfoContent,
            onSelected: _selectResolutionOption,
          ),
          const SizedBox(height: 12),

          // 仅在选择“自定义”后展开宽高与宽高比等高级画面参数，默认界面保持干净。
          if (s.resolutionPreset == ExpertSettings.customResolution) ...[
            _buildAspectRatioMenu(l, s),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    enabled: !_videoLocked,
                    controller: _widthController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: l.widthLabel,
                      hintText: l.emptyEqualsOriginal,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      suffixText: 'px',
                    ),
                    onChanged: _onWidthChanged,
                  ),
                ),
                _buildLockButton(l),
                Expanded(
                  child: TextField(
                    enabled: !_videoLocked,
                    controller: _heightController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: l.heightLabel,
                      hintText: l.emptyEqualsOriginal,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      suffixText: 'px',
                    ),
                    onChanged: _onHeightChanged,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // ── Anpassung bei anderem Seitenverhältnis ───────────────────────
            if (_showFitMode(s)) ...[
              Row(
                children: [
                  Flexible(child: Text(l.fitModeLabel, style: labelStyle)),
                  const SizedBox(width: 2),
                  _infoButton(context, l.fitModeLabel, l.fitModeInfoContent),
                ],
              ),
              const SizedBox(height: 4),
              SegmentedButton<String>(
                key: const ValueKey('expert_fit_mode'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: VideoScaleService.fitPad,
                    label: Text(l.fitPad),
                  ),
                  ButtonSegment(
                    value: VideoScaleService.fitCrop,
                    label: Text(l.fitCrop),
                  ),
                  ButtonSegment(
                    value: VideoScaleService.fitStretch,
                    label: Text(l.fitStretch),
                  ),
                ],
                selected: {s.fitMode},
                onSelectionChanged: _videoLocked
                    ? null
                    : (sel) => _selectFitMode(sel.first),
              ),
              const SizedBox(height: 12),
            ],
          ],

          // ── FPS ─────────────────────────────────────────────────────────────
          Row(
            children: [
              Flexible(child: Text(l.fpsLabel, style: labelStyle)),
              const SizedBox(width: 2),
              _infoButton(context, l.fpsInfoTitle, l.fpsInfoContent),
            ],
          ),
          const SizedBox(height: 4),
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: 0, label: _shrinkingLabel(l.orig)),
              ButtonSegment(value: 24, label: Text('24')),
              ButtonSegment(value: 25, label: Text('25')),
              ButtonSegment(value: 30, label: Text('30')),
              ButtonSegment(value: 60, label: Text('60')),
            ],
            selected: {s.fps},
            onSelectionChanged: _videoLocked
                ? null
                : (sel) => widget.onChanged(s.copyWith(fps: sel.first)),
          ),
          const SizedBox(height: 12),
        ],

        if (widget.audioTrackSelector case final selector?) ...[
          selector,
          const SizedBox(height: 12),
        ],

        // ── Audio-Codec ───────────────────────────────────────────────────────
        Row(
          children: [
            Flexible(child: Text(l.audioCodecLabel, style: labelStyle)),
            const SizedBox(width: 2),
            _infoButton(
              context,
              l.audioCodecLabel,
              '${l.audioCodecInfoContent}\n\n${l.streamCopyInfoContent}\n${l.streamCopyAudioUse}',
            ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final codec in [
              MediaFormatCompatibility.audioCodecAac,
              MediaFormatCompatibility.audioCodecMp3,
              MediaFormatCompatibility.audioCodecOpus,
              if ((widget.metadata?.audioChannels ?? 0) >= 3)
                MediaFormatCompatibility.audioCodecAc3,
              MediaFormatCompatibility.audioCodecVorbis,
            ])
              _choiceChip(
                key: ValueKey('expert_audio_codec_$codec'),
                label: MediaFormatCompatibility.audioCodecLabel(codec),
                selected: !s.copyAudio && s.audioCodec == codec,
                enabled: !widget.isConverting && s.audioBitrate != 0,
                onSelected: () => _emitCodecChange(
                  StreamCopy.withAudioCodec(
                    s,
                    codec,
                  ).copyWith(copyAudio: false),
                ),
              ),
            // Zuletzt, weil im Alltag meist ein Codec gewählt wird.
            _choiceChip(
              key: const ValueKey('expert_audio_copy'),
              label: l.streamCopyLabel,
              selected: s.copyAudio,
              enabled: !widget.isConverting && _canCopyAudio(s),
              onSelected: () => _emitCodecChange(s.copyWith(copyAudio: true)),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // ── Audio-Bitrate ─────────────────────────────────────────────────────
        Row(
          children: [
            Expanded(
              child: DropdownMenu<int>(
                key: ValueKey('${s.audioBitrate}_${s.audioCodec}'),
                expandedInsets: EdgeInsets.zero,
                enabled: !_audioLocked,
                initialSelection: s.audioBitrate,
                label: Text(l.audioBitrateLabel),
                inputDecorationTheme: InputDecorationTheme(
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                menuStyle: MenuStyle(
                  shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                dropdownMenuEntries: _bitrateEntries(s.audioCodec, l),
                onSelected: (v) {
                  if (v != null) widget.onChanged(s.copyWith(audioBitrate: v));
                },
              ),
            ),
            const SizedBox(width: 4),
            _infoButton(
              context,
              l.audioBitrateLabel,
              l.audioBitrateInfoContent,
            ),
          ],
        ),
        const SizedBox(height: 12),

        // ── Audiokanäle ───────────────────────────────────────────────────────
        if (s.audioBitrate != 0) ...[
          Row(
            children: [
              Flexible(child: Text(l.audioChannelsLabel, style: labelStyle)),
              const SizedBox(width: 2),
              _infoButton(
                context,
                l.audioChannelsLabel,
                l.audioChannelsInfoContent,
              ),
            ],
          ),
          const SizedBox(height: 4),
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: _channelSegments(s, l),
            selected: {s.audioChannels},
            onSelectionChanged: _audioLocked
                ? null
                : (sel) =>
                      widget.onChanged(s.copyWith(audioChannels: sel.first)),
          ),
          const SizedBox(height: 12),
        ],

        // ── Output-Format — nur im Video-Modus ───────────────────────────────
        if (!s.audioOnly) ...[
          Row(
            children: [
              Flexible(child: Text(l.videoCodecTitle, style: labelStyle)),
              const SizedBox(width: 2),
              _infoButton(
                context,
                l.videoCodecTitle,
                '${l.expertVideoCodecInfoContent}\n\n${l.streamCopyInfoContent}\n${l.streamCopyVideoUse}',
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final codec in [
                MediaFormatCompatibility.videoCodecH264,
                MediaFormatCompatibility.videoCodecH265,
                MediaFormatCompatibility.videoCodecVp9,
                MediaFormatCompatibility.videoCodecAv1,
                MediaFormatCompatibility.videoCodecXvid,
              ])
                _choiceChip(
                  key: ValueKey('expert_video_codec_$codec'),
                  label: _videoCodecLabel(l, codec),
                  selected: !s.copyVideo && s.videoCodec == codec,
                  enabled: !widget.isConverting,
                  onSelected: () => _emitCodecChange(
                    s.copyWith(
                      copyVideo: false,
                      videoCodec: codec,
                      crf: VideoQualityScale.convertCrf(
                        s.crf,
                        fromCodec: s.videoCodec,
                        toCodec: codec,
                      ),
                    ),
                  ),
                ),
              _choiceChip(
                key: const ValueKey('expert_video_copy'),
                label: l.streamCopyLabel,
                selected: s.copyVideo,
                enabled: !widget.isConverting && _canCopyVideo(s),
                onSelected: () => _emitCodecChange(s.copyWith(copyVideo: true)),
              ),
            ],
          ),
          if (_showAv1Hint &&
              s.videoCodec == MediaFormatCompatibility.videoCodecAv1) ...[
            const SizedBox(height: 6),
            Text(
              _av1Hint(l, s),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 12),

          Row(
            children: [
              Flexible(child: Text(l.outputFormatLabel, style: labelStyle)),
              const SizedBox(width: 2),
              _infoButton(
                context,
                l.outputFormatLabel,
                l.outputFormatInfoContent,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final container in MediaFormatCompatibility.containers)
                Builder(
                  builder: (context) {
                    final compatible = StreamCopy.supports(
                      container.id,
                      s,
                      _sources,
                    );
                    return _choiceChip(
                      key: ValueKey('expert_container_${container.id}'),
                      label: container.label,
                      selected: s.container == container.id,
                      // Eine kopierte Spur lässt sich nicht anpassen, ein
                      // neu kodierter Codec wechselt dagegen mit.
                      enabled:
                          !widget.isConverting &&
                          StreamCopy.accepts(container.id, s, _sources),
                      muted: !compatible,
                      onSelected: () => _selectContainer(container),
                    );
                  },
                ),
            ],
          ),
          const SizedBox(height: 6),
          Builder(
            builder: (context) {
              final compatible = MediaFormatCompatibility.containers
                  .where((c) => StreamCopy.supports(c.id, s, _sources))
                  .map((option) => option.label)
                  .join(', ');
              return Text(
                l.compatibleFormatsHint(
                  s.copyVideo
                      ? StreamCopy.sourceCodecLabel(widget.metadata?.videoCodec)
                      : _videoCodecLabel(l, s.videoCodec),
                  s.copyAudio
                      ? {
                          for (final codec
                              in widget.metadata?.outputAudioCodecs ??
                                  const {null})
                            StreamCopy.sourceCodecLabel(codec),
                        }.join(' + ')
                      : MediaFormatCompatibility.audioCodecLabel(s.audioCodec),
                  compatible,
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              );
            },
          ),
          if (_reencodedCount(s) case final count when count > 0) ...[
            const SizedBox(height: 6),
            Text(
              l.streamCopyBatchHint(count),
              key: const ValueKey('expert_copy_batch_hint'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          // ── Untertitel einbrennen ───────────────────────────────────────────
          if (widget.showSubtitles) ...[
            const SizedBox(height: 12),
            _buildBurnInSubtitles(l, theme, s),
          ],
        ],
      ],
    );
  }
}
