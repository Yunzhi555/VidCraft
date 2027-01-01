// SPDX-License-Identifier: GPL-3.0-or-later

/// 参考界面使用的标准分辨率档位（短边像素）与固定 16:9 标注尺寸。
const List<int> kResolutionShortSides = [1080, 720, 540, 480, 360, 240];

/// 分辨率下拉里“自定义”项的值（与 `ExpertSettings.customResolution` 一致）。
const int kCustomResolutionValue = -1;

/// 标准 16:9 参考尺寸，仅用于下拉项文字展示（与实际视频横竖屏无关）。
const Map<int, String> kResolutionPresetDimensionsLabel = {
  2160: '3840×2160',
  1440: '2560×1440',
  1080: '1920×1080',
  720: '1280×720',
  540: '960×540',
  480: '852×480',
  360: '640×360',
  240: '426×240',
};

String resolutionPresetLabel(int shortSide) {
  final dims = kResolutionPresetDimensionsLabel[shortSide];
  return dims != null ? '${shortSide}p ($dims)' : '${shortSide}p';
}
