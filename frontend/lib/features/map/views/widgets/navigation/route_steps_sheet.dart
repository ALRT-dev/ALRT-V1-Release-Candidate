import 'dart:math' as math;

import 'package:flutter/material.dart' hide Route;
import 'package:flutter_polyline_points/flutter_polyline_points.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:hazard_app/features/map/models/route_step_model.dart';
import 'package:hazard_app/features/map/utils/transit_icons.dart';
import 'package:hazard_app/others/app_colors.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Full list of directions for a route, in a tall sheet that scrolls, so
/// every step can be read (owner, 9 Dec 2026: "the steps should be able to
/// be viewed"). Used from Check a route (Steps) and while travelling (tap
/// the next-turn card). When [currentIndex] is given, steps already done
/// are greyed and the step in progress is marked "Now".
Future<void> showRouteStepsSheet(
  final BuildContext context, {
  required final List<RouteStep> steps,
  final String? summary,
  final int? currentIndex,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22.spMin)),
    ),
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, controller) => _RouteStepsSheet(
        steps: steps,
        summary: summary,
        currentIndex: currentIndex,
        controller: controller,
      ),
    ),
  );
}

class _RouteStepsSheet extends StatelessWidget {
  const _RouteStepsSheet({
    required this.steps,
    required this.summary,
    required this.currentIndex,
    required this.controller,
  });

  final List<RouteStep> steps;
  final String? summary;
  final int? currentIndex;
  final ScrollController controller;

  static const _ink = Color(0xFF1C1C1E);
  static const _muted = Color(0xFF5C5C66);
  static const _orange = Color(0xFFE8622A);

  @override
  Widget build(final BuildContext context) {
    return Column(
      children: [
        Container(
          width: 40.spMin,
          height: 4.spMin,
          margin: EdgeInsets.only(top: 8.spMin, bottom: 4.spMin),
          decoration: BoxDecoration(
            color: const Color(0xFFD9D9DE),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(20.spMin, 4.spMin, 8.spMin, 8.spMin),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Steps',
                      style: TextStyle(
                        fontSize: 20.spMin,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                    if (summary != null && summary!.isNotEmpty)
                      Text(
                        summary!,
                        style: TextStyle(fontSize: 13.spMin, color: _muted),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(LucideIcons.x, size: 22.spMin, color: _ink),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: Color(0xFFEDEDF0)),
        Expanded(
          child: ListView.separated(
            controller: controller,
            padding: EdgeInsets.fromLTRB(16.spMin, 8.spMin, 16.spMin, 24.spMin),
            itemCount: steps.length,
            separatorBuilder: (_, _) =>
                const Divider(height: 1, color: Color(0xFFF1F1F4)),
            itemBuilder: (context, i) => _row(i, steps[i]),
          ),
        ),
      ],
    );
  }

  Widget _row(final int i, final RouteStep step) {
    final current = currentIndex;
    final isNow = current != null && i == current;
    final isDone = current != null && i < current;
    final colour = isDone ? _muted.withValues(alpha: 0.6) : _ink;
    return Container(
      color: isNow ? const Color(0xFFFDEEE6) : null,
      padding: EdgeInsets.symmetric(vertical: 12.spMin, horizontal: 4.spMin),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 32.spMin,
            child: Icon(
              routeStepIcon(step),
              size: 20.spMin,
              color: isNow ? _orange : colour,
            ),
          ),
          SizedBox(width: 8.spMin),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  routeStepTitle(step),
                  style: TextStyle(
                    fontSize: 15.spMin,
                    height: 1.35,
                    fontWeight: isNow ? FontWeight.w700 : FontWeight.w500,
                    color: colour,
                  ),
                ),
                SizedBox(height: 2.spMin),
                Text(
                  routeStepMeta(step),
                  style: TextStyle(fontSize: 12.spMin, color: _muted),
                ),
              ],
            ),
          ),
          if (isNow)
            Padding(
              padding: EdgeInsets.only(left: 8.spMin),
              child: Text(
                'Now',
                style: TextStyle(
                  fontSize: 12.spMin,
                  fontWeight: FontWeight.w700,
                  color: _orange,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// What to do on this step. Public transport legs name the line, direction
/// and stops.
String routeStepTitle(final RouteStep step) {
  final t = step.transitDetails;
  if (step.travelMode == TravelMode.transit && t != null) {
    final line = t.line?.displayLabel;
    final from = t.departureStop?.name;
    final to = t.arrivalStop?.name;
    return [
      if (line != null) 'Take $line',
      if (t.headsign != null) 'towards ${t.headsign}',
      if (from != null) 'from $from',
      if (to != null) 'to $to',
    ].join(' ');
  }
  return step.instruction.isEmpty
      ? 'Continue'
      : step.instruction.replaceAll('\n', ' ');
}

/// How far and how long; stop count for public transport.
String routeStepMeta(final RouteStep step) {
  final m = step.distanceMeters;
  final distance = m < 1000
      ? '${(m / 10).round() * 10} m'
      : '${(m / 1000).toStringAsFixed(1)} km';
  final minutes = math.max(1, (step.durationSeconds / 60).round());
  final stops = step.transitDetails?.stopCount;
  return [
    if (stops != null) '$stops ${stops == 1 ? 'stop' : 'stops'}',
    distance,
    '$minutes min',
  ].join(' · ');
}

IconData routeStepIcon(final RouteStep step) {
  if (step.travelMode == TravelMode.transit) {
    return iconForTransitVehicleType(step.transitDetails?.line?.vehicle.type);
  }
  return switch (step.maneuver) {
    ManeuverType.turnLeft ||
    ManeuverType.turnSlightLeft ||
    ManeuverType.turnSharpLeft ||
    ManeuverType.keepLeft ||
    ManeuverType.forkLeft => LucideIcons.cornerUpLeft,
    ManeuverType.turnRight ||
    ManeuverType.turnSlightRight ||
    ManeuverType.turnSharpRight ||
    ManeuverType.keepRight ||
    ManeuverType.forkRight => LucideIcons.cornerUpRight,
    ManeuverType.uTurnLeft || ManeuverType.uTurnRight => LucideIcons.undo2,
    ManeuverType.roundaboutLeft ||
    ManeuverType.roundaboutRight => LucideIcons.rotateCw,
    ManeuverType.merge => LucideIcons.merge,
    ManeuverType.ferry || ManeuverType.ferryTrain => LucideIcons.ship,
    ManeuverType.depart => LucideIcons.navigation,
    ManeuverType.arrive => LucideIcons.mapPin,
    _ => LucideIcons.arrowUp,
  };
}
