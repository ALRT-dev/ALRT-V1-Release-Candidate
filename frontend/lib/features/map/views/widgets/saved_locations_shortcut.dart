import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:hazard_app/features/map/views/widgets/places_sheet.dart';
import 'package:hazard_app/others/app_colors.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// A labelled entry point that stays visible without opening search first.
class SavedLocationsShortcut extends StatelessWidget {
  const SavedLocationsShortcut({super.key});

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: () {
      FocusManager.instance.primaryFocus?.unfocus();
      showPlacesSheet(context: context);
    },
    icon: Icon(LucideIcons.bookmark, size: 17.spMin),
    label: const Text('Saved locations'),
    style: OutlinedButton.styleFrom(
      minimumSize: Size(0, 44.spMin),
      backgroundColor: AppColors.white,
      foregroundColor: AppColors.ink,
      side: const BorderSide(color: AppColors.lightGrey),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10.spMin),
      ),
    ),
  );
}
