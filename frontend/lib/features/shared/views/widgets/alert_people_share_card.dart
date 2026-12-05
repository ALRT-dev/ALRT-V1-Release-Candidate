import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:hazard_app/features/shared/views/widgets/alert_control_style.dart';
import 'package:hazard_app/others/app_colors.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Compact sharing controls. Opening this card never sends an alert.
class AlertPeopleShareCard extends StatelessWidget {
  const AlertPeopleShareCard({
    super.key,
    required this.groupName,
    required this.memberCount,
    required this.hasPlus,
    required this.isSending,
    required this.onSend,
    required this.onChooseGroup,
    required this.onGetGroup,
    required this.onSendLink,
    required this.onInvite,
  });

  final String? groupName;
  final int memberCount;
  final bool hasPlus;
  final bool isSending;
  final VoidCallback onSend;
  final VoidCallback onChooseGroup;
  final VoidCallback onGetGroup;
  final VoidCallback onSendLink;
  final VoidCallback onInvite;

  static const _buttonRadius = BorderRadius.all(
    Radius.circular(AlertControlStyle.actionRadius),
  );

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFDADDE3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'TELL YOUR PEOPLE',
            style: TextStyle(
              fontSize: 12.spMin,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: AppColors.sectionLabel,
            ),
          ),
          const SizedBox(height: 8),
          _groupAction(),
          const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _secondaryAction(
                    icon: LucideIcons.link,
                    label: 'Send link',
                    semantics:
                        'Send link. By text, WhatsApp or email. No app needed.',
                    onTap: onSendLink,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _secondaryAction(
                    icon: LucideIcons.userPlus,
                    label: 'Invite',
                    semantics:
                        'Invite. They join ALRT and get alerts automatically next time.',
                    onTap: onInvite,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(
                  LucideIcons.lock,
                  size: 13,
                  color: AppColors.mediumGrey,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  groupName != null
                      ? 'Private to your group. No location unless you add it.'
                      : 'No location shared unless you add it.',
                  style: TextStyle(
                    fontSize: 12.spMin,
                    color: AppColors.mediumGrey,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _groupAction() {
    final name = groupName;
    final initial = name == null || name.trim().isEmpty
        ? '?'
        : name.trim().characters.first.toUpperCase();
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.orange300, AppColors.red200],
        ),
        borderRadius: _buttonRadius,
      ),
      child: Material(
        color: AppColors.transparent,
        borderRadius: _buttonRadius,
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  enabled: !isSending,
                  label: name != null
                      ? 'Send this alert to $name'
                      : hasPlus
                      ? 'Send to your group. Choose or start a group'
                      : 'Send to your group. Needs ALRT +',
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: isSending
                        ? null
                        : (name == null ? onGetGroup : onSend),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              alignment: Alignment.center,
                              decoration: const BoxDecoration(
                                color: AppColors.white,
                                shape: BoxShape.circle,
                              ),
                              child: name == null
                                  ? const Icon(
                                      LucideIcons.users,
                                      size: 16,
                                      color: AppColors.orange300,
                                    )
                                  : Text(
                                      initial,
                                      style: TextStyle(
                                        fontSize: 13.spMin,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.orange300,
                                      ),
                                      textScaler: TextScaler.noScaling,
                                    ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    name == null
                                        ? 'Send to your group'
                                        : 'Send to $name',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15.spMin,
                                      height: 1.15,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.white,
                                    ),
                                  ),
                                  if (name != null && memberCount > 0)
                                    Text(
                                      memberCount == 1
                                          ? '1 person'
                                          : '$memberCount people',
                                      style: TextStyle(
                                        fontSize: 12.spMin,
                                        height: 1.15,
                                        color: AppColors.white,
                                      ),
                                    ),
                                  if (name == null && !hasPlus)
                                    Container(
                                      margin: const EdgeInsets.only(top: 2),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF7B359A),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        'ALRT +',
                                        style: TextStyle(
                                          fontSize: 10.spMin,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.white,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            if (isSending)
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.white,
                                ),
                              )
                            else
                              Icon(
                                name == null
                                    ? LucideIcons.chevronRight
                                    : LucideIcons.send,
                                size: 17,
                                color: AppColors.white,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (name != null) ...[
                Container(
                  width: 1,
                  margin: const EdgeInsets.symmetric(vertical: 10),
                  color: AppColors.white.withValues(alpha: 0.45),
                ),
                Semantics(
                  button: true,
                  enabled: !isSending,
                  label: 'Change group',
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: isSending ? null : onChooseGroup,
                    child: const SizedBox(
                      width: 48,
                      child: Icon(
                        LucideIcons.chevronDown,
                        size: 18,
                        color: AppColors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _secondaryAction({
    required IconData icon,
    required String label,
    required String semantics,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      enabled: !isSending,
      label: semantics,
      excludeSemantics: true,
      child: Material(
        color: AppColors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: _buttonRadius,
          side: BorderSide(color: Color(0xFFDADDE3)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: isSending ? null : onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 16, color: AppColors.ink),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14.spMin,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
