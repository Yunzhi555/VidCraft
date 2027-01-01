// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

/// 二次开发版：永久 Pro（无广告、全功能开放），不连接任何 Billing 服务。
class PurchaseService {
  PurchaseService._();
  static final _proController = StreamController<bool>.broadcast();
  static bool get isPro => true;
  static Stream<bool> get isProStream => _proController.stream;
  static Stream<String> get errorStream => const Stream.empty();
  static String get price => '';
  static Future<void> initialize() async {}
  static Future<bool> buyRemoveAds() async => true;
  static Future<bool> restorePurchases() async => true;
}
