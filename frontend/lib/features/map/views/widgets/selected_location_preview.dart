import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:hazard_app/features/map/providers/map_provider.dart';
import 'package:hazard_app/features/map/providers/map_search_text_editing_controller_provider.dart';
import 'package:hazard_app/features/map/providers/places_provider.dart';
import 'package:hazard_app/features/map/models/alrt_location_bounds_model.dart';
import 'package:hazard_app/features/map/models/google_place_model.dart';
import 'package:hazard_app/features/map/views/screens/check_route_screen.dart';
import 'package:hazard_app/features/map/views/widgets/places_sheet.dart';
import 'package:hazard_app/features/profile/providers/my_location_subscriptions_provider.dart';
import 'package:hazard_app/features/shared/views/widgets/button.dart';
import 'package:hazard_app/features/shared/views/widgets/round_button.dart';
import 'package:hazard_app/others/app_colors.dart';

class SelectedLocationPreview extends ConsumerStatefulWidget {
  const SelectedLocationPreview({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _SelectedLocationPreviewState();
}

class _SelectedLocationPreviewState
    extends ConsumerState<SelectedLocationPreview> {
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final selectedLocation = ref.watch(
      providerOfMap.select(
        (value) => value.selectedLocation,
      ),
    );
    if (selectedLocation == null) {
      return const SizedBox.shrink();
    }

    return Container(
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(18.spMin),
        boxShadow: [
          BoxShadow(
            color: AppColors.shadowColor,
            blurRadius: 10.0,
            offset: Offset(0, 4.0),
          ),
        ],
      ),
      padding: EdgeInsets.all(16.spMin),
      child: Column(
        spacing: 8.spMin,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10.spMin,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      selectedLocation.name ?? 'Unnamed Location',
                      overflow: TextOverflow.ellipsis,
                      maxLines: 2,
                      style: TextStyle(
                        fontSize: 16.sp,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      selectedLocation.address ?? 'Unknown Address',
                      overflow: TextOverflow.ellipsis,
                      maxLines: 2,
                      style: TextStyle(
                        fontSize: 12.sp,
                        color: AppColors.grey,
                      ),
                    ),
                  ],
                ),
              ),
              RoundButton(
                icon: Icon(
                  Icons.close_rounded,
                  size: 20.spMin,
                ),
                size: 30.0,
                onPressed: _clearSelectedLocation,
              ),
            ],
          ),
          _actionButtonsBuilder(),
        ],
      ),
    );
  }

  /// Owner, 6 Dec 2026: a place you searched offers two things only, see
  /// the route or save it. Route opens the route already checked.
  Widget _actionButtonsBuilder() {
    final selected = ref.watch(providerOfMap.select((v) => v.selectedLocation));
    final subs = ref.watch(
      providerOfMyLocationSubscriptions.select((s) => s.locationSubscriptions),
    );
    final isSaved =
        selected != null &&
        subs.any(
          (s) =>
              !s.isOwnLocation &&
              (s.center.latitude - selected.latitude).abs() < 0.0005 &&
              (s.center.longitude - selected.longitude).abs() < 0.0005,
        );
    return Row(
      spacing: 8.spMin,
      children: [
        Expanded(
          child: _buttonBuilder(
            value: 'Route',
            icon: Icon(
              Icons.alt_route_rounded,
              size: 18.spMin,
              color: AppColors.white,
            ),
            onPressed: _openRoute,
          ),
        ),
        Expanded(
          child: _buttonBuilder(
            value: isSaved ? 'Saved' : 'Save',
            isLoading: _saving,
            icon: Icon(
              isSaved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
              size: 18.spMin,
              color: AppColors.ink,
            ),
            isFilled: false,
            onPressed: isSaved || _saving ? null : _save,
          ),
        ),
      ],
    );
  }

  Widget _buttonBuilder({
    required final String value,
    final Widget? icon,
    final void Function()? onPressed,
    final bool isLoading = false,
    final bool isFilled = true,
  }) {
    return SizedBox(
      height: 34.spMin,
      child: isFilled
          ? Button.filled(
              value: value,
              isLoading: isLoading,
              // Owner, 7 Dec 2026: Route and Save share one pill shape.
              borderRadius: 999,
              padding: EdgeInsets.symmetric(
                vertical: 0.0,
                horizontal: 12.spMin,
              ),
              valueStyle: TextStyle(
                fontSize: 12.sp,
                fontWeight: FontWeight.w600,
                color: AppColors.white,
              ),
              icon: icon,
              onPressed: onPressed,
            )
          : Button.bordered(
              value: value,
              isLoading: isLoading,
              // Owner, 7 Dec 2026: Route and Save share one pill shape.
              borderRadius: 999,
              padding: EdgeInsets.symmetric(
                vertical: 0.0,
                horizontal: 12.spMin,
              ),
              borderSide: BorderSide(
                color: AppColors.ink.withValues(alpha: 0.2),
              ),
              valueStyle: TextStyle(
                fontSize: 12.sp,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
              icon: icon,
              onPressed: onPressed,
            ),
    );
  }

  /// Clears the selected location in the map provider.
  void _clearSelectedLocation() {
    ref.read(providerOfPlacesForMap.notifier).updateSearchString('');
    ref.read(providerOfMap.notifier)
      ..updateSelectedLocation(null)
      ..removeSelectedLocationMarker();
    ref.read(providerOfMapSearchTextEditingController).clear();
  }

  /// Opens the route to the selected place, already checked for alerts.
  Future<void> _openRoute() async {
    final selectedLocation = ref.read(providerOfMap).selectedLocation;
    if (selectedLocation == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await CheckRouteScreen.open(
      context,
      destination: selectedLocation,
      checkOnOpen: true,
    );
  }

  /// Saves the selected place so ALRT watches it for alerts.
  Future<void> _save() async {
    final l = ref.read(providerOfMap).selectedLocation;
    if (l == null || _saving) return;
    setState(() => _saving = true);
    try {
      final name = l.displayName;
      await savePlaceForAlerts(
        context: context,
        ref: ref,
        place: GooglePlace(
          placeId: 'map-${l.latitude},${l.longitude}',
          description: l.address ?? name,
          latitude: l.latitude,
          longitude: l.longitude,
          name: name,
          address: l.address ?? '',
          bounds:
              l.bounds ??
              AlrtLocationBounds(
                northeastLat: l.latitude,
                northeastLng: l.longitude,
                southwestLat: l.latitude,
                southwestLng: l.longitude,
              ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}
