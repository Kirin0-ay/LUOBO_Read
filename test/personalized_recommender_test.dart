import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/personalized_recommender.dart';

class _Item {
  const _Item(this.id, this.popular);
  final String id;
  final int popular;
}

void main() {
  test(
    'stratifyByPopularity mixes high and low pools, excludes favorites, and sorts descending',
    () {
      final high = [for (var i = 0; i < 20; i++) _Item('h$i', 10000 - i * 100)];
      final low = [for (var i = 0; i < 20; i++) _Item('l$i', 500 - i * 10)];

      final result = PersonalizedRecommender.stratifyByPopularity<_Item>(
        highPool: high,
        lowPool: low,
        popularityOf: (e) => e.popular,
        keyOf: (e) => e.id,
        excludeKeys: const {'h0', 'l0'},
        random: math.Random(42),
        targetCount: 10,
      );

      expect(result.length, 10);
      expect(result.any((e) => e.id == 'h0' || e.id == 'l0'), isFalse);

      final highCount = result.where((e) => e.id.startsWith('h')).length;
      final lowCount = result.where((e) => e.id.startsWith('l')).length;
      expect(highCount, 5);
      expect(lowCount, 5);

      for (var i = 1; i < result.length; i++) {
        expect(result[i - 1].popular >= result[i].popular, isTrue);
      }
    },
  );

  test(
    'stratifyByPopularity backfills when one pool is smaller than quota',
    () {
      final high = [for (var i = 0; i < 12; i++) _Item('h$i', 5000 - i * 50)];
      final low = [const _Item('l0', 100), const _Item('l1', 80)];

      final result = PersonalizedRecommender.stratifyByPopularity<_Item>(
        highPool: high,
        lowPool: low,
        popularityOf: (e) => e.popular,
        keyOf: (e) => e.id,
        excludeKeys: const {},
        random: math.Random(7),
        targetCount: 10,
      );

      expect(result.length, 10);
      expect(result.where((e) => e.id.startsWith('l')).length, 2);
      expect(result.where((e) => e.id.startsWith('h')).length, 8);
    },
  );
}
