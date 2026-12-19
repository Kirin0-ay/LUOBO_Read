import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/pages/source_manager_page.dart';
import 'package:luobo_read/sources/builtin/copy_manga_source.dart';
import 'package:luobo_read/sources/builtin/hot_manga_source.dart';
import 'package:luobo_read/sources/custom_source_store.dart';
import 'package:luobo_read/sources/manga_source.dart';
import 'package:luobo_read/sources/source_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

String _manifestJson(String id, {String name = '示例源'}) =>
    jsonEncode(<String, dynamic>{
      'id': id,
      'displayName': name,
      'apiHosts': <String>['api.$id.example.com'],
      'endpoints': <dynamic>[
        <String, dynamic>{'name': 'search', 'path': '/api/search'},
      ],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('显示内置源并可导入和删除自定义源', (tester) async {
    final registry = SourceRegistry(
      initialSources: const <MangaSource>[HotMangaSource(), CopyMangaSource()],
    );
    final store = CustomSourceStore(registry: registry);
    await store.importJson(_manifestJson('demo', name: '演示源'));

    await tester.pumpWidget(
      wrapWithApp(
        SourceManagerPage(registry: registry, store: store),
        wrapInScaffold: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('漫画源管理'), findsOneWidget);
    expect(find.text('热辣漫画'), findsOneWidget);
    expect(find.text('拷贝漫画'), findsOneWidget);
    expect(find.text('演示源'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.add_link_rounded));
    await tester.pumpAndSettle();
    expect(find.text('导入自定义漫画源'), findsOneWidget);

    final textField = find.byType(TextField);
    await tester.enterText(textField, _manifestJson('new_source', name: '新源'));
    await tester.tap(find.text('导入').last);
    await tester.pumpAndSettle();

    expect(store.manifests.map((m) => m.id), contains('new_source'));
    expect(find.text('新源'), findsOneWidget);
    expect(find.text('已导入：新源'), findsOneWidget);

    await tester.tap(find.byTooltip('删除').last);
    await tester.pumpAndSettle();
    expect(find.text('删除自定义源？'), findsOneWidget);
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(store.manifests.map((m) => m.id), isNot(contains('new_source')));
  });
}
