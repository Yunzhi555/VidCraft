// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter/services.dart';

class HardwareEncoderSummary {
  final bool h264;
  final bool h265;
  final bool av1;

  const HardwareEncoderSummary({
    required this.h264,
    required this.h265,
    required this.av1,
  });
}

class VideoEncoderInfo {
  final String label;
  final String name;
  final String mime;
  final bool hardware;
  final int maxWidth;
  final int maxHeight;

  const VideoEncoderInfo({
    required this.label,
    required this.name,
    required this.mime,
    required this.hardware,
    required this.maxWidth,
    required this.maxHeight,
  });

  factory VideoEncoderInfo.fromMap(Map<dynamic, dynamic> m) => VideoEncoderInfo(
        label: m['label'] as String? ?? '',
        name: m['name'] as String? ?? '',
        mime: m['mime'] as String? ?? '',
        hardware: m['hardware'] as bool? ?? false,
        maxWidth: (m['maxWidth'] as num?)?.toInt() ?? 0,
        maxHeight: (m['maxHeight'] as num?)?.toInt() ?? 0,
      );

  String get maxResolutionText =>
      maxWidth > 0 && maxHeight > 0 ? '$maxWidth × $maxHeight' : '—';
}

class DeviceCapabilitiesData {
  final HardwareEncoderSummary summary;
  final List<VideoEncoderInfo> encoders;

  const DeviceCapabilitiesData({required this.summary, required this.encoders});
}

class DeviceCapabilitiesService {
  static const _channel = MethodChannel(
    'com.androho.simplevideoconverter/conversion_service',
  );

  static Future<DeviceCapabilitiesData> query() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'getDeviceCapabilities',
    );
    final s = (raw?['summary'] as Map?) ?? const {};
    final list = (raw?['encoders'] as List?) ?? const [];
    return DeviceCapabilitiesData(
      summary: HardwareEncoderSummary(
        h264: s['h264'] as bool? ?? false,
        h265: s['h265'] as bool? ?? false,
        av1: s['av1'] as bool? ?? false,
      ),
      encoders: [
        for (final e in list)
          VideoEncoderInfo.fromMap((e as Map).cast<dynamic, dynamic>()),
      ],
    );
  }
}
