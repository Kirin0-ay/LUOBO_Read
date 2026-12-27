import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/widgets/home_panel_kit.dart';

void main() {
  group('ResponsiveCoverGrid', () {
    test('calculates compact mobile columns and desktop density columns', () {
      expect(ResponsiveCoverGrid.columnCount(360), 3);
      expect(ResponsiveCoverGrid.columnCount(420), 4);
      expect(ResponsiveCoverGrid.columnCount(900), 6);
      expect(ResponsiveCoverGrid.columnCount(1600), 9);
    });

    test(
      'mangaDelegate uses responsive crossAxisCount and default spacing',
      () {
        final delegate = ResponsiveCoverGrid.mangaDelegate(1600);
        expect(delegate.crossAxisCount, 9);
        expect(
          delegate.childAspectRatio,
          ResponsiveCoverGrid.defaultMangaAspectRatio,
        );
        expect(delegate.mainAxisSpacing, ResponsiveCoverGrid.defaultSpacing);
        expect(delegate.crossAxisSpacing, ResponsiveCoverGrid.defaultSpacing);
      },
    );

    testWidgets('novelDelegate scales text area with textScaler', (
      tester,
    ) async {
      late SliverGridDelegateWithFixedCrossAxisCount normalDelegate;
      late SliverGridDelegateWithFixedCrossAxisCount largeTextDelegate;

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.noScaling),
            child: Builder(
              builder: (context) {
                normalDelegate = ResponsiveCoverGrid.novelDelegate(
                  context,
                  900,
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: Builder(
              builder: (context) {
                largeTextDelegate = ResponsiveCoverGrid.novelDelegate(
                  context,
                  900,
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(normalDelegate.crossAxisCount, 6);
      expect(largeTextDelegate.crossAxisCount, 6);
      expect(
        largeTextDelegate.mainAxisExtent!,
        greaterThan(normalDelegate.mainAxisExtent!),
      );
    });
  });

  group('HomePanelStyle', () {
    test(
      'produces distinct colors for all tones in both light and dark modes',
      () {
        for (final brightness in [Brightness.light, Brightness.dark]) {
          final cs = ColorScheme.fromSeed(
            seedColor: const Color(0xFF8C5368),
            brightness: brightness,
          );
          final styles = {
            for (final tone in HomePanelTone.values)
              tone: HomePanelStyle.resolve(cs, tone),
          };

          final accents = styles.values.map((s) => s.accentColor).toSet();
          final panels = styles.values.map((s) => s.panelColor).toSet();
          final borders = styles.values.map((s) => s.borderColor).toSet();
          final tracks = styles.values.map((s) => s.pillTrackColor).toSet();

          expect(accents.length, HomePanelTone.values.length);
          expect(panels.length, HomePanelTone.values.length);
          expect(borders.length, HomePanelTone.values.length);
          expect(tracks.length, HomePanelTone.values.length);
        }
      },
    );
  });

  group('HomeOrderingPillBar', () {
    testWidgets('renders options and triggers callbacks on tap', (
      tester,
    ) async {
      var selected = 'updated';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                final style = HomePanelStyle.resolve(
                  Theme.of(context).colorScheme,
                  HomePanelTone.updated,
                );
                return HomeOrderingPillBar(
                  accentColor: style.accentColor,
                  trackColor: style.pillTrackColor,
                  options: [
                    HomeOrderingPillOption(
                      label: '更新',
                      selected: selected == 'updated',
                      onTap: () => setState(() => selected = 'updated'),
                    ),
                    HomeOrderingPillOption(
                      label: '热度',
                      selected: selected == 'popular',
                      onTap: () => setState(() => selected = 'popular'),
                    ),
                    HomeOrderingPillOption(
                      label: '已完结',
                      selected: selected == 'finished',
                      onTap: () => setState(() => selected = 'finished'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('更新'), findsOneWidget);
      expect(find.text('热度'), findsOneWidget);
      expect(find.text('已完结'), findsOneWidget);

      await tester.tap(find.text('热度'));
      await tester.pumpAndSettle();
      expect(selected, 'popular');

      await tester.tap(find.text('已完结'));
      await tester.pumpAndSettle();
      expect(selected, 'finished');
    });
  });
}
