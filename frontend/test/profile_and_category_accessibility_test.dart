import 'dart:ui' show Tristate;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazard_app/features/profile/models/safety_cohort.dart';
import 'package:hazard_app/features/profile/providers/safety_profile_provider.dart';
import 'package:hazard_app/features/profile/views/screens/safety_profile_screen.dart';
import 'package:hazard_app/features/shared/models/hazard_category_model.dart';
import 'package:hazard_app/features/shared/views/widgets/filter_widgets/category_grid_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    ProviderContainer? container,
    double textScale = 2,
  }) async {
    await tester.binding.setSurfaceSize(const Size(320, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container ?? ProviderContainer(),
        child: ScreenUtilInit(
          designSize: const Size(375, 812),
          builder: (_, __) => MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
              child: child,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('profile cohort labels wrap on a narrow screen at 2x text', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await show(tester, const SafetyProfileScreen(), container: container);
    await tester.scrollUntilVisible(
      find.text('Mobility or disability needs'),
      250,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'profile choices expose selection and support keyboard toggling',
    (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await show(
        tester,
        const SafetyProfileScreen(),
        container: container,
        textScale: 1,
      );
      final label = find.text('Older person');
      await tester.ensureVisible(label);
      var data = tester.getSemantics(label).getSemanticsData();
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.flagsCollection.isSelected, Tristate.isFalse);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      final action = find.ancestor(of: label, matching: find.byType(InkWell));
      expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
      Focus.of(tester.element(label)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        container.read(providerOfSafetyProfile),
        contains(SafetyCohort.older),
      );
      data = tester.getSemantics(label).getSemanticsData();
      expect(data.flagsCollection.isSelected, Tristate.isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(
        container.read(providerOfSafetyProfile),
        isNot(contains(SafetyCohort.older)),
      );
      semantics.dispose();
    },
  );

  testWidgets(
    'category tiles grow for 2x text and preserve All selection rules',
    (
      tester,
    ) async {
      const weather = HazardCategory(
        id: 'weather',
        name: 'Weather and environment',
      );
      const health = HazardCategory(
        id: 'health',
        name: 'Health and air quality',
      );
      var selected = <String>{'weather', 'health'};
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await show(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => CategoryGridPicker(
                categories: const [weather, health],
                selectedIds: selected,
                onToggle: (category) => setState(() {
                  if (!selected.remove(category.id)) selected.add(category.id);
                }),
                onSelectOnly: (category) =>
                    setState(() => selected = {category.id}),
                onSelectAll: () =>
                    setState(() => selected = {'weather', 'health'}),
              ),
            ),
          ),
        ),
        container: container,
      );
      expect(tester.takeException(), isNull);
      for (final category in [weather, health]) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text(category.name!),
        );
        expect(
          paragraph.didExceedMaxLines,
          isFalse,
          reason: 'The complete category name must be readable at 2x text.',
        );
      }
      await tester.tap(find.text(weather.name!));
      await tester.pumpAndSettle();
      expect(selected, {'weather'});
      await tester.tap(find.text(weather.name!));
      await tester.pumpAndSettle();
      expect(selected, {'weather', 'health'});
      await tester.tap(find.text('All categories'));
      await tester.pumpAndSettle();
      expect(selected, {'weather', 'health'});
      expect(tester.takeException(), isNull);
    },
  );
}
