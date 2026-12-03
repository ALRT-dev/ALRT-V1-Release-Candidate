import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hazard_app/features/shared/enums/hazard_severity_band_types.dart';
import 'package:hazard_app/features/shared/models/hazard_model.dart';
import 'package:hazard_app/features/shared/models/hazard_source_model.dart';
import 'package:hazard_app/features/shared/utils/template_marker.dart';
import 'package:hazard_app/features/shared/views/widgets/hazard_artwork.dart';
import 'package:hazard_app/features/shared/views/widgets/view_hazard_widgets/source_shape_glyph.dart';

void main() {
  testWidgets(
    'published ALRT shield colour survives a template event icon and matches its card',
    (tester) async {
      const hazard = Hazard(
        categoryId: 'bushfire',
        severityBand: HazardSeverityBand.monitor,
        source: HazardSource(id: 'intel', shape: HazardSourceShape.shield),
        contentDetails: {
          'presentation': {
            'band': 'monitor',
            'bandColor': '#123456',
            'iconCategoryId': 'smoke',
          },
        },
      );
      final descriptor = await tester.runAsync(() => templateMarker(hazard));
      expect(
        descriptor,
        isA<BytesMapBitmap>(),
        reason:
            'ALRT keeps its shield even when the template also chooses an event icon',
      );
      final bitmap = descriptor! as BytesMapBitmap;
      final colour = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(bitmap.byteData);
        final frame = await codec.getNextFrame();
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        final index =
            ((frame.image.height ~/ 3) * frame.image.width +
                frame.image.width ~/ 2) *
            4;
        final pixel = Color.fromARGB(
          data!.getUint8(index + 3),
          data.getUint8(index),
          data.getUint8(index + 1),
          data.getUint8(index + 2),
        );
        frame.image.dispose();
        codec.dispose();
        return pixel;
      });
      expect(colour, const Color(0xFF123456));
      await tester.pumpWidget(
        const MaterialApp(home: HazardArtwork(hazard: hazard)),
      );
      expect(
        tester.widget<SourceShapeGlyph>(find.byType(SourceShapeGlyph)).color,
        const Color(0xFF123456),
      );
    },
  );
}
