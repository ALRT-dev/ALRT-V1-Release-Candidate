import 'dart:math' as math;

import 'package:flutter/material.dart' hide Route;
import 'package:flutter_polyline_points/flutter_polyline_points.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hazard_app/features/family/views/screens/family_journey_screen.dart';
import 'package:hazard_app/features/home/enums/home_tab_types.dart';
import 'package:hazard_app/features/home/providers/home_tab_provider.dart';
import 'package:hazard_app/features/map/models/alrt_location_model.dart';
import 'package:hazard_app/features/map/models/route_plan_model.dart';
import 'package:hazard_app/features/map/models/route_step_model.dart';
import 'package:hazard_app/features/map/providers/location_provider.dart';
import 'package:hazard_app/features/map/providers/map_provider.dart';
import 'package:hazard_app/features/map/providers/states/map_provider_state.dart';
import 'package:hazard_app/features/map/utils/directions_helper.dart';
import 'package:hazard_app/features/map/utils/transit_icons.dart';
import 'package:hazard_app/features/map/views/screens/select_location_screen.dart';
import 'package:hazard_app/features/map/views/widgets/navigation/route_hazard_shape.dart';
import 'package:hazard_app/features/map/views/widgets/navigation/route_option_format.dart';
import 'package:hazard_app/features/shared/models/hazard_model.dart';
import 'package:hazard_app/others/app_colors.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class CheckRouteScreenArgs {
  const CheckRouteScreenArgs({this.destination, this.checkOnOpen = false});

  /// Where the person is going, when already known (a place picked on the
  /// map, or "take me to" said to ALRT).
  final AlrtLocation? destination;

  /// Ask for the routes as soon as the screen opens.
  final bool checkOnOpen;
}

/// Check a route (prototype boards "Route", "RouteOptions", "RouteChosen";
/// rules.json route: "show hazards on each route option and let the person
/// choose, like Google Maps").
///
/// Pick From and To, a mode, then Check the route. The options come from
/// the Routes API through map_repository.getRoute (map_provider.getRoutePlan),
/// each with the alerts that touch it. Go this way starts navigation on the
/// map (Travelling).
class CheckRouteScreen extends ConsumerStatefulWidget {
  const CheckRouteScreen({super.key, this.args});

  final CheckRouteScreenArgs? args;

  static const String route = '/check-route';

  /// Opens Check a route, optionally for [destination].
  static Future<void> open(
    final BuildContext context, {
    final AlrtLocation? destination,
    final bool checkOnOpen = false,
  }) {
    return context.push<void>(
      route,
      extra: CheckRouteScreenArgs(
        destination: destination,
        checkOnOpen: checkOnOpen,
      ),
    );
  }

  @override
  ConsumerState<CheckRouteScreen> createState() => _CheckRouteScreenState();
}

class _CheckRouteScreenState extends ConsumerState<CheckRouteScreen> {
  static const _ink = Color(0xFF1C1C1E);
  static const _muted = Color(0xFF5C5C66);
  static const _page = Color(0xFFF5F5F7);
  static const _field = Color(0xFFE3E6EA);
  static const _orange = Color(0xFFE8622A);
  // Owner, 7 Dec 2026: route controls use the ALRT palette, never blue.
  static const _selectedTint = Color(0xFFFDEEE6);
  static const _noteTint = Color(0xFFF0EEEA);

  /// Null means "Your location", read fresh when the route is checked.
  AlrtLocation? _origin;
  AlrtLocation? _destination;
  TravelMode _mode = TravelMode.driving;
  bool _checking = false;
  String? _failure;

  /// Set by Go this way, so leaving the screen keeps the chosen route while
  /// navigation is starting.
  bool _started = false;

