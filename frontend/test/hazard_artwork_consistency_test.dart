import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hazard_app/features/shared/enums/hazard_severity_band_types.dart';
import 'package:hazard_app/features/shared/models/hazard_category_model.dart';
import 'package:hazard_app/features/shared/models/hazard_model.dart';
import 'package:hazard_app/features/shared/models/hazard_source_model.dart';
import 'package:hazard_app/features/shared/utils/event_icon_assets.dart';
import 'package:hazard_app/features/shared/views/widgets/hazard_artwork.dart';
import 'package:hazard_app/features/shared/views/widgets/view_hazard_widgets/source_shape_glyph.dart';

void main() {
  tearDown(EventIconAssets.overrides.clear);

  Future<void> expectAsset(
    WidgetTester tester,
    Hazard hazard,
    String path,
  ) async {
    await tester.pumpWidget(MaterialApp(home: HazardArtwork(hazard: hazard)));
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<AssetImage>());
    expect((image.image as AssetImage).assetName, path);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  const bushfire = HazardCategory(
    id: 'bushfire',
    name: 'Bushfire',
    parentId: 'weatherAndEnvironment',
    parent: HazardCategory(
      id: 'weatherAndEnvironment',
      name: 'Weather & Environment',
    ),
  );

  testWidgets(
    'typed vehicle fire uses existing flame diamond on cards and maps',
    (tester) async {
      const hazard = Hazard(
        categoryId: 'vehicleFire',
        category: HazardCategory(
          id: 'vehicleFire',
          name: 'Vehicle fire',
          parentId: 'trafficAndTransport',
        ),
        severityBand: HazardSeverityBand.monitor,
      );
      final flame = BitmapDescriptor.defaultMarkerWithHue(10);
      final placeholder = BitmapDescriptor.defaultMarkerWithHue(20);
      expect(
        hazard.getMarkerBitmapDescriptor({
          'event_non_aws_otherFire_monitor': flame,
          'event_non_aws_vehicleFire_monitor': placeholder,
        }),
        same(flame),
      );
      await expectAsset(
        tester,
        hazard,
        'assets/images/hazards/non_aws/otherFire_monitor.png',
      );
      expect(hazard.displayMainCategoryName, 'Transport & Traffic');
    },
  );

  testWidgets('vehicle fire fallback keeps explicit admin artwork selection', (
    tester,
  ) async {
    EventIconAssets.overrides['vehicleFire'] = 'crash';
    await expectAsset(
      tester,
      const Hazard(
        categoryId: 'vehicleFire',
        severityBand: HazardSeverityBand.monitor,
      ),
      'assets/images/hazards/non_aws/crash_monitor.png',
    );
  });

  testWidgets(
    'GDACS artwork uses published type and native level without guessing from places',
    (tester) async {
      await expectAsset(
        tester,
        const Hazard(
          title: 'Earthquake near Hurricane, Utah',
          categoryId: 'earthquake',
          source: HazardSource(id: 'gdacsGlobal'),
          nativeWarningLevel: 'Red',
        ),
        'assets/images/hazards/gdacs/earthquake_red.png',
      );
    },
  );

  testWidgets(
    'official bushfire card uses fire artwork instead of parent weather',
    (tester) async {
      await expectAsset(
        tester,
        const Hazard(
          categoryId: 'bushfire',
          category: bushfire,
          severityBand: HazardSeverityBand.action,
        ),
        'assets/images/hazards/non_aws/bushfire_action.png',
      );
    },
  );

  testWidgets('AWS Info artwork uses the same Advice triangle as its marker', (
    tester,
  ) async {
    await expectAsset(
      tester,
      const Hazard(
        categoryId: 'bushfire',
        category: bushfire,
        isAwsCompliant: true,
        severityBand: HazardSeverityBand.info,
      ),
      'assets/images/hazards/aws/bushfire_monitor.png',
    );
  });

  testWidgets(
    'published icon selection wins over the incident category on cards',
    (tester) async {
      await expectAsset(
        tester,
        const Hazard(
          categoryId: 'bushfire',
          category: bushfire,
          contentDetails: {
            'presentation': {'iconCategoryId': 'smoke'},
          },
          severityBand: HazardSeverityBand.monitor,
        ),
        'assets/images/hazards/non_aws/smoke_monitor.png',
      );
    },
  );

  testWidgets('admin icon selection is shared by cards and markers', (
    tester,
  ) async {
    EventIconAssets.overrides['bushfire'] = 'smoke';
    await expectAsset(
      tester,
      const Hazard(
        categoryId: 'bushfire',
        category: bushfire,
        severityBand: HazardSeverityBand.monitor,
      ),
      'assets/images/hazards/non_aws/smoke_monitor.png',
    );
  });

  test('ALRT assessment marker keeps its shield even with hazard artwork', () {
    const hazard = Hazard(
      categoryId: 'bushfire',
      category: bushfire,
      source: HazardSource(id: 'intel', shape: HazardSourceShape.shield),
      severityBand: HazardSeverityBand.action,
    );
    final shield = BitmapDescriptor.defaultMarkerWithHue(10);
    final fire = BitmapDescriptor.defaultMarkerWithHue(20);
    expect(
      hazard.getMarkerBitmapDescriptor({
        'shape_shield_action': shield,
        'event_non_aws_bushfire_action': fire,
      }),
      same(shield),
    );
  });

  testWidgets('ALRT assessment card keeps its shield', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: HazardArtwork(
          hazard: Hazard(
            categoryId: 'bushfire',
            category: bushfire,
            source: HazardSource(id: 'intel', shape: HazardSourceShape.shield),
            severityBand: HazardSeverityBand.action,
          ),
        ),
      ),
    );
    expect(find.byType(Image), findsNothing);
    expect(
      tester
          .widget<SourceShapeGlyph>(find.byType(SourceShapeGlyph))
          .isAlrtIntel,
      isTrue,
    );
  });
}
