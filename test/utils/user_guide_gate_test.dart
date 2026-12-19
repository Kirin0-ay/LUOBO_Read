import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/user_guide_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('首次启动未看过说明时应当展示', () async {
    expect(await UserGuideGate.shouldShow(), isTrue);
  });

  test('点击开始使用后写入标志且不再重复展示', () async {
    await UserGuideGate.markSeen();
    expect(await UserGuideGate.shouldShow(), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(UserGuideGate.seenKey), isTrue);
  });

  test('已标记看过说明后不再展示', () async {
    SharedPreferences.setMockInitialValues({UserGuideGate.seenKey: true});
    expect(await UserGuideGate.shouldShow(), isFalse);
  });
}
