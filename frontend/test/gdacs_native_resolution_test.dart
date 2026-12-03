import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hazard_app/features/map/views/widgets/alert_feed_row.dart';
import 'package:hazard_app/features/shared/enums/hazard_severity_band_types.dart';
import 'package:hazard_app/features/shared/models/hazard_model.dart';
import 'package:hazard_app/features/shared/models/hazard_source_model.dart';
import 'package:hazard_app/features/shared/views/widgets/hazard_artwork.dart';
import 'package:hazard_app/features/shared/views/widgets/view_hazard_widgets/source_shape_glyph.dart';

void main() {
  Hazard gdacs(
    String? native, {
    String title = 'Green earthquake alert in Example',
  }) => Hazard(
    source: const HazardSource(id: 'gdacsGlobal'),
    categoryId: 'earthquake',
    title: title,
    nativeWarningLevel: native,
    severityBand: HazardSeverityBand.monitor,
  );
  Future<void> expectDisplay(
    WidgetTester tester,
    Hazard hazard,
    String label,
    Color color,
    String asset,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: ScreenUtilInit(
          designSize: const Size(375, 812),
          builder: (_, __) => MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  AlertFeedRow(hazard: hazard),
                  HazardArtwork(hazard: hazard),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text(label), findsOneWidget);
    expect(
      tester.widget<SourceShapeGlyph>(find.byType(SourceShapeGlyph)).color,
      color,
    );
    expect(
      tester
          .widgetList<Container>(find.byType(Container))
          .any((c) => c.color == color),
      isTrue,
    );
    expect(
      (tester.widget<Image>(find.byType(Image)).image as AssetImage).assetName,
      asset,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'absent GDACS native level shares strict issued heading across label stripe and artwork',
    (tester) async {
      for (final native in [null, '  ']) {
        final hazard = gdacs(native);
        expect(hazard.color, const Color(0xFF00B383));
        expect(hazard.gdacsArtName, 'gdacs/earthquake_green');
        await expectDisplay(
          tester,
          hazard,
          'GDACS: LOW IMPACT',
          const Color(0xFF00B383),
          'assets/images/hazards/gdacs/earthquake_green.png',
        );
      }
    },
  );

  testWidgets(
    'unrecognised explicit GDACS native level suppresses a green issued heading everywhere',
    (tester) async {
      final hazard = gdacs('unknown');
      expect(hazard.gdacsArtName, isNull);
      expect(hazard.nativeImpactDisplay, isNull);
      expect(hazard.color, const Color(0xFFFBE032));
      final green = BitmapDescriptor.defaultMarkerWithHue(10);
      final yellow = BitmapDescriptor.defaultMarkerWithHue(20);
      expect(
        hazard.getMarkerBitmapDescriptor({
          'event_gdacs_earthquake_green': green,
          'event_non_aws_earthquake_monitor': yellow,
        }),
        same(yellow),
      );
      await expectDisplay(
        tester,
        hazard,
        'OFFICIAL',
        const Color(0xFFFBE032),
        'assets/images/hazards/non_aws/earthquake_monitor.png',
      );
    },
  );

  test(
    'explicit GDACS level wins and place words never supply a native level',
    () {
      expect(gdacs('red').gdacsArtName, 'gdacs/earthquake_red');
      expect(gdacs('red').color, const Color(0xFFFF2020));
      final place = gdacs(null, title: 'Earthquake in Green Valley');
      expect(place.gdacsArtName, isNull);
      expect(place.nativeImpactDisplay, isNull);
      expect(place.color, const Color(0xFFFBE032));
      final pager = gdacs(
        null,
      ).copyWith(source: const HazardSource(id: 'earthquakeUsgs'));
      expect(pager.nativeImpactDisplay, isNull);
      expect(pager.color, const Color(0xFFFBE032));
    },
  );
}
