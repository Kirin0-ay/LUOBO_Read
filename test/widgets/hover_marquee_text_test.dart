import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/widgets/hover_marquee_text.dart';

void main() {
  testWidgets('超长标题在鼠标悬停时滚动显示，移出后复位', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: HoverMarqueeText(
              text: '这是一个非常非常非常非常非常非常长的漫画名称',
              style: TextStyle(fontSize: 14),
              maxWidth: 80,
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(HoverMarqueeText)).width, 80);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.byType(HoverMarqueeText)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final moving = tester.widget<Transform>(
      find
          .descendant(
            of: find.byType(HoverMarqueeText),
            matching: find.byType(Transform),
          )
          .first,
    );
    expect(moving.transform.getTranslation().x, lessThan(0));

    await gesture.moveTo(Offset.zero);
    await tester.pump();
    final reset = tester.widget<Transform>(
      find
          .descendant(
            of: find.byType(HoverMarqueeText),
            matching: find.byType(Transform),
          )
          .first,
    );
    expect(reset.transform.getTranslation().x, 0);
  });
}
