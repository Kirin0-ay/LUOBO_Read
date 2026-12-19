import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/sources/custom_source_store.dart';
import 'package:luobo_read/sources/source_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _manifestJson(String id, {String name = '示例源'}) =>
    jsonEncode(<String, dynamic>{
      'id': id,
      'displayName': name,
      'apiHosts': <String>['api.$id.example.com'],
      'imageHosts': <String>['img.$id.example.com'],
      'endpoints': <dynamic>[
        <String, dynamic>{'name': 'search', 'path': '/api/search'},
      ],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('导入自定义源后持久化并注册到注册表', () async {
    final registry = SourceRegistry();
    final store = CustomSourceStore(registry: registry);

    final manifest = await store.importJson(_manifestJson('demo', name: '演示源'));

    expect(manifest.id, 'demo');
    expect(store.manifests, hasLength(1));
    expect(registry.find('demo'), isNotNull);
    expect(registry.find('demo')!.displayName, '演示源');
    expect(registry.find('demo')!.requestProfile.imageHosts, <String>[
      'img.demo.example.com',
    ]);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(CustomSourceStore.storageKey);
    expect(raw, isNotNull);
    final decoded = jsonDecode(raw!) as List<dynamic>;
    expect(decoded, hasLength(1));
    expect((decoded.single as Map)['id'], 'demo');
  });

  test('重新创建 store 可从本地恢复源', () async {
    final first = CustomSourceStore(registry: SourceRegistry());
    await first.importJson(_manifestJson('saved'));

    final registry = SourceRegistry();
    final second = CustomSourceStore(registry: registry);
    await second.load();

    expect(second.manifests.map((m) => m.id), <String>['saved']);
    expect(registry.find('saved'), isNotNull);
  });

  test('同 ID 再次导入会覆盖，不重复注册', () async {
    final registry = SourceRegistry();
    final store = CustomSourceStore(registry: registry);
    await store.importJson(_manifestJson('demo', name: '旧名称'));
    await store.importJson(_manifestJson('demo', name: '新名称'));

    expect(store.manifests, hasLength(1));
    expect(store.manifests.single.displayName, '新名称');
    expect(registry.find('demo')!.displayName, '新名称');
  });

  test('删除自定义源会同步从注册表和本地移除', () async {
    final registry = SourceRegistry();
    final store = CustomSourceStore(registry: registry);
    await store.importJson(_manifestJson('demo'));

    expect(await store.remove('demo'), isTrue);
    expect(store.manifests, isEmpty);
    expect(registry.find('demo'), isNull);
    expect(await store.remove('demo'), isFalse);

    final reloaded = CustomSourceStore(registry: SourceRegistry());
    await reloaded.load();
    expect(reloaded.manifests, isEmpty);
  });

  test('拒绝非法 JSON 与覆盖内置源', () async {
    final store = CustomSourceStore(registry: SourceRegistry());
    await expectLater(store.importJson('not json'), throwsFormatException);
    await expectLater(
      store.importJson(jsonEncode(<String, dynamic>{'id': 'x'})),
      throwsFormatException,
    );
    await expectLater(
      store.importJson(_manifestJson('hot')),
      throwsFormatException,
    );
    expect(store.manifests, isEmpty);
  });
}
