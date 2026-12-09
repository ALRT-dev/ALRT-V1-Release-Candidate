import 'package:flutter/material.dart';
import 'package:flutter_polyline_points/flutter_polyline_points.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// One look per travel mode, on the route map, the mode switch and while
/// travelling (owner, 10 Dec 2026: "different modes change colours like in
/// Google Maps"). No blue: ALRT's own palette (owner, 7 Dec 2026).
///
/// Drive: solid orange. Walk: dark dots. Bike: solid green. Public
/// transport: each leg in its line's own colour (purple when the agency
/// gives none), with the walking legs dotted.
abstract final class RouteModeStyle {
  static const Color drive = Color(0xFFE8622A);
  static const Color walk = Color(0xFF3A3A44);
  static const Color bike = Color(0xFF1E8E3E);
  static const Color transit = Color(0xFF7B4BB7);
  static const Color otherRoute = Color(0xFFA9A9B2);

  static Color colour(final TravelMode? mode) => switch (mode) {
    TravelMode.walking => walk,
    TravelMode.bicycling => bike,
    TravelMode.transit => transit,
    _ => drive,
  };

  static IconData icon(final TravelMode mode) => switch (mode) {
    TravelMode.driving => Icons.directions_car_filled_rounded,
    TravelMode.transit => Icons.directions_bus_filled_rounded,
    TravelMode.walking => Icons.directions_walk_rounded,
    TravelMode.bicycling => Icons.directions_bike_rounded,
    _ => Icons.directions_rounded,
  };

  /// Walking is drawn as dots, everything else as a solid line.
  static List<PatternItem> pattern(final TravelMode? mode) =>
      mode == TravelMode.walking
      ? [PatternItem.dot, PatternItem.gap(8)]
      : const <PatternItem>[];
}

/// Start of a route: a white dot with a dark ring.
class RouteStartPin extends StatelessWidget {
  const RouteStartPin({super.key});

  @override
  Widget build(final BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: RouteModeStyle.walk, width: 5),
        boxShadow: const [
          BoxShadow(color: Color(0x40000000), blurRadius: 4),
        ],
      ),
    );
  }
}

/// A round badge pin: the destination (flag) and alerts on the route.
class RouteBadgePin extends StatelessWidget {
  const RouteBadgePin({super.key, required this.colour, required this.icon});

  const RouteBadgePin.destination({super.key})
    : colour = RouteModeStyle.drive,
      icon = Icons.flag_rounded;

  const RouteBadgePin.alert({super.key})
    : colour = const Color(0xFFC8102E),
      icon = Icons.warning_amber_rounded;

  final Color colour;
  final IconData icon;

  @override
  Widget build(final BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: colour,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 3),
        boxShadow: const [
          BoxShadow(color: Color(0x55000000), blurRadius: 5),
        ],
      ),
      child: Icon(icon, size: 18, color: Colors.white),
    );
  }
}
