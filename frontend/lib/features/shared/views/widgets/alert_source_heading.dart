import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:hazard_app/features/shared/views/widgets/alert_card_style.dart';
import 'package:hazard_app/features/shared/views/widgets/alert_control_style.dart';

/// Source levels are descriptive badges. Agency and posted time stay readable
/// when a native impact label or the user's text size needs more room.
class AlertSourceHeading extends StatelessWidget {
  const AlertSourceHeading({
    super.key,
    required this.shape,
    required this.label,
    required this.sourceName,
    this.postedLabel,
    this.levelColor,
    this.stackMetadata = false,
  });

  final Widget shape;
  final String label;
  final String sourceName;
  final String? postedLabel;
  final Color? levelColor;
  final bool stackMetadata;

  @override
  Widget build(BuildContext context) {
    final labelText = Text(
      label,
      style: TextStyle(
        fontSize: 12.spMin,
        fontWeight: levelColor == null ? FontWeight.w700 : FontWeight.w800,
        letterSpacing: 0.4,
        color: levelColor == null
            ? AlertCardStyle.labelInkNeutral
            : AlertCardStyle.inkOn(levelColor!),
      ),
    );
    final badge = levelColor == null
        ? labelText
        : Container(
            padding: EdgeInsets.symmetric(
              horizontal: 10.spMin,
              vertical: 5.spMin,
            ),
            decoration: BoxDecoration(
              color: levelColor,
              borderRadius: BorderRadius.circular(
                AlertControlStyle.badgeRadius.spMin,
              ),
            ),
            child: labelText,
          );
    final metadata = [
      if (sourceName.isNotEmpty) sourceName,
      if (postedLabel != null) postedLabel!,
    ];
    final style = TextStyle(fontSize: 12.spMin, color: AlertCardStyle.metaInk);
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            stackMetadata ||
            label.length > 20 ||
            constraints.maxWidth < 280 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.25;
        final levelRow = Row(
          children: [
            shape,
            SizedBox(width: 8.spMin),
            Flexible(child: badge),
          ],
        );
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              levelRow,
              if (metadata.isNotEmpty) ...[
                SizedBox(height: 6.spMin),
                Text(metadata.join(' · '), style: style),
              ],
            ],
          );
        }
        return Row(
          children: [
            shape,
            SizedBox(width: 8.spMin),
            badge,
            if (metadata.isNotEmpty) ...[
              SizedBox(width: 12.spMin),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (sourceName.isNotEmpty)
                      Text(
                        sourceName,
                        style: style,
                        textAlign: TextAlign.right,
                      ),
                    if (postedLabel != null)
                      Text(
                        postedLabel!,
                        style: style,
                        textAlign: TextAlign.right,
                      ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
