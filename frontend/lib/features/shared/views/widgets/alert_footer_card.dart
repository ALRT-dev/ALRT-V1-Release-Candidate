import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:hazard_app/features/shared/views/widgets/alert_card_style.dart';
import 'package:hazard_app/features/shared/views/widgets/alert_control_style.dart';
import 'package:hazard_app/others/app_colors.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// The alert screen's lower cards (owner, 7 Dec 2026): white, the detail
/// card radius and shadow, and an orange rule along the top so they read as
/// part of the ALRT theme instead of grey boxes.
class AlertThemedCard extends StatelessWidget {
  const AlertThemedCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  static const rule = AppColors.orange;
  static const iconTint = Color(0xFFFDEEE6);

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AlertCardStyle.cardRadius.spMin);
    return Container(
      width: double.infinity,
      margin: margin ?? EdgeInsets.only(bottom: 10.spMin),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: radius,
        boxShadow: const [AlertCardStyle.cardShadow],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(height: 3, color: rule),
            Padding(
              padding: padding ?? EdgeInsets.all(14.spMin),
              child: child,
            ),
          ],
        ),
      ),
    );
  }
}

/// One footer row: an orange icon tile, a title (and optional subtitle),
/// and either a link out or a chevron that opens [children].
class AlertFooterCard extends StatefulWidget {
  const AlertFooterCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.iconWidget,
    this.onOpenLink,
    this.children = const [],
  });

  final IconData icon;
  final Widget? iconWidget;
  final String title;
  final String? subtitle;
  final VoidCallback? onOpenLink;
  final List<Widget> children;

  @override
  State<AlertFooterCard> createState() => _AlertFooterCardState();
}

class _AlertFooterCardState extends State<AlertFooterCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final expandable = widget.children.isNotEmpty;
    return AlertThemedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: expandable
                ? () => setState(() => _open = !_open)
                : widget.onOpenLink,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 14.spMin,
                vertical: 12.spMin,
              ),
              child: Row(
                children: [
                  Container(
                    width: 34.spMin,
                    height: 34.spMin,
                    decoration: BoxDecoration(
                      color: AlertThemedCard.iconTint,
                      borderRadius: BorderRadius.circular(
                        AlertControlStyle.actionRadius.spMin,
                      ),
                    ),
                    alignment: Alignment.center,
                    child:
                        widget.iconWidget ??
                        Icon(
                          widget.icon,
                          size: 17.spMin,
                          color: AlertThemedCard.rule,
                        ),
                  ),
                  SizedBox(width: 12.spMin),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AlertControlStyle.bodySize.spMin,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                        if (widget.subtitle != null)
                          Text(
                            widget.subtitle!,
                            style: TextStyle(
                              fontSize: AlertControlStyle.smallSize.spMin,
                              color: AppColors.mediumGrey,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (widget.onOpenLink != null)
                    IconButton(
                      onPressed: widget.onOpenLink,
                      icon: Icon(
                        LucideIcons.externalLink,
                        size: 17.spMin,
                        color: AppColors.mediumGrey,
                      ),
                      tooltip: 'Open the agency page',
                    ),
                  if (expandable)
                    Icon(
                      _open ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                      size: 18.spMin,
                      color: AppColors.mediumGrey,
                    ),
                ],
              ),
            ),
          ),
          if (expandable && _open)
            Padding(
              padding: EdgeInsets.fromLTRB(14.spMin, 0, 14.spMin, 14.spMin),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: AlertControlStyle.smallSize.spMin,
                  height: 1.45,
                  color: AppColors.mediumGrey,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: widget.children,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
