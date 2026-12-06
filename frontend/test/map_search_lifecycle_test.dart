import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazard_app/features/map/models/alrt_location_bounds_model.dart';
import 'package:hazard_app/features/map/models/google_place_model.dart';
import 'package:hazard_app/features/map/providers/map_provider.dart';
import 'package:hazard_app/features/map/providers/places_provider.dart';
import 'package:hazard_app/features/map/providers/states/map_provider_state.dart';
import 'package:hazard_app/features/map/providers/states/places_provider_state.dart';
import 'package:hazard_app/features/map/views/widgets/map_search_sheet.dart';
import 'package:hazard_app/features/map/views/widgets/map_searchbar.dart';
import 'package:hazard_app/features/shared/models/error_model.dart';

const place = GooglePlace(
  placeId: 'perth',
  name: 'Perth',
  description: 'Perth WA',
  address: 'Perth, Australia',
  latitude: -31.95,
  longitude: 115.86,
  bounds: AlrtLocationBounds(
    northeastLat: -31.9,
    northeastLng: 115.9,
    southwestLat: -32,
    southwestLng: 115.8,
  ),
);

// No native map is needed to test the search sheet's focus and route ownership.
class MapFixture extends StateNotifier<MapProviderState>
    implements MapProvider {
  MapFixture()
    : super(
        MapProviderState(
          getMapHazardsCancelToken: CancelToken(),
          getHazardsToAvoidCancelToken: CancelToken(),
        ),
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class CompletingPlacesFixture extends PlacesProvider {
  CompletingPlacesFixture(Ref ref, PlacesProviderState state)
    : super(ref: ref, state: state);
  @override
  Future<void> getPlaces({bool showOnlyCities = false}) async {
    state = state.copyWith(
      places: [place],
      getPlacesState: const GetPlacesState.success([place]),
    );
  }
}

Future<void> pumpSearchHost(
  WidgetTester tester,
  void Function(GooglePlace) onPick, {
  bool mapLauncher = false,
  PlacesProviderState? placesState,
  bool completePending = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        providerOfMap.overrideWith((ref) => MapFixture()),
        providerOfPlacesForMap.overrideWith(
          (ref) => completePending
              ? CompletingPlacesFixture(ref, placesState!)
              : PlacesProvider(
                  ref: ref,
                  state:
                      placesState ??
                      const PlacesProviderState(
                        searchString: 'perth',
                        places: [place],
                        getPlacesState: GetPlacesState.success([place]),
                      ),
                ),
        ),
      ],
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder: (_, _) => MaterialApp(
          home: Scaffold(
            body: mapLauncher
                ? const MapSearchbar()
                : Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showMapSearchSheet(
                        context: context,
                        onPlaceSelected: onPick,
                      ),
                      child: const Text('Open search'),
                    ),
                  ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(
    mapLauncher ? find.byType(TextFormField) : find.text('Open search'),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.showKeyboard(
    find.descendant(
      of: find.byType(MapSearchSheet),
      matching: find.byType(TextField),
    ),
  );
}

void main() {
  testWidgets(
    'reopening a cancelled pending query resumes results instead of spinning forever',
    (tester) async {
      await pumpSearchHost(
        tester,
        (_) {},
        completePending: true,
        placesState: const PlacesProviderState(
          searchString: 'perth',
          getPlacesState: GetPlacesState.loading(),
        ),
      );
      await tester.pump();
      // Owner, 6 Dec 2026: a result offers Route or Save; tapping it shows it.
      expect(find.text('Route'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'failed place searches show a recoverable error instead of no matches',
    (tester) async {
      await pumpSearchHost(
        tester,
        (_) {},
        placesState: const PlacesProviderState(
          searchString: 'perth',
          getPlacesState: GetPlacesState.error(AppError(message: 'offline')),
        ),
      );
      expect(find.textContaining('could not be loaded'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('Nothing matches'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets('the map launcher does not recapture typing after cancel', (
    tester,
  ) async {
    await pumpSearchHost(tester, (_) {}, mapLauncher: true);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.byType(MapSearchSheet), findsNothing);
    await tester.tap(find.byType(TextFormField));
    await tester.pumpAndSettle();
    expect(find.byType(MapSearchSheet), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets(
    'dragging search away releases typing and does not select a place',
    (tester) async {
      var selections = 0;
      await pumpSearchHost(tester, (_) => selections++);
      await tester.dragFrom(
        tester.getTopLeft(find.byType(MapSearchSheet)) + const Offset(100, 12),
        const Offset(0, 700),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MapSearchSheet), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(selections, 0);
    },
  );
  testWidgets(
    'choosing a place releases the search keyboard before moving the map',
    (tester) async {
      GooglePlace? picked;
      bool? keyboardAtSelection;
      await pumpSearchHost(tester, (value) {
        picked = value;
        keyboardAtSelection = tester.testTextInput.isVisible;
      });
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.text('Perth'));
      await tester.pumpAndSettle();
      expect(picked?.placeId, 'perth');
      expect(keyboardAtSelection, isFalse);
      expect(find.byType(MapSearchSheet), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
    },
  );

  testWidgets('cancel closes typing and the search can be reopened', (
    tester,
  ) async {
    var selections = 0;
    await pumpSearchHost(tester, (_) => selections++);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(selections, 0);
    await tester.tap(find.text('Open search'));
    await tester.pumpAndSettle();
    expect(find.byType(MapSearchSheet), findsOneWidget);
    await tester.tap(find.text('Perth'));
    await tester.pumpAndSettle();
    expect(selections, 1);
  });
}
