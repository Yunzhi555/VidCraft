// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter/material.dart';

import '../services/device_capabilities_service.dart';
import '../services/l10n_x.dart';
import '../widgets/studio_ui.dart';

/// 与参考截图一致的 Device Capabilities 页面：
/// 顶部硬件编码能力汇总卡片 + 下方全部 MediaCodec 视频编码器明细卡片。
class DeviceCapabilitiesScreen extends StatefulWidget {
  const DeviceCapabilitiesScreen({super.key});

  @override
  State<DeviceCapabilitiesScreen> createState() =>
      _DeviceCapabilitiesScreenState();
}

class _DeviceCapabilitiesScreenState extends State<DeviceCapabilitiesScreen> {
  late Future<DeviceCapabilitiesData> _future;

  @override
  void initState() {
    super.initState();
    _future = DeviceCapabilitiesService.query();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, size: 28),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Device Capabilities'),
      ),
      body: FutureBuilder<DeviceCapabilitiesData>(
        future: _future,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data!;
          return RefreshIndicator(
            onRefresh: () async {
              final f = DeviceCapabilitiesService.query();
              setState(() => _future = f);
              await f;
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                StudioSectionHeader(
                  tr(context, '硬件编码器概览', 'Hardware Encoders Summary'),
                ),
                StudioCard(
                  child: Column(
                    children: [
                      _summaryRow(
                        context,
                        'H.264 / AVC Hardware',
                        data.summary.h264,
                      ),
                      const SizedBox(height: 16),
                      _summaryRow(
                        context,
                        'H.265 / HEVC Hardware',
                        data.summary.h265,
                      ),
                      const SizedBox(height: 16),
                      _summaryRow(
                        context,
                        'AV1 Hardware',
                        data.summary.av1,
                      ),
                    ],
                  ),
                ),
                StudioSectionHeader(
                  tr(
                    context,
                    '已检测到的视频编码器 (${data.encoders.length})',
                    'Detected Video Encoders (${data.encoders.length})',
                  ),
                ),
                for (final enc in data.encoders) ...[
                  _encoderCard(context, enc),
                  const SizedBox(height: 18),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _summaryRow(
    BuildContext context,
    String label,
    bool supported,
  ) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w400),
          ),
        ),
        const SizedBox(width: 8),
        Icon(
          supported ? Icons.check_circle : Icons.cancel_outlined,
          color: supported ? const Color(0xFF4CAF8E) : const Color(0xFFC62828),
          size: 28,
        ),
        const SizedBox(width: 8),
        Text(
          supported ? 'Supported' : 'Not Available',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: supported ? const Color(0xFF4CAF8E) : const Color(0xFFC62828),
          ),
        ),
      ],
    );
  }

  Widget _encoderCard(BuildContext context, VideoEncoderInfo enc) {
    final theme = Theme.of(context);
    final isHw = enc.hardware;
    return StudioCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  enc.label,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  enc.name,
                  style: TextStyle(
                    fontSize: 17,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Max Resolution: ${enc.maxResolutionText}',
                  style: TextStyle(
                    fontSize: 17,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            isHw ? 'HARDWARE' : 'SOFTWARE',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.2,
              color: isHw
                  ? const Color(0xFF4CAF8E)
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
