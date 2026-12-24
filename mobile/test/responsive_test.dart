import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;
import 'package:flowance/widgets/responsive_frame.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<Rect> childRect(WidgetTester t, Size size, {EdgeInsets padding = EdgeInsets.zero, List<DisplayFeature> features = const []}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(padding: padding, displayFeatures: features), child: w!),
      home: const Scaffold(body: ResponsiveFrame(child: SizedBox.expand(key: ValueKey('c')))),
    ));
    return t.getRect(find.byKey(const ValueKey('c')));
  }

  testWidgets('phone portrait: child fills the screen', (t) async {
    expect(await childRect(t, const Size(393, 852)), const Rect.fromLTWH(0, 0, 393, 852));
  });

  testWidgets('landscape with a Dynamic Island / notch inset keeps content clear of it', (t) async {
    final r = await childRect(t, const Size(852, 393), padding: const EdgeInsets.only(left: 59, top: 0, right: 0));
    expect(r.left, greaterThanOrEqualTo(59));
  });

  testWidgets('tablet / unfolded: phone-width column, centred', (t) async {
    final r = await childRect(t, const Size(1200, 800));
    expect(r.width, kMaxContentWidth);
    expect((r.center.dx - 600).abs(), lessThan(1));
  });

  testWidgets('dual-screen hinge: content stays on one side and never under the hinge', (t) async {
    const hinge = DisplayFeature(bounds: Rect.fromLTWH(540, 0, 60, 720), type: DisplayFeatureType.hinge, state: DisplayFeatureState.postureFlat);
    final r = await childRect(t, const Size(1140, 720), features: const [hinge]);
    expect(r.right <= 540 || r.left >= 600, isTrue, reason: 'child rect $r overlaps the hinge');
  });
}
