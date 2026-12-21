import 'package:fira_player/src/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('FiraApp boots to home cinema shell and switches tabs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const ProviderScope(child: FiraApp()));
    await tester.pumpAndSettle();

    expect(find.text('焰狮影院'), findsWidgets);
    expect(find.text('点亮你的私人影院'), findsOneWidget);

    // 切换到「设置」页验证四语与主题控件正常渲染
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('外观与影院主题'), findsOneWidget);
    expect(find.text('LGPL LIBMPV'), findsOneWidget);

    // 验证四语实时切换（切换到 English）
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsOneWidget);
    final verticalList = find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .last;
    await tester.scrollUntilVisible(
      find.text('Metadata & Scraping (Zero-Key)'),
      300,
      scrollable: verticalList,
    );
    expect(find.text('Metadata & Scraping (Zero-Key)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Playback Engine'),
      300,
      scrollable: verticalList,
    );
    expect(find.text('Playback Engine'), findsOneWidget);
  });
}
