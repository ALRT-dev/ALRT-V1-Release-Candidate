import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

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
import 'package:hazard_app/features/map/views/widgets/route_label_marker.dart';
import 'package:hazard_app/features/shared/models/hazard_model.dart';
import 'package:hazard_app/others/app_colors.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:widget_to_marker/widget_to_marker.dart';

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

  /// Owner, 7 Dec 2026: step-by-step directions for the chosen route, on
  /// request, like Google Maps.
  bool _showSteps = false;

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

    // Owner, 8 Dec 2026: "make it like Google Maps" (examples: Waze and
    // Apple Maps). The map fills the screen, From/To float on top, the
    // modes (icons), the chosen route and Start sit in a sheet at the bottom.
    return PopScope<Object?>(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) _clearPlanIfIdle();
      },
      child: Scaffold(
        backgroundColor: _page,
        body: showResults
            ? _resultsStack(plan)
            : Column(
                children: [
                  Container(
                    color: AppColors.white,
                    padding: EdgeInsets.fromLTRB(
                      12.spMin,
                      MediaQuery.paddingOf(context).top + 8.spMin,
                      12.spMin,
                      12.spMin,
                    ),
                    child: Column(
                      children: [
                        _fromToCard(elevated: false),
                        SizedBox(height: 12.spMin),
                        _modeIcons(null),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(
                        16.spMin,
                        14.spMin,
                        16.spMin,
                        24.spMin + MediaQuery.paddingOf(context).bottom,
                      ),
                      children: [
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
                        SizedBox(height: 14.spMin),
                        _note(
                          'ALRT adds the alerts that touch each route and never '
                          'stores where you are going.',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  // ------------------------------------------------------------------ parts

  /// Back, From and To in one rounded box, and a swap button.
  Widget _fromToCard({required final bool elevated}) {
    Widget row(IconData icon, Color color, String text, bool placeholder,
            VoidCallback onTap) =>
        InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 44.spMin,
            child: Row(
              children: [
                SizedBox(width: 12.spMin),
                Icon(icon, size: 18.spMin, color: color),
                SizedBox(width: 12.spMin),
                Expanded(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.spMin,
                      fontWeight: FontWeight.w500,
                      color: placeholder ? _muted.withValues(alpha: 0.8) : _ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
    return Container(
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(20.spMin),
        boxShadow: elevated
            ? [
                BoxShadow(
                  color: AppColors.black.withValues(alpha: 0.14),
                  blurRadius: 18,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      padding: EdgeInsets.all(elevated ? 8.spMin : 0),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            tooltip: 'Back',
            icon: Icon(LucideIcons.chevronLeft, size: 26.spMin, color: _ink),
          ),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFF2F2F5),
                borderRadius: BorderRadius.circular(14.spMin),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        row(
                          LucideIcons.circleDot,
                          _ink,
                          _origin?.displayName ?? 'Your location',
                          false,
                          _pickOrigin,
                        ),
                        Padding(
                          padding: EdgeInsets.only(left: 42.spMin),
                          child: const Divider(height: 1, color: Color(0xFFDCDCE1)),
                        ),
                        row(
                          LucideIcons.mapPin,
                          _orange,
                          _destination?.displayName ?? 'Where to?',
                          _destination == null,
                          _pickDestination,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _destination == null ? null : _swap,
                    tooltip: 'Swap start and destination',
                    icon: Icon(
                      LucideIcons.arrowDownUp,
                      size: 20.spMin,
                      color: _ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The ways to travel as icons only (owner, 8 Dec 2026: "maybe icons
  /// would be better"), the chosen one on a white pill.
  Widget _modeIcons(final RoutePlan? plan) {
    return Container(
      height: 48.spMin,
      padding: EdgeInsets.all(4.spMin),
      decoration: BoxDecoration(
        color: const Color(0xFFEFEFF2),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          for (final (mode, label) in RouteOptionFormat.modes)
            Expanded(
              child: Semantics(
                button: true,
                selected: _mode == mode,
                label: mode == TravelMode.transit ? 'Transit' : label,
                child: InkWell(
                  key: ValueKey('route-mode-${mode.name}'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => _handleModeTap(mode, plan),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _mode == mode ? AppColors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: _mode == mode
                          ? [
                              BoxShadow(
                                color: AppColors.black.withValues(alpha: 0.10),
                                blurRadius: 6,
                                offset: const Offset(0, 1),
                              ),
                            ]
                          : null,
                    ),
                    child: Icon(
                      _modeIcon(mode),
                      size: 22.spMin,
                      color: _mode == mode ? _orange : _ink,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static IconData _modeIcon(final TravelMode mode) => switch (mode) {
    TravelMode.driving => LucideIcons.car,
    TravelMode.transit => LucideIcons.busFront,
    TravelMode.walking => LucideIcons.footprints,
    TravelMode.bicycling => LucideIcons.bike,
    _ => LucideIcons.route,
  };

  void _swap() {
    final here = ref.read(providerOfLocation).location;
    final newOrigin = _destination;
    final newDestination = _origin ?? here;
    _clearPlanIfIdle();
    setState(() {
      _origin = newOrigin;
      _destination = newDestination;
      _failure = null;
    });
    if (!_isNavigating) _checkRoute();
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
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 16.spMin,
                      fontWeight: FontWeight.w700,
                      color: AppColors.white,
                    ),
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

  /// Pinned under the routes: the chosen route, then Start and Share.
  Widget _actionBar(final RoutePlan plan) {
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
            // Journey is covered by ALRT + or by the group's Family/Group
            // plan (V1 access model), so never say ALRT + alone.
            'Navigation is free. Sharing a journey needs ALRT + or a group plan.',
            style: TextStyle(fontSize: 12.spMin, color: _muted, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _resultsStack(final RoutePlan plan) {
    final options = plan.travelModeRoutes[_mode];
    final routes = options?.allRoutes ?? const <Route>[];
    final selected = options?.currentRoute;
    final selectedIndex =
        selected == null ? 0 : math.max(0, routes.indexOf(selected));
    final hazardsByRoute = [
      for (final r in routes)
        RouteOptionFormat.hazardsOnRoute(
          hazards: plan.hazardsToAvoid,
          route: r,
        ),
    ];
    final size = MediaQuery.sizeOf(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final sheetMax = size.height * 0.52;

    return Stack(
      children: [
        Positioned.fill(
          child: _RouteMap(
            mapPadding: EdgeInsets.only(
              top: topInset + 110.spMin,
              bottom: sheetMax * 0.85,
            ),
            onSelect: (index) =>
                ref.read(providerOfMap.notifier).handleRouteTap(routes[index]),
            routes: [
              for (final r in routes)
                r.polylinePoints
                        ?.map((p) => LatLng(p.latitude, p.longitude))
                        .toList() ??
                    const <LatLng>[],
            ],
            labels: [
              for (final r in routes)
                RouteOptionFormat.minutes(r.durationMinutes),
            ],
            selectedIndex: selectedIndex,
            hazards: hazardsByRoute.isEmpty
                ? const <Hazard>[]
                : hazardsByRoute[selectedIndex],
            origin: plan.origin.latLng,
            destination: plan.destination.latLng,
          ),
        ),
        Positioned(
          top: topInset + 8.spMin,
          left: 12.spMin,
          right: 12.spMin,
          child: _fromToCard(elevated: true),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: sheetMax),
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(22.spMin),
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.black.withValues(alpha: 0.12),
                    blurRadius: 16,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40.spMin,
                    height: 4.spMin,
                    margin: EdgeInsets.only(top: 8.spMin, bottom: 10.spMin),
                    decoration: BoxDecoration(
                      color: const Color(0xFFD9D9DE),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16.spMin),
                    child: _modeIcons(plan),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.fromLTRB(16.spMin, 8.spMin, 16.spMin, 4.spMin),
                      children: [
                        if (options == null)
                          Padding(
                            padding: EdgeInsets.only(top: 8.spMin),
                            child: _note(
                              '${RouteOptionFormat.modeLabel(_mode)} is not '
                              'available for this trip.'
                              '${plan.unavailableModes[_mode] == null ? '' : ' ${plan.unavailableModes[_mode]}'}',
                            ),
                          )
                        else
                          for (var i = 0; i < routes.length; i++)
                            _routeCard(
                              route: routes[i],
                              isSelected: i == selectedIndex,
                              isFastest: routes.length > 1 &&
                                  routes[i] == options.fastestRoute,
                              hazards: hazardsByRoute[i],
                              distanceAndVia: RouteOptionFormat.distanceAndVia(
                                routes[i],
                                options.stepsForRoute(routes[i]),
                              ),
                              steps: options.stepsForRoute(routes[i]),
                            ),
                      ],
                    ),
                  ),
                  if (options != null) _actionBar(plan),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  static String _arriveBy(final num? minutes) {
    final t = DateTime.now().add(Duration(minutes: (minutes ?? 0).round()));
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    return 'Arrive $h:$m${t.hour < 12 ? 'am' : 'pm'}';
  }

  Widget _routeCard({
    required final Route route,
    required final bool isSelected,
    required final bool isFastest,
    required final List<Hazard> hazards,
    required final String distanceAndVia,
    required final List<RouteStep> steps,
  }) {
    final transitSegments = _collapseTransitSegments(steps);
    final showTransitSegments =
        _mode == TravelMode.transit &&
        transitSegments.isNotEmpty &&
        !(transitSegments.length == 1 && transitSegments.first.line == null);
    final alertPill = hazards.isEmpty
        ? _pill('No alerts', const Color(0xFFE6F6EC), const Color(0xFF15803D))
        : _pill(
            '${hazards.length} ${hazards.length == 1 ? 'alert' : 'alerts'} on the way',
            const Color(0xFFFDE8EA),
            const Color(0xFFB4141E),
          );

    if (!isSelected) {
      // Another option: one compact row, tap to choose it.
      return InkWell(
        onTap: () => ref.read(providerOfMap.notifier).handleRouteTap(route),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 10.spMin),
          child: Row(
            children: [
              Text(
                RouteOptionFormat.minutes(route.durationMinutes),
                style: TextStyle(
                  fontSize: 15.spMin,
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
              SizedBox(width: 8.spMin),
              Expanded(
                child: Text(
                  distanceAndVia,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.spMin, color: _muted),
                ),
              ),
              SizedBox(width: 6.spMin),
              alertPill,
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(top: 4.spMin, bottom: 6.spMin),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                RouteOptionFormat.minutes(route.durationMinutes),
                style: TextStyle(
                  fontSize: 26.spMin,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: _ink,
                ),
              ),
              SizedBox(width: 8.spMin),
              if (isFastest)
                Padding(
                  padding: EdgeInsets.only(bottom: 4.spMin),
                  child: _pill('Fastest', _selectedTint, _orange),
                ),
              const Spacer(),
              Padding(
                padding: EdgeInsets.only(bottom: 4.spMin),
                child: alertPill,
              ),
            ],
          ),
          SizedBox(height: 2.spMin),
          Text(
            [
              _arriveBy(route.durationMinutes),
              if (distanceAndVia.isNotEmpty) distanceAndVia,
            ].join(' · '),
            style: TextStyle(fontSize: 14.spMin, color: _muted),
          ),
          if (showTransitSegments) ...[
            SizedBox(height: 8.spMin),
            _transitSegments(transitSegments),
          ],
          if (hazards.isNotEmpty) ...[
            SizedBox(height: 8.spMin),
            for (final hazard in hazards.take(3))
              Padding(
                padding: EdgeInsets.only(bottom: 6.spMin),
                child: _hazardRow(hazard),
              ),
          ],
          if (steps.isNotEmpty)
            InkWell(
              onTap: () => setState(() => _showSteps = !_showSteps),
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 8.spMin),
                child: Row(
                  children: [
                    Icon(LucideIcons.listOrdered, size: 16.spMin, color: _orange),
                    SizedBox(width: 6.spMin),
                    Text(
                      _showSteps ? 'Hide steps' : 'Steps',
                      style: TextStyle(
                        fontSize: 14.spMin,
                        fontWeight: FontWeight.w700,
                        color: _orange,
                      ),
                    ),
                    Icon(
                      _showSteps ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                      size: 18.spMin,
                      color: _orange,
                    ),
                  ],
                ),
              ),
            ),
          if (_showSteps) _stepsList(steps),
          const Divider(height: 12, color: Color(0xFFEDEDF0)),
        ],
      ),
    );
  }

  /// Turn-by-turn list for the chosen route: what to do, then how far and
  /// how long. Public transport legs name the line, direction and stops.
  Widget _stepsList(final List<RouteStep> steps) {
    return Column(
      children: [
        for (final step in steps)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 8.spMin),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 28.spMin,
                  child: Icon(
                    step.travelMode == TravelMode.transit
                        ? iconForTransitVehicleType(
                            step.transitDetails?.line?.vehicle.type,
                          )
                        : _maneuverIcon(step.maneuver),
                    size: 18.spMin,
                    color: _ink,
                  ),
                ),
                SizedBox(width: 8.spMin),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _stepTitle(step),
                        style: TextStyle(
                          fontSize: 14.spMin,
                          height: 1.4,
                          color: _ink,
                        ),
                      ),
                      SizedBox(height: 2.spMin),
                      Text(
                        _stepMeta(step),
                        style: TextStyle(fontSize: 12.spMin, color: _muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  String _stepTitle(final RouteStep step) {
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
    return step.instruction.isEmpty ? 'Continue' : step.instruction;
  }

  String _stepMeta(final RouteStep step) {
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

  IconData _maneuverIcon(final ManeuverType m) => switch (m) {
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

  Widget _transitSegments(final List<_TransitRouteSegment> segments) {
    // Wraps onto a second line so every leg is visible (no hidden scroll).
    return Wrap(
      spacing: 4.spMin,
      runSpacing: 6.spMin,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < segments.length; i++) ...[
          if (i > 0)
            Icon(
              Icons.chevron_right_rounded,
              size: 12.spMin,
              color: _muted.withValues(alpha: 0.75),
            ),
          _transitSegmentBadge(segments[i]),
        ],
      ],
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
      padding: EdgeInsets.symmetric(horizontal: 10.spMin, vertical: 4.spMin),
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
    if (_destination != null && !_isNavigating) _checkRoute();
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
    // Like Google Maps: choosing where to go shows the routes straight away.
    if (!_isNavigating) _checkRoute();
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

/// The route options on a real Google map (owner, 7 Dec 2026: "show me the
/// route and options like Google Maps"). The chosen route is orange and on
/// top, the others grey; tapping a grey line picks it. Alerts on the chosen
/// route show as red markers.
class _RouteMap extends StatefulWidget {
  const _RouteMap({
    required this.routes,
    required this.selectedIndex,
    required this.hazards,
    required this.origin,
    required this.destination,
    required this.onSelect,
    required this.labels,
    required this.mapPadding,
  });

  final List<String> labels;
  final EdgeInsets mapPadding;
  final List<List<LatLng>> routes;
  final int selectedIndex;
  final List<Hazard> hazards;
  final LatLng origin;
  final LatLng destination;
  final ValueChanged<int> onSelect;

  @override
  State<_RouteMap> createState() => _RouteMapState();
}

class _RouteMapState extends State<_RouteMap> {
  GoogleMapController? _controller;

  /// The time on each route line, like Google Maps (owner, 8 Dec 2026).
  Map<int, BitmapDescriptor> _labelIcons = const {};
  String _labelKey = '';

  @override
  void initState() {
    super.initState();
    _makeLabels();
  }

  @override
  void didUpdateWidget(covariant final _RouteMap old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex ||
        old.routes.length != widget.routes.length) {
      _fit();
    }
    _makeLabels();
  }

  Future<void> _makeLabels() async {
    final key = '${widget.selectedIndex}|${widget.labels.join(',')}';
    if (key == _labelKey) return;
    _labelKey = key;
    final icons = <int, BitmapDescriptor>{};
    for (var i = 0; i < widget.labels.length; i++) {
      final selected = i == widget.selectedIndex;
      icons[i] = await RouteLabelMarker(
        label: widget.labels[i],
        backgroundColor: selected ? const Color(0xFFE8622A) : Colors.white,
        textColor: selected ? Colors.white : const Color(0xFF1C1C1E),
      ).toBitmapDescriptor();
    }
    if (!mounted || key != _labelKey) return;
    setState(() => _labelIcons = icons);
  }

  static LatLng? _midpoint(final List<LatLng> points) =>
      points.length < 2 ? null : points[points.length ~/ 2];

  void _fit() {
    final c = _controller;
    if (c == null) return;
    final points = <LatLng>[
      widget.origin,
      widget.destination,
      if (widget.selectedIndex < widget.routes.length)
        ...widget.routes[widget.selectedIndex],
    ];
    var minLat = points.first.latitude, maxLat = minLat;
    var minLng = points.first.longitude, maxLng = minLng;
    for (final p in points) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }
    c.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        36,
      ),
    );
  }

  @override
  Widget build(final BuildContext context) {
    final polylines = <Polyline>{
      for (var i = 0; i < widget.routes.length; i++)
        if (widget.routes[i].length > 1)
          Polyline(
            polylineId: PolylineId('route_$i'),
            points: widget.routes[i],
            color: i == widget.selectedIndex
                ? const Color(0xFFE8622A)
                : const Color(0xFFA9A9B2),
            width: i == widget.selectedIndex ? 6 : 4,
            zIndex: i == widget.selectedIndex ? 2 : 1,
            consumeTapEvents: true,
            onTap: () => widget.onSelect(i),
          ),
    };
    final markers = <Marker>{
      Marker(
        markerId: const MarkerId('origin'),
        position: widget.origin,
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
        infoWindow: const InfoWindow(title: 'Start'),
      ),
      Marker(
        markerId: const MarkerId('destination'),
        position: widget.destination,
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
        infoWindow: const InfoWindow(title: 'Destination'),
      ),
      if (widget.routes.length > 1)
        for (final entry in _labelIcons.entries)
          if (entry.key < widget.routes.length &&
              _midpoint(widget.routes[entry.key]) != null)
            Marker(
              markerId: MarkerId('route_time_${entry.key}'),
              position: _midpoint(widget.routes[entry.key])!,
              icon: entry.value,
              anchor: const Offset(0, 0.5),
              zIndexInt: entry.key == widget.selectedIndex ? 4 : 3,
              consumeTapEvents: true,
              onTap: () => widget.onSelect(entry.key),
            ),
      for (final h in widget.hazards)
        if (h.latitude != null && h.longitude != null)
          Marker(
            markerId: MarkerId('hazard_${h.id}'),
            position: LatLng(h.latitude!, h.longitude!),
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
            infoWindow: InfoWindow(title: h.title ?? 'Alert'),
          ),
    };
    return SizedBox.expand(
        child: GoogleMap(
          padding: widget.mapPadding,
          initialCameraPosition: CameraPosition(target: widget.origin, zoom: 11),
          onMapCreated: (c) {
            _controller = c;
            Future<void>.delayed(const Duration(milliseconds: 250), _fit);
          },
          polylines: polylines,
          markers: markers,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          mapToolbarEnabled: false,
          compassEnabled: false,
          gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
            Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
          },
        ),
    );
  }
}

class _TransitRouteSegment {
  const _TransitRouteSegment({this.line, this.vehicleType});

  final TransitLineInfo? line;
  final TransitVehicleType? vehicleType;
}
