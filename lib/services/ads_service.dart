// SPDX-License-Identifier: GPL-3.0-or-later
/// 二次开发版：完全无广告，保留接口签名以兼容既有调用点。
class AdsService {
  AdsService._();
  static void configure() {}
  static Future<bool> waitUntilReady({bool askConsent = false}) async => false;
  static Future<void> applyConsentMode() async {}
}