  @override
  void initState() {
    super.initState();
    final plan = ref.read(providerOfMap).currentRoutePlan;
    final argDestination = widget.args?.destination;
    if (argDestination != null) {
      _destination = argDestination;
    } else if (plan != null) {
      // Opened again from Travelling: show the trip being travelled.
      _destination = plan.destination;
      _mode = plan.selectedTravelMode;
      final here = ref.read(providerOfLocation).location;
      if (plan.origin != here) _origin = plan.origin;
    }
    // Owner, 6 Dec 2026: the search keyboard must not follow you here.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FocusManager.instance.primaryFocus?.unfocus();
    });
    if ((widget.args?.checkOnOpen ?? false) && _destination != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkRoute();
      });
    }
  }

  bool get _isNavigating =>
      ref.read(providerOfMap).currentRoutePlan?.isNavigating ?? false;

  /// Leaving without starting drops the planned routes from the map.
  void _clearPlanIfIdle() {
    if (_started || _isNavigating) return;
    if (ref.read(providerOfMap).currentRoutePlan == null) return;
    ref.read(providerOfMap.notifier).updateCurrentRoutePlan(null);
  }

  @override
  Widget build(BuildContext context) {
    final plan = ref.watch(providerOfMap.select((s) => s.currentRoutePlan));
    final loading =
        _checking ||
        ref.watch(
          providerOfMap.select(
            (s) => s.getRouteState.maybeWhen(
              loading: () => true,
              orElse: () => false,
            ),
          ),
        );
    final showResults =
        plan != null &&
        _destination != null &&
        plan.destination == _destination;

    return PopScope<Object?>(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) _clearPlanIfIdle();
      },
      child: Scaffold(
        backgroundColor: _page,
        body: Column(
          children: [
            _header(context),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16.spMin,
                  14.spMin,
                  16.spMin,
                  24.spMin + MediaQuery.paddingOf(context).bottom,
                ),
                children: [
                  _fieldBox(
                    text: _origin?.displayName ?? 'Your location',
                    isPlaceholder: false,
                    onTap: _pickOrigin,
                  ),
                  SizedBox(height: 14.spMin),
                  _fieldBox(
                    text: _destination?.displayName ?? 'To',
                    isPlaceholder: _destination == null,
                    onTap: _pickDestination,
                  ),
                  SizedBox(height: 14.spMin),
                  _modeChips(plan),
                  SizedBox(height: 14.spMin),
                  _primaryButton(
                    label: 'Check the route',
                    color: _orange,
                    loading: loading,
                    onPressed: loading ? null : _checkRoute,
                  ),
                  if (_failure != null) ...[
                    SizedBox(height: 14.spMin),
                    _note(_failure!, background: const Color(0xFFFDE8EA)),
                  ],
                  if (showResults) ..._results(plan),
                  SizedBox(height: 14.spMin),
                  _note(
                    'ALRT adds the alerts that touch each route and never '
                    'stores where you are going.',
                  ),
                ],
              ),
            ),
            // Owner, 7 Dec 2026: once there is a route to pick, Start and
            // Share come up and stay in view.
            if (showResults && plan.travelModeRoutes[_mode] != null)
              _actionBar(plan),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ parts

  Widget _header(final BuildContext context) {
    return Container(
      color: AppColors.white,
      padding: EdgeInsets.fromLTRB(
        8.spMin,
        MediaQuery.paddingOf(context).top + 8.spMin,
        16.spMin,
        12.spMin,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                tooltip: 'Back',
                icon: Icon(
                  LucideIcons.chevronLeft,
                  size: 26.spMin,
                  color: _ink,
                ),
              ),
              Expanded(
                child: Text(
                  'Route',
                  style: TextStyle(
                    fontSize: 24.spMin,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: _ink,
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.only(left: 8.spMin),
            child: Text(
              'Alerts on the way, before you leave',
              style: TextStyle(fontSize: 14.spMin, color: _muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fieldBox({
    required final String text,
    required final bool isPlaceholder,
    required final VoidCallback onTap,
  }) {
    return Material(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(14.spMin),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14.spMin),
        child: Container(
          height: 48.spMin,
          padding: EdgeInsets.symmetric(horizontal: 14.spMin),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14.spMin),
            border: Border.all(color: _field, width: 1.5),
          ),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15.spMin,
              fontWeight: FontWeight.w500,
              color: isPlaceholder ? _muted.withValues(alpha: 0.7) : _ink,
            ),
          ),
        ),
      ),
    );
  }

  /// One compact row of four, so the route itself stays in view
  /// (owner, 6 Dec 2026: was four full-width buttons).
  Widget _modeChips(final RoutePlan? plan) {
    return Container(
      height: 44.spMin,
      padding: EdgeInsets.all(3.spMin),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F0EE),
        borderRadius: BorderRadius.circular(22.spMin),
      ),
      child: Row(
        children: [
          for (final (mode, label) in RouteOptionFormat.modes)
            Expanded(
              child: _chip(
                label: mode == TravelMode.transit ? 'Transit' : label,
                selected: _mode == mode,
                onTap: () => _handleModeTap(mode, plan),
              ),
            ),
        ],
      ),
    );
  }

  Widget _chip({
    required final String label,
    required final bool selected,
    required final VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(19.spMin),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? AppColors.white : AppColors.transparent,
            borderRadius: BorderRadius.circular(19.spMin),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: AppColors.black.withValues(alpha: 0.08),
                      blurRadius: 6,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 13.spMin,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: _ink,
            ),
          ),
        ),
      ),
    );
  }

  Widget _primaryButton({
    required final String label,
    required final Color color,
    required final VoidCallback? onPressed,
    final bool loading = false,
  }) {
    return SizedBox(
      height: 54.spMin,
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.28),
              blurRadius: 16.0,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: color,
            disabledBackgroundColor: color.withValues(alpha: 0.6),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          child: loading
              ? SizedBox(
                  width: 22.spMin,
                  height: 22.spMin,
                  child: const CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: Colors.white,
                  ),
                )
              : Text(
                  label,
                  style: TextStyle(
                    fontSize: 16.spMin,
                    fontWeight: FontWeight.w700,
                    color: AppColors.white,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _secondaryButton({
    required final String label,
    required final VoidCallback onPressed,
  }) {
    return SizedBox(
      height: 54.spMin,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: AppColors.white,
          foregroundColor: _ink,
          side: const BorderSide(color: Color(0xFFD9D6D0)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14.spMin, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Widget _note(final String text, {final Color background = _noteTint}) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 14.spMin, vertical: 12.spMin),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14.spMin),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13.spMin,
          height: 1.45,
          color: const Color(0xFF3A3A42),
        ),
      ),
    );
  }

  Widget _sectionLabel(final String text) {
    return Padding(
      padding: EdgeInsets.only(left: 4.spMin),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 12.spMin,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: AppColors.sectionLabel,
        ),
      ),
    );
  }

  /// Pinned under the routes: the chosen route, then Start and Share.
  Widget _actionBar(final RoutePlan plan) {
    final options = plan.travelModeRoutes[_mode]!;
    final route = options.currentRoute;
    final steps = options.stepsForRoute(route);
    final hazards = RouteOptionFormat.hazardsOnRoute(
      hazards: plan.hazardsToAvoid,
      route: route,
    );
    final summary = [
      RouteOptionFormat.minutes(route.durationMinutes),
      RouteOptionFormat.distanceAndVia(route, steps),
      if (hazards.isEmpty)
        'no alerts'
      else
        '${hazards.length} ${hazards.length == 1 ? 'alert' : 'alerts'}',
    ].where((part) => part.isNotEmpty).join(' · ');
    return Container(
      decoration: BoxDecoration(
        color: AppColors.white,
        boxShadow: [
          BoxShadow(
            color: AppColors.black.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      padding: EdgeInsets.fromLTRB(
        16.spMin,
        12.spMin,
        16.spMin,
        12.spMin + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            summary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.spMin,
              fontWeight: FontWeight.w700,
              color: _ink,
            ),
          ),
          SizedBox(height: 10.spMin),
          Row(
            children: [
              Expanded(
                child: _primaryButton(
                  label: plan.isNavigating
                      ? 'Back to navigation'
                      : 'Start navigation',
                  color: _orange,
                  onPressed: _goThisWay,
                ),
              ),
              SizedBox(width: 10.spMin),
              Expanded(
                child: _secondaryButton(
                  label: 'Share with family',
                  onPressed: () => context.push(FamilyJourneyScreen.route),
                ),
              ),
            ],
          ),
          SizedBox(height: 8.spMin),
          Text(
            'Navigation is free. Sharing a journey is part of ALRT +.',
            style: TextStyle(fontSize: 12.spMin, color: _muted, height: 1.4),
          ),
        ],
      ),
    );
  }

  List<Widget> _results(final RoutePlan plan) {
    final options = plan.travelModeRoutes[_mode];
    if (options == null) {
      final reason = plan.unavailableModes[_mode];
      return [
        SizedBox(height: 14.spMin),
        _note(
          '${RouteOptionFormat.modeLabel(_mode)} is not available for this '
          'trip.${reason == null ? '' : ' $reason'}',
        ),
      ];
    }

    final routes = options.allRoutes;
    final selected = options.currentRoute;
    final selectedIndex = math.max(0, routes.indexOf(selected));
    final modeLabel = RouteOptionFormat.modeLabel(_mode);
    final routeSteps = {
      for (final route in routes) route: options.stepsForRoute(route),
    };
    final hazardsByRoute = [
      for (final r in routes)
        RouteOptionFormat.hazardsOnRoute(
          hazards: plan.hazardsToAvoid,
          route: r,
        ),
    ];

    return [
      SizedBox(height: 14.spMin),
      _RoutePreview(
        routes: [
          for (final r in routes)
            r.polylinePoints
                    ?.map((p) => LatLng(p.latitude, p.longitude))
                    .toList() ??
                const <LatLng>[],
        ],
        selectedIndex: selectedIndex,
        hazards: hazardsByRoute.isEmpty
            ? const <Hazard>[]
            : hazardsByRoute[selectedIndex],
        origin: plan.origin.latLng,
        destination: plan.destination.latLng,
      ),
      SizedBox(height: 14.spMin),
      _sectionLabel('$modeLabel options'),
      if (_mode == TravelMode.transit) ...[
        SizedBox(height: 8.spMin),
        Text(
          'Public transport options show the walking links and each line before you start.',
          style: TextStyle(fontSize: 13.spMin, color: _muted, height: 1.45),
        ),
      ],
      for (var i = 0; i < routes.length; i++) ...[
        SizedBox(height: 10.spMin),
        _routeCard(
          route: routes[i],
          isSelected: i == selectedIndex,
          isFastest: routes[i] == options.fastestRoute,
          hazards: hazardsByRoute[i],
          modeLabel: modeLabel,
          distanceAndVia: RouteOptionFormat.distanceAndVia(
            routes[i],
            routeSteps[routes[i]] ?? const <RouteStep>[],
          ),
          steps: routeSteps[routes[i]] ?? const <RouteStep>[],
        ),
      ],
    ];
  }

  Widget _routeCard({
    required final Route route,
    required final bool isSelected,
    required final bool isFastest,
    required final List<Hazard> hazards,
    required final String modeLabel,
    required final String distanceAndVia,
    required final List<RouteStep> steps,
  }) {
    const maxRows = 4;
    final transitSegments = _collapseTransitSegments(steps);
    final showTransitSegments =
        _mode == TravelMode.transit &&
        transitSegments.isNotEmpty &&
        !(transitSegments.length == 1 && transitSegments.first.line == null);
    return Material(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(18.spMin),
      child: InkWell(
        borderRadius: BorderRadius.circular(18.spMin),
        onTap: () => ref.read(providerOfMap.notifier).handleRouteTap(route),
        child: Container(
          padding: EdgeInsets.all(16.spMin),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18.spMin),
            border: Border.all(
              color: isSelected ? _orange : Colors.transparent,
              width: 2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8.spMin,
                runSpacing: 8.spMin,
                children: [
                  _pill(modeLabel, const Color(0xFFF5F5F7), _ink),
                  if (isSelected)
                    _pill('Selected route', _selectedTint, _orange),
                ],
              ),
              SizedBox(height: 10.spMin),
              Wrap(
                spacing: 8.spMin,
                runSpacing: 4.spMin,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    RouteOptionFormat.minutes(route.durationMinutes),
                    style: TextStyle(
                      fontSize: 18.spMin,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  if (distanceAndVia.isNotEmpty)
                    Text(
                      distanceAndVia,
                      style: TextStyle(fontSize: 13.spMin, color: _muted),
                    ),
                  if (isFastest)
                    _pill('Fastest', _selectedTint, _orange)
                  else if (hazards.isEmpty)
                    _pill(
                      'No alerts',
                      const Color(0xFFE6F6EC),
                      const Color(0xFF15803D),
                    ),
                ],
              ),
              if (showTransitSegments) ...[
                SizedBox(height: 10.spMin),
                _transitSegments(transitSegments),
              ],
              SizedBox(height: 10.spMin),
              if (hazards.isEmpty)
                Text(
                  'No alerts touch this route right now.',
                  style: TextStyle(fontSize: 13.spMin, color: _muted),
                )
              else ...[
                for (final hazard in hazards.take(maxRows))
                  Padding(
                    padding: EdgeInsets.only(bottom: 6.spMin),
                    child: _hazardRow(hazard),
                  ),
                if (hazards.length > maxRows)
                  Text(
                    'and ${hazards.length - maxRows} more',
                    style: TextStyle(fontSize: 13.spMin, color: _muted),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _transitSegments(final List<_TransitRouteSegment> segments) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < segments.length; i++) ...[
            if (i > 0) ...[
              SizedBox(width: 4.spMin),
              Icon(
                Icons.chevron_right_rounded,
                size: 12.spMin,
                color: _muted.withValues(alpha: 0.75),
              ),
              SizedBox(width: 4.spMin),
            ],
            _transitSegmentBadge(segments[i]),
          ],
        ],
      ),
    );
  }

  Widget _transitSegmentBadge(final _TransitRouteSegment segment) {
    final line = segment.line;
    if (line == null) {
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFFF5F5F7),
          borderRadius: BorderRadius.circular(999),
        ),
        padding: EdgeInsets.symmetric(horizontal: 8.spMin, vertical: 4.spMin),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.directions_walk_rounded,
              size: 13.spMin,
              color: _ink,
            ),
            SizedBox(width: 4.spMin),
            Text(
              'Walk',
              style: TextStyle(
                fontSize: 11.spMin,
                fontWeight: FontWeight.w700,
                color: _ink,
              ),
            ),
          ],
        ),
      );
    }

    final background = line.color ?? _selectedTint;
    final foreground = line.textColor ?? _orange;
    return Container(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      padding: EdgeInsets.symmetric(horizontal: 8.spMin, vertical: 4.spMin),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            iconForTransitVehicleType(segment.vehicleType),
            size: 13.spMin,
            color: foreground,
          ),
          SizedBox(width: 4.spMin),
          Text(
            line.displayLabel,
            style: TextStyle(
              fontSize: 11.spMin,
              fontWeight: FontWeight.w700,
              color: foreground,
            ),
          ),
        ],
      ),
    );
  }

  List<_TransitRouteSegment> _collapseTransitSegments(
    final List<RouteStep> steps,
  ) {
    final segments = <_TransitRouteSegment>[];
    for (final step in steps) {
      final isTransit =
          step.travelMode == TravelMode.transit &&
          step.transitDetails?.line != null;
      final line = isTransit ? step.transitDetails!.line : null;
      final vehicleType = isTransit
          ? step.transitDetails!.line!.vehicle.type
          : null;

      final last = segments.lastOrNull;
      final sameAsLast =
          last != null &&
          ((line == null && last.line == null) ||
              (line != null &&
                  last.line != null &&
                  line.displayLabel == last.line!.displayLabel));
      if (sameAsLast) continue;

      segments.add(_TransitRouteSegment(line: line, vehicleType: vehicleType));
    }
    return segments;
  }

  Widget _hazardRow(final Hazard hazard) {
    final meta = routeHazardMetaOf(hazard);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: 1.spMin),
          child: RouteHazardShape(hazard: hazard, size: 16.spMin),
        ),
        SizedBox(width: 8.spMin),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                hazard.title ?? hazard.category?.name ?? 'Alert',
                style: TextStyle(
                  fontSize: 13.spMin,
                  color: _ink,
                  height: 1.35,
                ),
              ),
              if (meta.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(top: 2.spMin),
                  child: Text(
                    meta,
                    style: TextStyle(fontSize: 11.5.spMin, color: _muted),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _pill(final String text, final Color background, final Color ink) {
    return Container(
      height: 26.spMin,
      padding: EdgeInsets.symmetric(horizontal: 10.spMin),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(13.spMin),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.spMin,
          fontWeight: FontWeight.w700,
          color: ink,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- actions

  Future<void> _pickOrigin() async {
    final picked = await context.push<Object?>(
      SelectLocationScreen.route,
      extra: SelectLocationScreenArgs(initialLocation: _origin),
    );
    if (!mounted || picked is! AlrtLocation) return;
    final here = ref.read(providerOfLocation).location;
    final isHere =
        picked.latitude == here.latitude && picked.longitude == here.longitude;
    _clearPlanIfIdle();
    setState(() {
      _origin = isHere ? null : picked;
      _failure = null;
    });
  }

  Future<void> _pickDestination() async {
    final picked = await context.push<Object?>(
      SelectLocationScreen.route,
      extra: SelectLocationScreenArgs(
        initialLocation: _destination,
        showYourLocationOption: false,
      ),
    );
    if (!mounted || picked is! AlrtLocation) return;
    _clearPlanIfIdle();
    setState(() {
      _destination = picked;
      _failure = null;
    });
  }

  void _handleModeTap(final TravelMode mode, final RoutePlan? plan) {
    setState(() => _mode = mode);
    if (plan != null && plan.travelModeRoutes.containsKey(mode)) {
      ref.read(providerOfMap.notifier).updateSelectedTravelMode(mode);
    }
  }

  Future<void> _checkRoute() async {
    final destination = _destination;
    if (destination == null) {
      await _pickDestination();
      if (!mounted || _destination == null) return;
      return _checkRoute();
    }
    if (_isNavigating) {
      setState(() {
        _failure = 'End the trip you are on before checking another route.';
      });
      return;
    }
    setState(() {
      _checking = true;
      _failure = null;
    });
    final origin = _origin ?? ref.read(providerOfLocation).location;
    final failure = await planRouteBetween(
      ref: ref,
      origin: origin,
      destination: destination,
    );
    if (!mounted) return;
    final plan = ref.read(providerOfMap).currentRoutePlan;
    if (failure == null &&
        plan != null &&
        plan.travelModeRoutes.containsKey(_mode) &&
        plan.selectedTravelMode != _mode) {
      ref.read(providerOfMap.notifier).updateSelectedTravelMode(_mode);
    }
    setState(() {
      _checking = false;
      _failure = failure;
    });
  }

  void _goThisWay() {
    final plan = ref.read(providerOfMap).currentRoutePlan;
    if (plan == null) return;
    if (!plan.isNavigating) {
      _started = true;
      ref.read(providerOfMap.notifier).startNavigation();
    }
    ref.read(providerOfHomeTab.notifier).state = HomeTab.map;
    context.pop();
  }
}

/// The routes drawn on a plain grid, as on the boards: the chosen route in
/// blue, the others grey and dashed, start (blue dot), end (black dot) and
/// the alerts on the chosen route. Drawn from the route polylines, so it
/// needs no second map.
class _RoutePreview extends StatelessWidget {
  const _RoutePreview({
    required this.routes,
    required this.selectedIndex,
    required this.hazards,
    required this.origin,
    required this.destination,
  });

  final List<List<LatLng>> routes;
  final int selectedIndex;
  final List<Hazard> hazards;
  final LatLng origin;
  final LatLng destination;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16.spMin),
      child: SizedBox(
        height: 190.spMin,
        width: double.infinity,
        child: CustomPaint(
          painter: _RoutePreviewPainter(
            routes: routes,
            selectedIndex: selectedIndex,
            hazards: hazards,
            origin: origin,
            destination: destination,
          ),
        ),
      ),
    );
  }
}

