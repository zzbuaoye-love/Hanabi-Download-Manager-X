import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hanabi_download_manager_x/widgets/page_transition.dart';

void main() {
  testWidgets(
      'Switching all 6 transition styles in-place and across pages/tabs throws no exceptions',
      (tester) async {
    var style = AppPageTransitionStyle.drillIn;
    var pageKey = 'settings';
    var stackIndex = 0;
    var tabIndex = 3;
    late StateSetter rebuild;

    await tester.pumpWidget(
      FluentApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return PageTransition(
              pageKey: pageKey,
              style: style,
              child: IndexedStack(
                index: stackIndex,
                children: [
                  WinUiEntranceMotion.buildSwitcher(
                    style: style,
                    child: ListView(
                      key: ValueKey<int>(tabIndex),
                      children: [Text('Settings Tab $tabIndex')],
                    ),
                  ),
                  ListView(
                    key: const ValueKey<String>('downloads'),
                    children: const [Text('Downloads')],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    await tester.pumpAndSettle();

    // 1. Click through every style while staying on the exact same settings tab.
    for (final nextStyle in AppPageTransitionStyle.values) {
      rebuild(() => style = nextStyle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull,
          reason: 'In-place switch to $nextStyle failed');
    }

    // 2. Switch tabs and outer pages for every style.
    for (var i = 0; i < AppPageTransitionStyle.values.length; i++) {
      final nextStyle = AppPageTransitionStyle.values[i];
      rebuild(() {
        style = nextStyle;
        tabIndex = i % 4;
      });
      for (var step = 0; step < 12; step++) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(tester.takeException(), isNull,
          reason: 'Tab switch under $nextStyle failed');

      rebuild(() {
        pageKey = i.isEven ? 'downloads' : 'settings';
        stackIndex = i.isEven ? 1 : 0;
      });
      for (var step = 0; step < 12; step++) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(tester.takeException(), isNull,
          reason: 'Page switch under $nextStyle failed');
    }
  });

  testWidgets(
      'AnimatedIndexedStack cross-fades outgoing & incoming slots while preserving scroll state across dynamic insertions',
      (tester) async {
    var index = 0;
    var showExtra = false;
    var style = AppPageTransitionStyle.drillIn;
    final scrollCtrl = ScrollController();
    addTearDown(scrollCtrl.dispose);
    late StateSetter rebuild;

    await tester.pumpWidget(
      FluentApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            final items = <Widget>[
              ListView.builder(
                key: const ValueKey('page_a'),
                controller: scrollCtrl,
                itemCount: 50,
                itemBuilder: (_, i) => SizedBox(height: 40, child: Text('A$i')),
              ),
              if (showExtra)
                const SizedBox(key: ValueKey('page_extra'), child: Text('Extra')),
              const SizedBox(key: ValueKey('page_b'), child: Text('Page B')),
            ];
            return AnimatedIndexedStack(
              index: index,
              style: style,
              children: items,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(scrollCtrl.offset, greaterThan(200));

    // Switch to Page B across styles and insert dynamic slot without losing Page A scroll offset
    for (final s in AppPageTransitionStyle.values) {
      rebuild(() {
        style = s;
        showExtra = true;
        index = 2;
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();

      rebuild(() => index = 0);
      await tester.pumpAndSettle();
      expect(scrollCtrl.offset, greaterThan(200));
    }
  });
}
