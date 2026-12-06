/// Compact alert controls use corners that communicate their purpose.
/// Badges describe data; tags identify profile groups; buttons perform actions.
abstract final class AlertControlStyle {
  static const badgeRadius = 8.0;
  static const profileTagRadius = 6.0;
  static const actionRadius = 10.0;

  /// One type scale for the alert screen (owner, 7 Dec 2026: "the font
  /// needs to be the same size, it's varying"). Body text in every card,
  /// and the smaller line for labels, notes and meta. Always used with
  /// .spMin so every card scales the same way.
  static const bodySize = 14.0;
  static const smallSize = 12.0;
}
