import 'package:shared_preferences/shared_preferences.dart';

/// 首次启动使用说明展示标志。
abstract final class UserGuideGate {
  static const String seenKey = 'luobo_user_guide_seen_v1';

  static Future<bool> shouldShow() async {
    final prefs = await SharedPreferences.getInstance();
    return !(prefs.getBool(seenKey) ?? false);
  }

  static Future<void> markSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(seenKey, true);
  }
}
