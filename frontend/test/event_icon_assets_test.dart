import 'package:flutter_test/flutter_test.dart';
import 'package:hazard_app/features/shared/utils/event_icon_assets.dart';

void main() {
  test('GDACS artwork uses the incident heading, never words in its place', () {
    expect(
      EventIconAssets.gdacsName('Red earthquake alert in Hurricane, Utah'),
      'gdacs/earthquake_red',
    );
    expect(EventIconAssets.gdacsName('Orange alert in Flood Creek'), isNull);
  });
  test('official fire pins load their own art at every band', () {
    for (final category in ['bushfire', 'fireAlarm']) {
      for (final band in ['info', 'monitor', 'action', 'critical']) {
        expect(EventIconAssets.names, contains('non_aws/${category}_$band'));
      }
    }
  });
  test('lookup keys match the keys the loader writes', () {
    expect(
      EventIconAssets.bitmapKey('aws/bushfire_action'),
      EventIconAssets.lookupKey(
        isAws: true,
        categoryId: 'bushfire',
        bandName: 'action',
      ),
    );
    expect(
      EventIconAssets.bitmapKey('non_aws/crash_critical'),
      EventIconAssets.lookupKey(
        isAws: false,
        categoryId: 'crash',
        bandName: 'critical',
      ),
    );
  });

  test('only artwork in the locked band colours is listed', () {
    expect(EventIconAssets.names.contains('aws/bushfire_info'), isFalse);
    expect(EventIconAssets.names.contains('non_aws/powerOutage_info'), isTrue);
    expect(EventIconAssets.names.contains('non_aws/crash_action'), isTrue);
  });
}
