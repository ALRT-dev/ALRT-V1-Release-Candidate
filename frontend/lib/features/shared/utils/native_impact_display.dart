import 'dart:ui';

/// One GDACS level for colour, label and artwork. A legacy issued heading
/// is a fallback only when no native level was supplied; an unrecognised
/// nonempty native value must not silently turn into a green alert.
String? resolveGdacsNativeLevel(String? nativeLevel, {String? issuedTitle}) {
  final explicit = nativeLevel?.trim() ?? '';
  if (explicit.isNotEmpty) {
    return RegExp(
      r'^(?:gdacs\s*:?\s*)?(green|orange|red)(?:\s+alert)?$',
      caseSensitive: false,
    ).firstMatch(explicit)?.group(1)?.toLowerCase();
  }
  return RegExp(
    r'^(green|orange|red)\s+.+?\s+alert\b',
    caseSensitive: false,
  ).firstMatch(issuedTitle?.trim() ?? '')?.group(1)?.toLowerCase();
}

/// A source's published impact scale, independent of ALRT's severity bands.
/// The colours match the existing official-diamond artwork, reused without
/// changing the issuing source or describing USGS PAGER as GDACS.
class NativeImpactDisplay {
  const NativeImpactDisplay({
    required this.label,
    required this.color,
    this.artName,
  });

  final String label;
  final Color color;
  final String? artName;

  static NativeImpactDisplay? resolve(
    String? sourceId,
    String? nativeLevel, {
    String? issuedTitle,
  }) {
    if (sourceId != 'earthquakeUsgs' && sourceId != 'gdacsGlobal') return null;
    final level = sourceId == 'gdacsGlobal'
        ? resolveGdacsNativeLevel(nativeLevel, issuedTitle: issuedTitle)
        : RegExp(
            r'^(?:usgs\s+pager\s*:\s*)?(green|yellow|orange|red)$',
            caseSensitive: false,
          ).firstMatch(nativeLevel?.trim() ?? '')?.group(1)?.toLowerCase();
    if (level == null) {
      return null;
    }
    final color = switch (level) {
      'green' => const Color(0xFF00B383),
      'yellow' => const Color(0xFFFBE032),
      'orange' => const Color(0xFFFF6B01),
      _ => const Color(0xFFFF2020),
    };
    if (sourceId == 'earthquakeUsgs') {
      return NativeImpactDisplay(
        label: 'USGS PAGER: ${level[0].toUpperCase()}${level.substring(1)}',
        color: color,
        artName: level == 'yellow'
            ? 'non_aws/earthquake_monitor'
            : 'gdacs/earthquake_$level',
      );
    }
    return NativeImpactDisplay(
      label:
          'GDACS: ${switch (level) {
            'green' => 'Low',
            'orange' => 'Medium',
            _ => 'High',
          }} impact',
      color: color,
    );
  }
}
