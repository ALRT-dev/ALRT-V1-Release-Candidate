// Real detail-screen composition. Coordinates are deliberately omitted here:
// native Google Maps rendering still requires the TEST phone build.
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hazard_app/features/family/models/family_models.dart';
import 'package:hazard_app/features/family/providers/family_provider.dart';
import 'package:hazard_app/features/family/providers/states/family_provider_state.dart';
import 'package:hazard_app/features/learn/providers/guide_for_category_provider.dart';
import 'package:hazard_app/features/shared/models/app_user_model.dart';
import 'package:hazard_app/features/shared/models/hazard_model.dart';
import 'package:hazard_app/features/shared/models/hazard_category_model.dart';
import 'package:hazard_app/features/shared/models/hazard_source_model.dart';
import 'package:hazard_app/features/shared/enums/hazard_severity_band_types.dart';
import 'package:hazard_app/features/shared/providers/logged_in_user_provider.dart';
import 'package:hazard_app/features/shared/providers/followed_alerts_provider.dart';
import 'package:hazard_app/features/subscription/providers/alrt_plus_provider.dart';
import 'package:hazard_app/features/shared/providers/view_hazard_provider.dart';
import 'package:hazard_app/features/shared/providers/states/view_hazard_provider_state.dart';
import 'package:hazard_app/features/shared/views/screens/view_hazard_screen.dart';
import 'package:hazard_app/others/app_theme.dart';
import 'screenshot_fonts.dart';

final enabled = Platform.environment['ALRT_SCREENSHOTS'] == '1';

class FixtureFollowState extends FollowedAlertsNotifier {
  @override
  Set<String> build() => const {};
}

class FixtureAlertProvider extends ViewHazardProvider {
  FixtureAlertProvider(Ref ref, Hazard hazard)
    : super(
        ref: ref,
        hazardId: hazard.id!,
        state: ViewHazardProviderState(hazard: hazard),
      );
  @override
  Future<void> viewHazard() async {}
}

