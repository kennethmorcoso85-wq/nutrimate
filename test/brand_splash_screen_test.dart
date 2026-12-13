import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nutrimate/widgets/brand_splash_screen.dart';

void main() {
  testWidgets('shows the NutriMate logo and real startup loading state', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: BrandSplashScreen()));
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.bySemanticsLabel('NutriMate'), findsOneWidget);
    expect(find.text('Preparing your NutriMate experience...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);

    for (final size in [const Size(480, 320), const Size(600, 960)]) {
      tester.view.physicalSize = size;
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('shows a recoverable error state', (tester) async {
    var retried = false;
    await tester.pumpWidget(
      MaterialApp(
        home: BrandSplashScreen(
          error: 'The API request timed out.',
          onRetry: () => retried = true,
        ),
      ),
    );

    expect(find.text('The API request timed out.'), findsOneWidget);
    await tester.tap(find.text('Retry connection'));
    expect(retried, isTrue);
  });
}
