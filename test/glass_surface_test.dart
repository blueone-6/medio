import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/widgets/home/glass_surface.dart';

void main() {
  testWidgets('GlassSurface reports press-down before the tap completes',
      (tester) async {
    var downs = 0;
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: GlassSurface(
              onTap: () => taps++,
              onTapDown: () => downs++,
              child: const SizedBox(
                width: 120,
                height: 80,
                child: Text('card'),
              ),
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(tester.getCenter(find.text('card')));
    // InkWell reports onTapDown after the press timeout, before release.
    await tester.pump(const Duration(milliseconds: 150));
    expect(downs, 1, reason: 'press-down must fire while the finger is down');
    expect(taps, 0, reason: 'the tap must not have completed yet');

    await gesture.up();
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('GlassSurface without onTapDown still taps normally',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: GlassSurface(
              onTap: () => taps++,
              child: const SizedBox(
                width: 120,
                height: 80,
                child: Text('card'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('card'));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });
}
