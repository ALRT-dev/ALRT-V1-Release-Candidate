import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazard_app/features/notification/providers/alerts_display_provider.dart';
import 'package:hazard_app/features/notification/providers/notifications_feed_provider.dart';
import 'package:hazard_app/features/notification/providers/states/notifications_feed_provider_state.dart';
import 'package:hazard_app/features/notification/views/widgets/notifications_appbar.dart';
import 'package:hazard_app/features/shared/providers/hazard_filters_provider.dart';
import 'package:hazard_app/features/shared/providers/states/hazard_filters_provider_state.dart';

class FilterFixture extends StateNotifier<HazardFiltersProviderState>
    implements HazardFiltersProvider {
  FilterFixture() : super(const HazardFiltersProviderState());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FeedFixture extends StateNotifier<NotificationsFeedProviderState>
    implements NotificationsFeedProvider {
  FeedFixture() : super(const NotificationsFeedProviderState());
  @override
  Future<void> getNotificationsFeedHazards({bool silent = false}) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final textScale in [1.0, 2.0]) {
    testWidgets(
      'explicit alert views remain usable at narrow width and text scale $textScale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              providerOfHazardFilters(
                NotificationsAppBar.filtersKey,
              ).overrideWith((ref) => FilterFixture()),
              providerOfNotificationsFeed.overrideWith((ref) => FeedFixture()),
            ],
            child: ScreenUtilInit(
              designSize: const Size(390, 844),
              builder: (_, _) => MaterialApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(textScale)),
                  child: child!,
                ),
                home: const Scaffold(
                  body: CustomScrollView(slivers: [NotificationsAppBar()]),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(NotificationsAppBar)),
        );
        expect(container.read(providerOfShowSavedLocationsOnly), isFalse);
        await tester.tap(find.text('Saved locations'));
        await tester.pumpAndSettle();
        expect(container.read(providerOfShowSavedLocationsOnly), isTrue);
        expect(find.text('Manage'), findsOneWidget);
        await tester.tap(find.text('Map area'));
        await tester.pumpAndSettle();
        expect(container.read(providerOfShowSavedLocationsOnly), isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
