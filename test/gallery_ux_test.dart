import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tesla_custom_wraps/screens/home_page.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('HomePage ready-made tiles open in the studio', (
    WidgetTester tester,
  ) async {
    // Increase screen size to avoid overflows and ensure all widgets are in view
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Enable semantics for the test
    final SemanticsHandle handle = tester.ensureSemantics();

    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await tester.pumpAndSettle();

    // The ready-made section sits below the hero and the vehicle carousel,
    // so it has to be scrolled into view before the tiles exist.
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -1600),
    );
    await tester.pumpAndSettle();

    // Tiles are actions that open a preset in the studio, not decoration.
    expect(find.byTooltip('Like this design'), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp(r'Open .* wrap .* in studio')),
      findsAtLeastNWidgets(1),
    );

    handle.dispose();
  });
}