void main() {
  setUpAll(() async {
    if (!enabled) return;
    SharedPreferences.setMockInitialValues({
      'safety_profile_cohorts': ['older', 'kids', 'mobility'],
    });
    await loadScreenshotFonts();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (call) async => call.method == 'getVoices' ? [] : 1,
        );
  });
  for (final kind in [
    'bushfire',
    'fire',
    'smoke',
    'legacy',
    'no-group',
    'smoke-report',
    'crash',
    'usgs-green',
  ]) {
    final generic = kind == 'fire';
    final smoke = kind == 'smoke';
    final legacy = kind == 'legacy';
    final noGroup = kind == 'no-group';
    final sparse = kind == 'smoke-report' || kind == 'crash';
    testWidgets('real alert detail $kind', (
      tester,
    ) async {
      await tester.runAsync(loadScreenshotFonts);
      final fixtures =
          jsonDecode(
                File('test/fixtures/sparse_incidents.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
      final sparseContent = sparse
          ? fixtures[kind] as Map<String, dynamic>
          : null;
      final category = kind == 'usgs-green'
          ? 'earthquake'
          : kind == 'smoke-report'
          ? 'smoke'
          : kind == 'crash'
          ? 'crash'
          : smoke
          ? 'airQualityAlert'
          : generic
          ? 'otherFire'
          : 'bushfire';
      final place = kind == 'smoke-report'
          ? 'Innaloo'
          : kind == 'crash'
          ? 'Woodlands'
          : smoke
          ? 'Karragullen and Roleystone'
          : generic
          ? 'Bassendean'
          : 'Scarborough';
      var hazard = Hazard(
        id: 'fixture-$category',
        title: sparse
            ? (sparseContent!['title'] as String)
            : smoke
            ? 'Smoke Alert FOR KARRAGULLEN, ROLEYSTONE AND SURROUNDING AREAS IN THE CITY OF ARMADALE'
            : '${generic ? 'Other Fire' : 'Bushfire'} - ${place.toUpperCase()}',
        categoryId: category,
        category: HazardCategory(
          id: category,
          parentId: kind == 'crash'
              ? 'trafficAndTransport'
              : smoke || kind == 'smoke-report'
              ? 'healthAndAir'
              : 'weatherAndEnvironment',
          name: kind == 'smoke-report'
              ? 'Smoke'
              : kind == 'crash'
              ? 'Road Crash'
              : smoke
              ? 'Air Quality Alert'
              : generic
              ? 'Other Fire'
              : 'Bushfire',
        ),
        source: const HazardSource(
          id: 'waDfes',
          name: 'Department of Fire and Emergency Services WA',
        ),
        locationName: place,
        createdAt: DateTime(2026, 11, 7, 8),
        callsToAction: legacy
            ? [
                'DFES advises: Keep Example Road clear.',
                'Consider checking local updates.',
              ]
            : null,
        contentDetails: sparse
            ? Map<String, dynamic>.from(sparseContent!['contentDetails'] as Map)
            : legacy
            ? null
            : {
                'schemaVersion': 1,
                'extractionMethod': smoke
                    ? 'dfes-smoke-bulletin'
                    : 'dfes-incident-fields',
                if (smoke) 'issuingAgency': 'Parks and Wildlife Service (DBCA)',
                if (smoke) 'sourceIncidentType': 'Smoke alert',
                'facts': [
                  if (smoke) ...[
                    'A Smoke Alert has been issued for people in Karragullen, Roleystone and surrounding areas in the City of Armadale.',
                    'The smoke is the result of prescribed burning being carried out in the area.',
                    'Smoke may affect roads in the area and settle in low lying areas overnight before clearing Monday morning.',
                  ] else ...[
                    'A ${generic ? 'fire' : 'bushfire'} was reported in $place.',
                    'Reported on 7 November at 8:00 am AWST.',
                  ],
                ],
                'officialActions': smoke
                    ? [
                        'Shut doors and windows and turn off air-conditioners.',
                        'If driving through the area, turn on headlights and drive slowly. If you cannot see clearly, pull over to the left, keep your headlights and hazard lights on, and wait until the smoke clears.',
                        'People with asthma and pre-existing respiratory or cardiovascular illnesses should follow their pre-prepared treatment plan.',
                        'Watch for emergency services personnel and follow their directions.',
                        'Motorists are asked to avoid the area, reduce speed and drive carefully.',
                      ]
                    : [],
                'alrtSuggestions': smoke
                    ? []
                    : [
                        'Consider checking Emergency WA for official incident updates.',
                        'Consider reviewing your ${generic ? 'emergency' : 'bushfire emergency'} plan.',
                      ],
                'profileGuidance': [],
                if (!generic) 'profileGuidancePolicy': 'bundledFallback',
                if (!smoke)
                  'sourceUpdate': {
                    'summary':
                        'Location details changed from the broader region to $place.',
                    'detectedAt': '2026-11-07T00:05:00Z',
                  },
                'originalSourceText':
                    'Incident Type: ${generic ? 'Fire' : 'Bushfire'}\nLocation: $place',
              },
      );
      if (kind == 'usgs-green') {
        hazard = hazard.copyWith(
          title: 'Earthquake display test',
          locationName: 'Example region',
          category: const HazardCategory(
            id: 'earthquake',
            name: 'Earthquake',
            parentId: 'weatherAndEnvironment',
          ),
          source: const HazardSource(
            id: 'earthquakeUsgs',
            name: 'USGS Earthquake Hazards Program',
          ),
          nativeWarningLevel: 'green',
          severityBand: HazardSeverityBand.monitor,
          isAwsCompliant: false,
          contentDetails: {
            'schemaVersion': 1,
            'nativeLevel': 'green',
            'facts': ['Example earthquake data for interface testing.'],
            'officialActions': <String>[],
            'alrtSuggestions': <String>[],
            'profileGuidance': <Object>[],
            'profileGuidancePolicy': 'publishedSourcePlanning',
            'originalSourceText':
                'Display fixture only. Not a live earthquake report.',
          },
        );
      }
      await tester.binding.setSurfaceSize(const Size(390, 2400));
      tester.view.physicalSize = const Size(780, 4800);
      tester.view.devicePixelRatio = 2;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            providerOfFollowedAlerts.overrideWith(FixtureFollowState.new),
            providerOfAlrtPlus.overrideWith((ref) async => false),
            providerOfLoggedInUser.overrideWith(
              (ref) => const AppUser(id: 'viewer'),
            ),
            providerOfViewHazard(
              hazard.id!,
            ).overrideWith((ref) => FixtureAlertProvider(ref, hazard)),
            providerOfGuideForCategory(
              guideForCategoryKey(category, hazard.displayWarningLevel),
            ).overrideWith((ref) async => null),
            providerOfFamily.overrideWith(
              (ref) => FamilyProvider(
                ref: ref,
                bootstrap: false,
                state: FamilyProviderState(
                  circles: noGroup
                      ? const []
                      : const [
                          FamilyCircleSummary(
                            circleId: 'family',
                            name: 'Bella',
                            myMemberId: 'me',
                          ),
                        ],
                ),
              ),
            ),
          ],
          child: ScreenUtilInit(
            designSize: const Size(375, 812),
            builder: (_, __) => MaterialApp(
              theme: AppTheme.lightPalette,
              home: ViewHazardScreen(
                args: ViewHazardScreenArgs(hazard: hazard),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('WHAT TO DO'), findsOneWidget);
      // Tell your people (owner review, 17 November 2026): one card, the
      // group row first, then Send link and Invite. No "I'm safe".
      final groupRow = noGroup
          ? find.text('Send to your group')
          : find.textContaining('Send to ');
      expect(groupRow, findsWidgets);
      expect(find.text('Send link'), findsOneWidget);
      expect(find.text('Invite'), findsOneWidget);
      expect(find.text("I'm safe"), findsNothing);
      expect(find.text('Send alert & check in'), findsNothing);
      if (!legacy) {
        expect(
          tester.getTopLeft(find.text('Original source details')).dy,
          greaterThan(
            tester
                .getTopLeft(
                  find.text('Send link'),
                )
                .dy,
          ),
        );
      }
      // Updates show only once the alert is followed (owner review, 17
      // November 2026); these alerts are not followed.
      expect(find.text('Change detected'), findsNothing);
      if (legacy) {
        expect(find.textContaining('Keep Example Road clear.'), findsOneWidget);
        expect(find.text('Consider checking local updates.'), findsNothing);
        expect(find.textContaining('word for word'), findsNothing);
      }
      if (smoke) {
        expect(find.text('Health & Air'), findsOneWidget);
        expect(find.text('FOR YOU'), findsOneWidget);
        expect(
          find.text('Smoke alert in Karragullen, Roleystone'),
          findsOneWidget,
        );
        expect(find.text('More agency instructions (1)'), findsOneWidget);
      }
      expect(find.text('Get them on ALRT'), findsNothing);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/alert-$kind-detail.png',
        ),
      );
      await tester.binding.setSurfaceSize(const Size(390, 844));
      tester.view.physicalSize = const Size(780, 1688);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/alert-$kind-phone-top.png'),
      );
      await tester.ensureVisible(find.text('Send link'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/alert-$kind-phone-share.png'),
      );
    }, skip: !enabled);
  }
}
