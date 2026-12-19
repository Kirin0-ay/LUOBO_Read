/// 列表页与设置页的响应式布局约定。
///
/// 全屏与宽屏下铺满可用内容区，仅保留舒适的固定左右边距（24px），
/// 避免大屏居中留出过宽空白；窄屏保持 16px 边距。
class ScreenLayout {
  const ScreenLayout._();

  static const maxContentWidth = 1200.0;
  static const wideBreakpoint = 720.0;
  static const compactCardExtent = 130.0;
  static const wideCardExtent = 150.0;

  static double contentWidth(double screenWidth) => screenWidth;

  /// 内容区两侧水平留白：宽屏 24px，窄屏 16px。
  static double horizontalPadding(double screenWidth) =>
      screenWidth >= wideBreakpoint ? 24.0 : 16.0;

  static double cardExtent(double screenWidth) =>
      contentWidth(screenWidth) >= wideBreakpoint
      ? wideCardExtent
      : compactCardExtent;

  /// 宽屏双列：把 [count] 个条目按 [weightOf] 估算的高度贪心装箱成两列，
  /// 返回两列的索引列表（各自保持原有先后顺序）。
  static (List<int>, List<int>) splitTwoColumns(
    int count,
    int Function(int index) weightOf,
  ) {
    final left = <int>[];
    final right = <int>[];
    var leftWeight = 0;
    var rightWeight = 0;
    for (var index = 0; index < count; index++) {
      final weight = weightOf(index);
      if (leftWeight <= rightWeight) {
        left.add(index);
        leftWeight += weight;
      } else {
        right.add(index);
        rightWeight += weight;
      }
    }
    return (left, right);
  }
}