class _RoutePreviewPainter extends CustomPainter {
  _RoutePreviewPainter({
    required this.routes,
    required this.selectedIndex,
    required this.hazards,
    required this.origin,
    required this.destination,
  });

  final List<List<LatLng>> routes;
  final int selectedIndex;
  final List<Hazard> hazards;
  final LatLng origin;
  final LatLng destination;

  @override
  void paint(final Canvas canvas, final Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFE8EAED),
    );
    final grid = Paint()
      ..color = const Color(0xFFDCDFE3)
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 48) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (double y = 0; y < size.height; y += 48) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final all = <LatLng>[origin, destination, for (final r in routes) ...r];
    var minLat = all.first.latitude, maxLat = all.first.latitude;
    var minLng = all.first.longitude, maxLng = all.first.longitude;
    for (final p in all) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }
    // Longitude degrees shrink with latitude; scale so shapes stay true.
    final lngScale = math.cos((minLat + maxLat) / 2 * math.pi / 180).abs();
    final spanX = math.max((maxLng - minLng) * lngScale, 1e-6);
    final spanY = math.max(maxLat - minLat, 1e-6);
    const pad = 28.0;
    final scale = math.min(
      (size.width - pad * 2) / spanX,
      (size.height - pad * 2) / spanY,
    );
    final offsetX = (size.width - spanX * scale) / 2;
    final offsetY = (size.height - spanY * scale) / 2;
    Offset project(final LatLng p) => Offset(
      offsetX + (p.longitude - minLng) * lngScale * scale,
      offsetY + (maxLat - p.latitude) * scale,
    );

    Path pathOf(final List<LatLng> points) {
      final path = Path();
      for (var i = 0; i < points.length; i++) {
        final o = project(points[i]);
        if (i == 0) {
          path.moveTo(o.dx, o.dy);
        } else {
          path.lineTo(o.dx, o.dy);
        }
      }
      return path;
    }

    final other = Paint()
      ..color = const Color(0xFF9AA3AE)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < routes.length; i++) {
      if (i == selectedIndex || routes[i].length < 2) continue;
      _drawDashed(canvas, pathOf(routes[i]), other);
    }
    if (selectedIndex < routes.length && routes[selectedIndex].length >= 2) {
      canvas.drawPath(
        pathOf(routes[selectedIndex]),
        Paint()
          ..color = const Color(0xFFE8622A)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    for (final hazard in hazards) {
      final lat = hazard.latitude;
      final lng = hazard.longitude;
      if (lat == null || lng == null) continue;
      final o = project(LatLng(lat, lng));
      final clamped = Offset(
        o.dx.clamp(12.0, size.width - 12.0),
        o.dy.clamp(12.0, size.height - 12.0),
      );
      RouteHazardShapePainter.paintShape(
        canvas,
        clamped,
        22,
        routeHazardShapeKindOf(hazard),
        hazard.color == Colors.transparent
            ? const Color(0xFF8A93A0)
            : hazard.color,
      );
    }

    void dot(final Offset at, final Color color) {
      canvas
        ..drawCircle(at, 10, Paint()..color = Colors.white)
        ..drawCircle(at, 7, Paint()..color = color);
    }

    dot(project(origin), const Color(0xFF2563EB));
    dot(project(destination), const Color(0xFF1C1C1E));
  }

  void _drawDashed(final Canvas canvas, final Path path, final Paint paint) {
    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final end = math.min(distance + 6, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += 14;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RoutePreviewPainter oldDelegate) =>
      oldDelegate.routes != routes ||
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.hazards != hazards ||
      oldDelegate.origin != origin ||
      oldDelegate.destination != destination;
}

class _TransitRouteSegment {
  const _TransitRouteSegment({this.line, this.vehicleType});

  final TransitLineInfo? line;
  final TransitVehicleType? vehicleType;
}
