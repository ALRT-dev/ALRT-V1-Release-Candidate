import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// TEST accounts still authenticate with the real backend. Debug mode and
/// runtime settings must never expose email authentication in a public build.
bool testEmailAuthEnabledForFlavor(String? flavor) => flavor == 'dev';

final providerOfTestEmailAuthEnabled = Provider<bool>(
  (ref) => testEmailAuthEnabledForFlavor(appFlavor),
);
