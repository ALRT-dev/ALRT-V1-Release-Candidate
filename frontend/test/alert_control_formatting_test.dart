import 'dart:ui' show Tristate;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazard_app/features/shared/models/hazard_category_model.dart';
import 'package:hazard_app/features/shared/views/widgets/alert_source_heading.dart';
import 'package:hazard_app/features/shared/views/widgets/category_filter_chip.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget child, {
    double scale = 2,
  }) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      ScreenUtilInit(
        designSize: const Size(375, 812),
        builder: (_, __) => MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(320, 800),
              textScaler: TextScaler.linear(scale),
            ),
            child: Scaffold(
              body: Padding(padding: const EdgeInsets.all(24), child: child),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'native level, full agency and posted time fit narrow large text',
    (tester) async {
      await show(
        tester,
        const AlertSourceHeading(
          shape: Icon(Icons.diamond, size: 20),
          label: 'USGS PAGER: GREEN',
          sourceName: 'USGS Earthquake Hazards Program',
          postedLabel: 'Posted 4 hours ago',
          levelColor: Colors.green,
          stackMetadata: true,
        ),
      );
      expect(tester.takeException(), isNull);
      final metadata = find.text(
        'USGS Earthquake Hazards Program · Posted 4 hours ago',
      );
      expect(metadata, findsOneWidget);
      final text = tester.widget<Text>(metadata);
      expect(text.maxLines, isNull);
      expect(text.overflow, isNull);
      expect(tester.getRect(metadata).right, lessThanOrEqualTo(296));
    },
  );

  testWidgets('category selection wraps long names and exposes state', (
    tester,
  ) async {
    bool? selected;
    await show(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: CategoryFilterChip(
          category: const HazardCategory(
            id: 'utilitiesAndInfrastructure',
            name: 'Utilities & Infrastructure',
          ),
          isSelected: false,
          onToggle: (value) => selected = value,
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final control = find.bySemanticsLabel('Utilities & Infrastructure');
    expect(control, findsOneWidget);
    expect(tester.getSize(control).height, greaterThanOrEqualTo(48));
    final data = tester.getSemantics(control).getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.flagsCollection.isSelected, isNot(Tristate.none));
    expect(data.flagsCollection.isSelected, Tristate.isFalse);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    await tester.tap(control);
    expect(selected, isTrue);
    selected = null;
    Focus.of(
      tester.element(find.text('Utilities & Infrastructure')),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, isTrue);
  });
}
