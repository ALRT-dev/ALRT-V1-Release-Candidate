import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hazard_app/features/shared/enums/hazard_severity_band_types.dart';
import 'package:hazard_app/features/shared/models/hazard_category_model.dart';
import 'package:hazard_app/features/shared/models/hazard_model.dart';
import 'package:hazard_app/features/shared/models/hazard_source_model.dart';
import 'package:hazard_app/features/shared/views/widgets/hazard_artwork.dart';
import 'package:hazard_app/features/map/views/widgets/alert_feed_row.dart';
import 'package:hazard_app/features/shared/views/widgets/view_hazard_widgets/source_shape_glyph.dart';

void main() {
  const source = HazardSource(id: 'earthquakeUsgs', name: 'USGS');
  const weather = HazardCategory(
    id: 'weatherAndEnvironment',
    name: 'Weather & Environment',
  );
  Hazard earthquake(
    String? level, {
    String sourceId = 'earthquakeUsgs',
    bool aws = false,
  }) => Hazard(
    title: 'M 4.5 near Green Valley',
    categoryId: 'earthquake',
    category: weather,
    source: sourceId == 'earthquakeUsgs' ? source : HazardSource(id: sourceId),
    isAwsCompliant: aws,
    nativeWarningLevel: level,
    severityBand: HazardSeverityBand.monitor,
  );

  test('USGS PAGER native impact colours override ALRT magnitude band', () {
    for (final row in [
      ('green', const Color(0xFF00B383)),
      ('yellow', const Color(0xFFFBE032)),
      ('orange', const Color(0xFFFF6B01)),
      ('red', const Color(0xFFFF2020)),
    ]) {
      expect(earthquake(row.$1).color, row.$2, reason: 'USGS PAGER ${row.$1}');
    }
  });

  test(
    'native impact interpretation is source scoped and never guessed from places',
    () {
      expect(
        earthquake('green', sourceId: 'waDfes').color,
        const Color(0xFFFBE032),
      );
      expect(earthquake('green', aws: true).color, const Color(0xFFFBE032));
      expect(earthquake('unknown').color, const Color(0xFFFBE032));
      expect(earthquake(null).color, const Color(0xFFFBE032));
      expect(
        earthquake('yellow', sourceId: 'gdacsGlobal').color,
        const Color(0xFFFBE032),
      );
    },
  );

  test(
    'USGS map earthquake uses native green diamond instead of monitor yellow',
    () {
      final green = BitmapDescriptor.defaultMarkerWithHue(10);
      final yellow = BitmapDescriptor.defaultMarkerWithHue(20);
      expect(
        earthquake('green').getMarkerBitmapDescriptor({
          'event_gdacs_earthquake_green': green,
          'event_non_aws_earthquake_monitor': yellow,
        }),
        same(green),
      );
    },
  );

  testWidgets(
    'USGS list and detail artwork uses the native green earthquake, not a parent cloud',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: HazardArtwork(hazard: earthquake('green'))),
      );
      final image = tester.widget<Image>(find.byType(Image));
      expect(
        (image.image as AssetImage).assetName,
        'assets/images/hazards/gdacs/earthquake_green.png',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search row names USGS PAGER and uses the published native colour',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: ScreenUtilInit(
            designSize: const Size(375, 812),
            builder: (_, __) => MaterialApp(
              home: Scaffold(body: AlertFeedRow(hazard: earthquake('green'))),
            ),
          ),
        ),
      );
      expect(find.text('USGS PAGER: GREEN'), findsOneWidget);
      expect(
        tester.widget<SourceShapeGlyph>(find.byType(SourceShapeGlyph)).color,
        const Color(0xFF00B383),
      );
      expect(
        tester
            .widgetList<Container>(find.byType(Container))
            .any((container) => container.color == const Color(0xFF00B383)),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unrecognised GDACS native level never creates a green search badge',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: ScreenUtilInit(
            designSize: const Size(375, 812),
            builder: (_, __) => MaterialApp(
              home: Scaffold(
                body: AlertFeedRow(
                  hazard: earthquake('unknown', sourceId: 'gdacsGlobal'),
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        tester.widget<SourceShapeGlyph>(find.byType(SourceShapeGlyph)).color,
        const Color(0xFFFBE032),
      );
      expect(find.textContaining('LOW IMPACT'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
