import 'package:flutter/widgets.dart';

/// 现代流媒体画廊圆角阶梯：
/// - 8px (xs): 小徽章、输入框
/// - 10px (sm): 侧栏激活项、章节卡片
/// - 12px (md): 漫画封面海报卡片
/// - 16px (lg): Hero 焦点画廊、分组容器
/// - 20px (xl): 弹窗与底部抽屉
/// - 999px (full): 胶囊按钮与筛选标签
abstract final class AppRadius {
  static const double xs = 8;
  static const double sm = 10;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double full = 999;

  static const BorderRadius xsR = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius smR = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdR = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgR = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius xlR = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius fullR = BorderRadius.all(Radius.circular(full));
}
